#include "MultitouchBridge.h"

#include <CoreFoundation/CoreFoundation.h>
#include <IOKit/IOKitLib.h>
#include <dlfcn.h>
#include <math.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

/* Apple's private contact ABI, isolated here so it can fail independently of
   the UI. No private framework is linked or bundled. The framework is opened
   only when the user starts monitoring or asks for a local diagnostic. */
typedef const void *MTDevice;
typedef struct { float x, y; } MTPoint;
typedef struct { MTPoint position, velocity; } MTVector;
typedef struct {
    int32_t frame;
    double timestamp;
    int32_t identifier, state, fingerID, handID;
    MTVector normalized;
    float size;
    int32_t reserved1;
    float angle, majorAxis, minorAxis;
    MTVector absolute;
    int32_t reserved2[2];
    float density;
} MTContact;

_Static_assert(sizeof(MTContact) == 96, "Unexpected multitouch ABI stride");
_Static_assert(offsetof(MTContact, normalized) == 32, "Unexpected touch coordinate offset");
_Static_assert(offsetof(MTContact, state) == 20, "Unexpected touch state offset");

/* Returning zero leaves the system's gesture recognition intact. A void
   callback can leave an undefined return value on newer macOS releases. */
typedef int32_t (*MTCallback)(MTDevice, const MTContact *, int32_t, double, uint64_t);
typedef struct {
    void *handle;
    CFArrayRef (*createList)(void);
    void (*registerCallback)(MTDevice, MTCallback);
    void (*unregisterCallback)(MTDevice, MTCallback);
    void (*start)(MTDevice, int32_t);
    void (*stop)(MTDevice);
    bool (*isRunning)(MTDevice);
    bool (*isBuiltIn)(MTDevice);
    int32_t (*surfaceDimensions)(MTDevice, int32_t *, int32_t *);
    int32_t (*sensorDimensions)(MTDevice, int32_t *, int32_t *);
    int32_t (*familyID)(MTDevice, int32_t *);
    io_service_t (*service)(MTDevice);
    CFTypeRef (*registryProperty)(io_registry_entry_t, const io_name_t,
                                 CFStringRef, CFAllocatorRef, IOOptionBits);
    bool available;
} MTFunctions;

static MTFunctions api;
static pthread_once_t loadOnce = PTHREAD_ONCE_INIT;
static pthread_mutex_t callbackLock = PTHREAD_MUTEX_INITIALIZER;
static TLMTMonitor *activeMonitor;

enum { maximumContacts = 32, maximumDevices = 32 };

struct TLMTMonitor {
    CFArrayRef deviceList;
    MTDevice devices[maximumDevices];
    bool running[maximumDevices];
    int32_t count;
    int32_t runningCount;
    TLMTFrameCallback callback;
    void *context;
    bool started;
    bool hasReceivedFrame;
    uint64_t invalidFrames;
    char status[256];
};

static void loadFramework(void) {
    api.handle = dlopen("/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport",
                        RTLD_NOW | RTLD_LOCAL);
    if (!api.handle) return;
#define LOAD(field, symbol) *(void **)(&api.field) = dlsym(api.handle, symbol)
    LOAD(createList, "MTDeviceCreateList");
    LOAD(registerCallback, "MTRegisterContactFrameCallback");
    LOAD(unregisterCallback, "MTUnregisterContactFrameCallback");
    LOAD(start, "MTDeviceStart");
    LOAD(stop, "MTDeviceStop");
    LOAD(isRunning, "MTDeviceIsRunning");
    LOAD(isBuiltIn, "MTDeviceIsBuiltIn");
    LOAD(surfaceDimensions, "MTDeviceGetSensorSurfaceDimensions");
    LOAD(sensorDimensions, "MTDeviceGetSensorDimensions");
    LOAD(familyID, "MTDeviceGetFamilyID");
    LOAD(service, "MTDeviceGetService");
#undef LOAD
    void *ioKit = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_NOW | RTLD_LOCAL);
    if (ioKit) {
        *(void **)(&api.registryProperty) = dlsym(ioKit, "IORegistryEntrySearchCFProperty");
    }
    api.available = api.createList && api.registerCallback && api.unregisterCallback && api.start && api.stop;
    /* Keep both system libraries loaded for process lifetime. No callback or
       function pointer can outlive its image, including late framework calls. */
}

