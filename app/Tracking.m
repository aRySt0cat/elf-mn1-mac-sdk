#import "Tracking.h"
#include <stdio.h>

@implementation MN1Tracking {
    MN1Stream *_stream;
    int _error;
    unsigned _traceRemaining;
    double _nextSample;
}
- (void)start {
    [self stop];
    _error=mn1_stream_start(&_stream);
    _traceRemaining=[NSProcessInfo.processInfo.arguments containsObject:@"--trace-sensor"] ? 160 : 0;
}
- (void)stop {
    mn1_stream_stop(_stream);
    _stream=NULL;
    _error=0;
}
- (void)dealloc { mn1_stream_stop(_stream); }
- (MN1TrackingState)state {
    if (_error) return (MN1TrackingState){.error=_error};
    MN1Sample sample;
    MN1StreamState s=mn1_stream_snapshot(_stream,_traceRemaining ? &sample : NULL);
    if (_traceRemaining && s.received>_nextSample) {
        --_traceRemaining;
        _nextSample=s.received+.1;
        printf("sensor %u %u ",sample.sequence,sample.time_ms);
        for (unsigned j=0;j<sizeof(sample.payload);j++) printf("%02x",sample.payload[j]);
        printf(" rate=%.1f\n",s.rate);
        fflush(stdout);
    }
    return s;
}
@end
