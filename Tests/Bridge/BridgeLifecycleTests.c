/* The implementation is included to replace its private framework function
   table with deterministic fakes. This executable never loads MultitouchSupport,
   starts real hardware, requests permissions, or posts system events. */
#include "../../Sources/MultitouchBridge/MultitouchBridge.c"
#include <assert.h>
#include <time.h>

typedef struct {
    bool mayRun, running, builtin;
    int32_t width, height;
    MTCallback callback;
    int registrations, unregistrations, starts, stops;
} FakeDevice;
static FakeDevice first, second, unrelated;
static const void *listed[3];
static int listedCount;
static int tests;
static int received;
static int receivedCount;
static bool receivedInvalid;

static CFArrayRef fakeList(void) {
    return CFArrayCreate(kCFAllocatorDefault, listed, listedCount, NULL);
}
static void fakeRegister(MTDevice device, MTCallback callback) {
    FakeDevice *fake = (FakeDevice *)device;
    fake->callback = callback;
    ++fake->registrations;
}
static void fakeUnregister(MTDevice device, MTCallback callback) {
    FakeDevice *fake = (FakeDevice *)device;
    assert(fake->callback == callback);
    fake->callback = NULL;
    ++fake->unregistrations;
}
static void fakeStart(MTDevice device, int32_t options) {
    assert(options == 0);
    FakeDevice *fake = (FakeDevice *)device;
    fake->running = fake->mayRun;
    ++fake->starts;
}
static void fakeStop(MTDevice device) {
    FakeDevice *fake = (FakeDevice *)device;
    fake->running = false;
    ++fake->stops;
}
static bool fakeRunning(MTDevice device) { return ((FakeDevice *)device)->running; }
static bool fakeBuiltin(MTDevice device) { return ((FakeDevice *)device)->builtin; }
static int32_t fakeDimensions(MTDevice device, int32_t *width, int32_t *height) {
    FakeDevice *fake = (FakeDevice *)device;
    *width = fake->width;
    *height = fake->height;
    return 0;
}
static void frameworkAlreadyLoaded(void) {}
static void resetFakes(void) {
    assert(activeMonitor == NULL);
    pthread_once(&loadOnce, frameworkAlreadyLoaded);
    api = (MTFunctions) {
        .createList = fakeList, .registerCallback = fakeRegister,
        .unregisterCallback = fakeUnregister, .start = fakeStart, .stop = fakeStop,
        .isRunning = fakeRunning, .isBuiltIn = fakeBuiltin,
        .surfaceDimensions = fakeDimensions, .sensorDimensions = fakeDimensions,
        .available = true
    };
    first = (FakeDevice) { .mayRun = true, .builtin = true, .width = 120, .height = 80 };
    second = (FakeDevice) { .mayRun = true, .width = 140, .height = 90 };
    unrelated = (FakeDevice) { .mayRun = true, .width = 200, .height = 8 };
    listed[0] = &first;
    listed[1] = &second;
    listed[2] = &unrelated;
    listedCount = 1;
    received = receivedCount = 0;
    receivedInvalid = false;
}
static void recordFrame(const TLMTContact *contacts, int32_t count, double timestamp,
                        int32_t device, void *context) {
    (void)timestamp;
    assert(device >= 0);
    assert(context == &received);
    ++received;
    receivedCount = count;
    receivedInvalid = count == 1 && contacts[0].identifier == -1 && isnan(contacts[0].x) && isnan(contacts[0].y);
}
static MTContact touch(int32_t identifier, float x, float y) {
    MTContact contact = { .identifier = identifier, .state = 4 };
    contact.normalized.position = (MTPoint) { x, y };
    return contact;
}
static TLMTMonitor *startFake(void) {
    TLMTMonitor *monitor = TLMTMonitorCreate();
    assert(monitor);
    assert(TLMTMonitorStart(monitor, recordFrame, &received));
    return monitor;
}
static void testStartStopAndLateCallback(void) {
    resetFakes();
    TLMTMonitor *monitor = startFake();
    assert(TLMTMonitorStart(monitor, recordFrame, &received));
    assert(first.starts == 1 && first.registrations == 1);
    assert(TLMTMonitorDeviceCount(monitor) == 1);
    MTContact contact = touch(7, 0.1, 0.5);
    assert(receiveFrame(&first, &contact, 1, 1, 1) == 0);
    assert(received == 1 && receivedCount == 1 && !receivedInvalid);
    receiveFrame(&second, &contact, 1, 1, 1);
    assert(received == 1);
    TLMTMonitorStop(monitor);
    TLMTMonitorStop(monitor);
    receiveFrame(&first, &contact, 1, 2, 2);
    assert(received == 1 && first.stops == 1 && first.unregistrations == 1);
    assert(TLMTMonitorDeviceCount(monitor) == 0);
    assert(TLMTMonitorStart(monitor, recordFrame, &received));
    assert(first.starts == 2);
    TLMTMonitorDestroy(monitor);
    assert(first.stops == 2 && activeMonitor == NULL);
    ++tests;
}
static void testMalformedFramesCancelInsteadOfLift(void) {
    resetFakes();
    TLMTMonitor *monitor = startFake();
    MTContact contacts[2] = { touch(1, 0.02, 0.5), touch(2, NAN, 0.6) };
    receiveFrame(&first, contacts, 2, 1, 1);
    assert(receivedInvalid); // Never becomes one valid edge finger.
    receiveFrame(&first, NULL, 1, 2, 2);
    assert(receivedInvalid);
    receiveFrame(&first, contacts, 33, 3, 3);
    assert(receivedInvalid); // Must not dereference beyond the supplied array.
    receiveFrame(&first, contacts, -1, 4, 4);
    assert(receivedInvalid);
    receiveFrame(&first, NULL, 0, NAN, 5);
    assert(receivedInvalid); // Must not become a finger-up.
    contacts[1] = touch(1, 0.3, 0.3);
    receiveFrame(&first, contacts, 2, 6, 6);
    assert(receivedInvalid); // Duplicate active identifiers are invalid.
    contacts[0].state = 99;
    receiveFrame(&first, contacts, 1, 7, 7);
    assert(receivedInvalid);
    TLMTDiagnostics diagnostics;
    TLMTMonitorCopyDiagnostics(monitor, &diagnostics);
    assert(diagnostics.invalidFrames == 7 && diagnostics.hasReceivedFrame);
    contacts[0].state = 5;
    receiveFrame(&first, contacts, 1, 8, 8);
    assert(receivedCount == 0 && !receivedInvalid); // Real lift is still a lift.
    TLMTMonitorDestroy(monitor);
    ++tests;
}
static void testFailuresAndSingleMonitorOwnership(void) {
    resetFakes();
    TLMTMonitor *monitor = TLMTMonitorCreate();
    assert(!TLMTMonitorStart(NULL, recordFrame, &received));
    assert(!TLMTMonitorStart(monitor, NULL, &received));
    api.available = false;
    assert(!TLMTMonitorStart(monitor, recordFrame, &received));
    api.available = true;
    listedCount = 0;
    assert(!TLMTMonitorStart(monitor, recordFrame, &received));
    assert(monitor->deviceList == NULL);
    listedCount = 1;
    first.mayRun = false;
    assert(!TLMTMonitorStart(monitor, recordFrame, &received));
    assert(first.starts == 1 && first.stops == 1 && activeMonitor == NULL);
    first.mayRun = true;
    assert(TLMTMonitorStart(monitor, recordFrame, &received));
    TLMTMonitor *other = TLMTMonitorCreate();
    assert(!TLMTMonitorStart(other, recordFrame, &received));
    TLMTMonitorDestroy(other);
    assert(activeMonitor == monitor && first.running);
    TLMTMonitorDestroy(monitor);
    TLMTMonitorDestroy(NULL);
    ++tests;
}
static void testPartialFailureAndDisconnectHealth(void) {
    resetFakes();
    listedCount = 3;
    second.mayRun = false;
    TLMTMonitor *monitor = startFake();
    assert(TLMTMonitorDeviceCount(monitor) == 1);
    assert(unrelated.starts == 0); // Excludes Touch Bar-shaped hardware.
    MTContact contact = touch(1, 0.2, 0.2);
    receiveFrame(&second, &contact, 1, 1, 1);
    assert(received == 0);
    assert(TLMTMonitorCheckHealth(monitor));
    first.running = false;
    assert(!TLMTMonitorCheckHealth(monitor));
    assert(TLMTMonitorDeviceCount(monitor) == 0);
    assert(first.stops == 1 && second.stops == 1);
    assert(strstr(TLMTMonitorStatus(monitor), "Reconnect"));
    TLMTMonitorDestroy(monitor);
    ++tests;
}
static void testRepeatedReconnectWithReplacementDevice(void) {
    resetFakes();
    TLMTMonitor *monitor = startFake();
    MTContact contact = touch(1, 0.02, 0.5);
    FakeDevice *current = &first;
    for (int cycle = 0; cycle < 128; ++cycle) {
        /* A trackpad can disappear, then return under a new device handle. */
        MTCallback lateFrame = current->callback;
        current->running = false;
        assert(!TLMTMonitorCheckHealth(monitor));
        assert(!current->callback && current->starts == current->stops);
        listedCount = 0;
        assert(!TLMTMonitorStart(monitor, recordFrame, &received));

        FakeDevice *replacement = current == &first ? &second : &first;
        listed[0] = replacement;
        listedCount = 1;
        assert(TLMTMonitorStart(monitor, recordFrame, &received));
        assert(TLMTMonitorCheckHealth(monitor));
        assert(TLMTMonitorDeviceCount(monitor) == 1);
        lateFrame(current, &contact, 1, cycle, cycle);
        TLMTDiagnostics diagnostics;
        TLMTMonitorCopyDiagnostics(monitor, &diagnostics);
        assert(!diagnostics.hasReceivedFrame && received == cycle);
        replacement->callback(replacement, &contact, 1, cycle, cycle);
        assert(received == cycle + 1 && receivedCount == 1 && !receivedInvalid);
        current = replacement;
    }
    TLMTMonitorDestroy(monitor);
    assert(first.registrations == first.unregistrations && first.starts == first.stops);
    assert(second.registrations == second.unregistrations && second.starts == second.stops);
    assert(!first.callback && !second.callback && activeMonitor == NULL);
    ++tests;
}
static void testReadOnlyProbeAndUnverifiedRunningState(void) {
    resetFakes();
    listedCount = 3;
    char output[512];
    TLMTProbe(output, sizeof(output));
    assert(strstr(output, "1 built-in") && strstr(output, "1 external") && strstr(output, "1 other"));
    assert(first.starts == 0 && second.starts == 0 && unrelated.starts == 0);
    char tiny[2] = { 'x', 'x' };
    TLMTProbe(tiny, sizeof(tiny));
    assert(tiny[1] == '\0');
    TLMTProbe(NULL, 0);
    api.isRunning = NULL;
    TLMTMonitor *monitor = startFake();
    TLMTDiagnostics diagnostics;
    TLMTMonitorCopyDiagnostics(monitor, &diagnostics);
    assert(!diagnostics.runningStateKnown && !diagnostics.hasReceivedFrame);
    assert(strstr(TLMTMonitorStatus(monitor), "unverified"));
    TLMTMonitorDestroy(monitor);
    api.surfaceDimensions = NULL;
    api.sensorDimensions = NULL;
    assert(!isTrackpad(&first)); // Being built in alone cannot identify a trackpad.
    ++tests;
}
static pthread_mutex_t testMutex = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t testCondition = PTHREAD_COND_INITIALIZER;
static bool callbackEntered, mayFinish, callbackFinished;
static void blockingCallback(const TLMTContact *contacts, int32_t count, double timestamp,
                             int32_t device, void *context) {
    (void)contacts; (void)count; (void)timestamp; (void)device; (void)context;
    pthread_mutex_lock(&testMutex);
    callbackEntered = true;
    pthread_cond_broadcast(&testCondition);
    while (!mayFinish) pthread_cond_wait(&testCondition, &testMutex);
    callbackFinished = true;
    pthread_mutex_unlock(&testMutex);
}
static void *sendOnFrameworkThread(void *unused) {
    (void)unused;
    receiveFrame(&first, NULL, 0, 1, 1);
    return NULL;
}
static void *releaseCallbackSoon(void *unused) {
    (void)unused;
    struct timespec delay = { .tv_nsec = 30000000 };
    nanosleep(&delay, NULL);
    pthread_mutex_lock(&testMutex);
    mayFinish = true;
    pthread_cond_broadcast(&testCondition);
    pthread_mutex_unlock(&testMutex);
    return NULL;
}
static void testStopWaitsForClientCallback(void) {
    resetFakes();
    callbackEntered = mayFinish = callbackFinished = false;
    TLMTMonitor *monitor = TLMTMonitorCreate();
    assert(TLMTMonitorStart(monitor, blockingCallback, NULL));
    pthread_t sender, releaser;
    assert(pthread_create(&sender, NULL, sendOnFrameworkThread, NULL) == 0);
    pthread_mutex_lock(&testMutex);
    while (!callbackEntered) pthread_cond_wait(&testCondition, &testMutex);
    pthread_mutex_unlock(&testMutex);
    assert(pthread_create(&releaser, NULL, releaseCallbackSoon, NULL) == 0);
    TLMTMonitorStop(monitor);
    assert(callbackFinished); // Client context may safely be freed now.
    pthread_join(sender, NULL);
    pthread_join(releaser, NULL);
    TLMTMonitorDestroy(monitor);
    ++tests;
}
int main(void) {
    testStartStopAndLateCallback();
    testMalformedFramesCancelInsteadOfLift();
    testFailuresAndSingleMonitorOwnership();
    testPartialFailureAndDisconnectHealth();
    testRepeatedReconnectWithReplacementDevice();
    testReadOnlyProbeAndUnverifiedRunningState();
    testStopWaitsForClientCallback();
    printf("Passed %d C bridge lifecycle tests (fake hardware; no system actions).\n", tests);
    return 0;
}