static bool stringContains(CFStringRef string, CFStringRef part) {
    return CFStringFind(string, part, kCFCompareCaseInsensitive).location != kCFNotFound;
}

static bool isTrackpad(MTDevice device) {
    if (!device) return false;
    /* Product metadata is preferable to a hard-coded list of hardware IDs. */
    if (api.service && api.registryProperty) {
        io_service_t service = api.service(device);
        if (service) {
            CFTypeRef product = api.registryProperty(service, kIOServicePlane, CFSTR("Product"),
                kCFAllocatorDefault, kIORegistryIterateRecursively | kIORegistryIterateParents);
            if (product) {
                int match = 0;
                if (CFGetTypeID(product) == CFStringGetTypeID()) {
                    if (stringContains(product, CFSTR("Trackpad"))) match = 1;
                    else if (stringContains(product, CFSTR("Mouse")) ||
                             stringContains(product, CFSTR("Touch Bar")) ||
                             stringContains(product, CFSTR("Remote"))) match = -1;
                }
                CFRelease(product);
                if (match) return match > 0;
            }
        }
    }

    int32_t width = 0, height = 0;
    if (api.sensorDimensions && api.sensorDimensions(device, &width, &height) == 0) {
        /* A Touch Bar has only a few rows; real trackpads have a two-dimensional grid. */
        if (width > 0 && height > 0 && (width < 10 || height < 10)) return false;
    }
    int32_t family = 0;
    if (api.familyID && api.familyID(device, &family) == 0 && family == 112) return false;

    if (api.surfaceDimensions && api.surfaceDimensions(device, &width, &height) == 0 &&
        width > 0 && height > 0) {
        double aspect = (double)width / (double)height;
        /* Apple trackpads are landscape. Excludes portrait mouse surfaces and
           extremely wide Touch Bars when product metadata is unavailable. */
        return aspect >= 0.9 && aspect <= 3.0;
    }
    /* Built-in does not imply trackpad: a Touch Bar can also be built in.
       Fail closed when neither product metadata nor dimensions identify it. */
    return false;
}

static int32_t receiveFrame(MTDevice device, const MTContact *raw, int32_t rawCount,
                            double timestamp, uint64_t frame) {
    (void)frame;
    bool invalid = rawCount < 0 || rawCount > maximumContacts || (rawCount > 0 && !raw) ||
                   !isfinite(timestamp) || timestamp < 0;
    pthread_mutex_lock(&callbackLock);
    TLMTMonitor *monitor = activeMonitor;
    if (!monitor || !monitor->callback) {
        pthread_mutex_unlock(&callbackLock);
        return 0;
    }
    int32_t deviceIndex = -1;
    for (int32_t i = 0; i < monitor->count; ++i) {
        if (monitor->devices[i] == device && monitor->running[i]) { deviceIndex = i; break; }
    }
    if (deviceIndex >= 0) {
        TLMTContact contacts[maximumContacts];
        int32_t count = 0;
        monitor->hasReceivedFrame = true;
        for (int32_t i = 0; !invalid && i < rawCount; ++i) {
            const MTContact *touch = &raw[i];
            if (touch->state < 0 || touch->state > 7) { invalid = true; break; }
            /* States 3 and 4 mean physical contact. Hover and lift frames are
               intentionally excluded, but still delivered as an empty frame. */
            if (touch->state != 3 && touch->state != 4) continue;
            double x = touch->normalized.position.x, y = touch->normalized.position.y;
            if (!isfinite(x) || !isfinite(y) || x < -0.05 || x > 1.05 || y < -0.05 || y > 1.05 || touch->identifier < 0) {
                invalid = true;
                break;
            }
            for (int32_t j = 0; j < count; ++j) {
                if (contacts[j].identifier == touch->identifier) { invalid = true; break; }
            }
            if (invalid) break;
            contacts[count++] = (TLMTContact) { touch->identifier,
                fmin(1.0, fmax(0.0, x)), fmin(1.0, fmax(0.0, y)) };
        }
        if (invalid) {
            /* Corruption must never masquerade as finger-up or reduce a
               multi-finger frame into a valid single-finger shortcut. */
            contacts[0] = (TLMTContact) { -1, NAN, NAN };
            count = 1;
            ++monitor->invalidFrames;
        }
        monitor->callback(contacts, count, timestamp, deviceIndex, monitor->context);
    }
    pthread_mutex_unlock(&callbackLock);
    return 0;
}

