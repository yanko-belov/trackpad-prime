#ifndef TRACKPAD_PRIME_MULTITOUCH_BRIDGE_H
#define TRACKPAD_PRIME_MULTITOUCH_BRIDGE_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct TLMTMonitor TLMTMonitor;

typedef struct {
    int32_t identifier;
    double x;
    double y;
} TLMTContact;

/* Aggregate health only. No device identifiers, contact data, or timestamps. */
typedef struct {
    bool started;
    bool runningStateKnown;
    bool hasReceivedFrame;
    int32_t deviceCount;
    uint64_t invalidFrames;
} TLMTDiagnostics;

/* Contacts are valid only during the callback, on a framework-owned thread.
   Copy them before returning. Coordinates have their origin at bottom left.
   The callback must not call a monitor lifecycle function. */
typedef void (*TLMTFrameCallback)(const TLMTContact *contacts, int32_t count,
                                double timestamp, int32_t deviceIndex,
                                void *context);

/* Call lifecycle functions on one serial thread. Only one monitor may run at
   once. Stop guarantees that no further client callbacks use the context. */
TLMTMonitor *TLMTMonitorCreate(void);
void TLMTMonitorDestroy(TLMTMonitor *monitor);
bool TLMTMonitorStart(TLMTMonitor *monitor, TLMTFrameCallback callback, void *context);
void TLMTMonitorStop(TLMTMonitor *monitor);
int32_t TLMTMonitorDeviceCount(const TLMTMonitor *monitor);
const char *TLMTMonitorStatus(const TLMTMonitor *monitor);
/* Checks existing devices; does not open or reconnect hardware. A false result
   stops the monitor. Reconnection is an explicit subsequent Start. */
bool TLMTMonitorCheckHealth(TLMTMonitor *monitor);
void TLMTMonitorCopyDiagnostics(const TLMTMonitor *monitor, TLMTDiagnostics *diagnostics);

/* Read-only enumeration: does not start devices or request permissions. */
void TLMTProbe(char *buffer, size_t capacity);

#ifdef __cplusplus
}
#endif
#endif
