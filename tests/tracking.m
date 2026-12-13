// Test the production worker with a deterministic in-process transport.
// No USB device is opened by this test.
#import "Tracking.h"
#include <assert.h>
#include <errno.h>
#include <stdatomic.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>

struct MN1Tracker { uint32_t counter; };
static struct MN1Tracker source;
static atomic_int pattern;
static atomic_int connected;

int mn1_tracker_open(MN1Tracker **out) {
    assert(atomic_exchange(&connected,1)==0);
    *out=&source;
    return 0;
}
int mn1_tracker_read(MN1Tracker *t, MN1Sample *s, int timeout_ms) {
    (void)timeout_ms;
    usleep(5500);
    *s=(MN1Sample){.sequence=++t->counter,.time_ms=t->counter*6};
    int x=atomic_load(&pattern);
    if (x==1) return 1;
    if (x==2) {memset(s->payload,0x27,sizeof(s->payload));return 1;}
    if (x==3) return -ENODEV;
    int32_t eyes[6]={192,-x*16-504,7040,192,-x*16+504,7040};
    memcpy(s->payload,eyes,sizeof(eyes));
    return 1;
}
void mn1_tracker_close(MN1Tracker *t) {
    if (t) assert(atomic_exchange(&connected,0)==1);
}

static BOOL waitUntil(BOOL (^condition)(void), int ms) {
    for (int i=0; i<ms; i+=5) {
        if (condition()) return YES;
        usleep(5000);
    }
    return condition();
}

static MN1Position current(MN1Tracking *worker) {
    MN1Pose p=worker.state.pose;
    return mn1_pose_is_current(&p,mn1_now()) ? p.head : (MN1Position){0};
}

int main(void) { @autoreleasepool {
    MN1Tracking *worker=[MN1Tracking new];
    atomic_store(&pattern,-40);
    [worker start];
    assert(waitUntil(^BOOL{ return current(worker).x < -35; },500));
    atomic_store(&pattern,70);
    assert(waitUntil(^BOOL{ return current(worker).x > 65; },500));
    atomic_store(&pattern,1);
    usleep(45000);
    assert(current(worker).z==440);
    assert(waitUntil(^BOOL{ return current(worker).z==0; },350));
    atomic_store(&pattern,2);
    assert(waitUntil(^BOOL{ return worker.state.unrecognized && current(worker).z==0; },300));
    atomic_store(&pattern,3);
    assert(waitUntil(^BOOL{ return worker.state.error==-ENODEV && current(worker).z==0; },300));
    atomic_store(&pattern,28);
    assert(waitUntil(^BOOL{ return current(worker).x==28; },1650));
    [worker stop];
    assert(current(worker).z==0 && waitUntil(^BOOL{ return !atomic_load(&connected); },200));
    puts("tracking worker: test poses, brief occlusion, loss, invalid samples, reconnect and stop OK");
    return 0;
} }