TLMTMonitor *TLMTMonitorCreate(void) {
    TLMTMonitor *monitor = calloc(1, sizeof(TLMTMonitor));
    if (monitor) snprintf(monitor->status, sizeof(monitor->status), "Trackpad monitoring is off.");
    return monitor;
}

bool TLMTMonitorStart(TLMTMonitor *monitor, TLMTFrameCallback callback, void *context) {
    if (!monitor || !callback) return false;
    if (monitor->started) return true;
    monitor->hasReceivedFrame = false;
    monitor->invalidFrames = 0;
    pthread_once(&loadOnce, loadFramework);
    if (!api.available) {
        snprintf(monitor->status, sizeof(monitor->status), "Trackpad access is unavailable on this version of macOS.");
        return false;
    }
    pthread_mutex_lock(&callbackLock);
    bool busy = activeMonitor && activeMonitor != monitor;
    pthread_mutex_unlock(&callbackLock);
    if (busy) {
        snprintf(monitor->status, sizeof(monitor->status), "Another trackpad monitor is already running.");
        return false;
    }
    monitor->deviceList = api.createList();
    if (monitor->deviceList) {
        CFIndex count = CFArrayGetCount(monitor->deviceList);
        for (CFIndex i = 0; i < count && monitor->count < maximumDevices; ++i) {
            MTDevice device = CFArrayGetValueAtIndex(monitor->deviceList, i);
            if (isTrackpad(device)) monitor->devices[monitor->count++] = device;
        }
    }
    if (monitor->count == 0) {
        if (monitor->deviceList) CFRelease(monitor->deviceList);
        monitor->deviceList = NULL;
        snprintf(monitor->status, sizeof(monitor->status), "No compatible trackpad found. Connect a trackpad and try again.");
        return false;
    }
    pthread_mutex_lock(&callbackLock);
    monitor->callback = callback;
    monitor->context = context;
    monitor->started = true;
    /* A synchronous first frame inside MTDeviceStart is permitted. */
    for (int32_t i = 0; i < monitor->count; ++i) monitor->running[i] = true;
    activeMonitor = monitor;
    pthread_mutex_unlock(&callbackLock);
    int32_t running = 0;
    for (int32_t i = 0; i < monitor->count; ++i) {
        api.registerCallback(monitor->devices[i], receiveFrame);
        api.start(monitor->devices[i], 0);
        bool isRunning = !api.isRunning || api.isRunning(monitor->devices[i]);
        pthread_mutex_lock(&callbackLock);
        monitor->running[i] = isRunning;
        pthread_mutex_unlock(&callbackLock);
        if (isRunning) ++running;
    }
    monitor->runningCount = running;
    if (running == 0) {
        TLMTMonitorStop(monitor);
        snprintf(monitor->status, sizeof(monitor->status), "macOS could not start trackpad monitoring.");
        return false;
    }
    snprintf(monitor->status, sizeof(monitor->status), "%d trackpad%s %s", running, running == 1 ? "" : "s",
             api.isRunning ? "monitoring" : "opened; running state unverified");
    return true;
}

