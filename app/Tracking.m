#import "Tracking.h"
#import <QuartzCore/QuartzCore.h>
#include <stdio.h>
#include <stdatomic.h>

@implementation MN1Tracking {
    dispatch_queue_t _queue;
    atomic_uint _generation;
    MN1TrackingState _state;
}

- (instancetype)init {
    if (!(self=[super init])) return nil;
    atomic_init(&_generation,0);
    _queue=dispatch_queue_create("local.mn1.sensor", DISPATCH_QUEUE_SERIAL);
    return self;
}

- (MN1TrackingState)state {
    MN1TrackingState s;
    @synchronized(self) { s=_state; }
    double age=CACurrentMediaTime()-s.updated;
    if (age>0.18) s.head=(MN1Position){0};
    return s;
}

- (void)stop {
    atomic_fetch_add(&_generation,1);
    @synchronized(self) { _state=(MN1TrackingState){0}; }
}

- (void)start {
    [self stop];
    unsigned generation=atomic_load(&_generation);
    dispatch_async(_queue, ^{
        BOOL trace=[NSProcessInfo.processInfo.arguments containsObject:@"--trace-sensor"];
        unsigned traceRemaining=160;
        double nextSample=0, nextReport=0;
        while (atomic_load(&self->_generation)==generation) {
            MN1Tracker *tracker=NULL;
            MN1TrackingState s={0};
            s.error=mn1_tracker_open(&tracker);
            double window=CACurrentMediaTime();
            unsigned frames=0;
            MN1Filter filter={0};
            while (!s.error && atomic_load(&self->_generation)==generation) {
                MN1Sample sample;
                int count=mn1_tracker_read(tracker,&sample,35);
                if (count<0) { s.error=count; break; }
                if (!count) continue;
                double now=CACurrentMediaTime();
                frames+=count;
                if (now-window>=0.75) {
                    s.rate=frames/(now-window);
                    frames=0;
                    window=now;
                }
                MN1Position position={0};
                int valid=mn1_sample_position(&sample,&position);
                s.unrecognized=valid<0;
                if (valid==1 && mn1_filter_position(&filter,position,now,&s.head)) s.updated=now;
                if (trace && traceRemaining && valid && now>=nextSample) {
                    --traceRemaining;
                    nextSample=now+0.1;
                    printf("sensor %u %u ",sample.sequence,sample.time_ms);
                    for (unsigned j=0; j<sizeof(sample.payload); ++j) printf("%02x",sample.payload[j]);
                    printf(" result=%d head=%.2f,%.2f,%.2f\n",valid,position.x,position.y,position.z);
                    fflush(stdout);
                }
                if (trace && now>=nextReport) {
                    nextReport=now+10;
                    printf("IF3 seq=%u ms=%u rate=%.2f pose=%s\n",sample.sequence,sample.time_ms,
                        s.rate,now-s.updated<0.18 ? "tracking" : "fixed");
                    fflush(stdout);
                }
                @synchronized(self) {
                    if (atomic_load(&self->_generation)==generation) self->_state=s;
                }
            }
            mn1_tracker_close(tracker);
            if (s.error) {
                @synchronized(self) {
                    if (atomic_load(&self->_generation)==generation)
                        self->_state=(MN1TrackingState){.error=s.error};
                }
                // Permit reattachment, but do not spin against another IF3 owner.
                for (int i=0; i<20 && atomic_load(&self->_generation)==generation; ++i)
                    [NSThread sleepForTimeInterval:0.05];
            }
        }
    });
}
@end