void TLMTMonitorStop(TLMTMonitor *monitor) {
    if (!monitor) return;
    /* Detach first, while waiting for any in-flight client callback. Never
       hold this mutex while calling into Apple: stop can wait on its thread. */
    pthread_mutex_lock(&callbackLock);
    if (activeMonitor == monitor) activeMonitor = NULL;
    monitor->callback = NULL;
    monitor->context = NULL;
    pthread_mutex_unlock(&callbackLock);
    if (monitor->started) {
        for (int32_t i = 0; i < monitor->count; ++i) {
            api.unregisterCallback(monitor->devices[i], receiveFrame);
            api.stop(monitor->devices[i]);
        }
    }
    monitor->started = false;
    monitor->count = 0;
    monitor->runningCount = 0;
    memset(monitor->devices, 0, sizeof(monitor->devices));
    memset(monitor->running, 0, sizeof(monitor->running));
    if (monitor->deviceList) CFRelease(monitor->deviceList);
    monitor->deviceList = NULL;
    snprintf(monitor->status, sizeof(monitor->status), "Trackpad monitoring is off.");
}

void TLMTMonitorDestroy(TLMTMonitor *monitor) {
    TLMTMonitorStop(monitor);
    free(monitor);
}

int32_t TLMTMonitorDeviceCount(const TLMTMonitor *monitor) {
    return monitor ? monitor->runningCount : 0;
}

const char *TLMTMonitorStatus(const TLMTMonitor *monitor) {
    return monitor ? monitor->status : "Unable to allocate trackpad monitor.";
}

bool TLMTMonitorCheckHealth(TLMTMonitor *monitor) {
    if (!monitor || !monitor->started) return false;
    if (!api.isRunning) return true;
    int32_t running = 0;
    for (int32_t i = 0; i < monitor->count; ++i) {
        bool isRunning = api.isRunning(monitor->devices[i]);
        pthread_mutex_lock(&callbackLock);
        monitor->running[i] = isRunning;
        pthread_mutex_unlock(&callbackLock);
        if (isRunning) ++running;
    }
    monitor->runningCount = running;
    if (running == 0) {
        TLMTMonitorStop(monitor);
        snprintf(monitor->status, sizeof(monitor->status), "Trackpad disconnected or stopped. Reconnect to resume.");
        return false;
    }
    snprintf(monitor->status, sizeof(monitor->status), "%d trackpad%s monitoring", running, running == 1 ? "" : "s");
    return true;
}

void TLMTMonitorCopyDiagnostics(const TLMTMonitor *monitor, TLMTDiagnostics *diagnostics) {
    if (!diagnostics) return;
    pthread_mutex_lock(&callbackLock);
    *diagnostics = (TLMTDiagnostics) { 0 };
    if (monitor) {
        diagnostics->started = monitor->started;
        diagnostics->runningStateKnown = api.isRunning != NULL;
        diagnostics->hasReceivedFrame = monitor->hasReceivedFrame;
        diagnostics->deviceCount = monitor->runningCount;
        diagnostics->invalidFrames = monitor->invalidFrames;
    }
    pthread_mutex_unlock(&callbackLock);
}

void TLMTProbe(char *buffer, size_t capacity) {
    if (!buffer || capacity == 0) return;
    pthread_once(&loadOnce, loadFramework);
    if (!api.available) {
        snprintf(buffer, capacity, "MultitouchSupport is unavailable or missing required symbols.");
        return;
    }
    CFArrayRef devices = api.createList();
    int builtin = 0, external = 0, other = 0;
    if (devices) {
        for (CFIndex i = 0; i < CFArrayGetCount(devices); ++i) {
            MTDevice device = CFArrayGetValueAtIndex(devices, i);
            if (!isTrackpad(device)) ++other;
            else if (api.isBuiltIn && api.isBuiltIn(device)) ++builtin;
            else ++external;
        }
        CFRelease(devices);
    }
    snprintf(buffer, capacity,
        "MultitouchSupport available; %d built-in trackpad(s), %d external trackpad(s), %d other sensor(s). Touch ABI: %zu bytes.",
        builtin, external, other, sizeof(MTContact));
}
