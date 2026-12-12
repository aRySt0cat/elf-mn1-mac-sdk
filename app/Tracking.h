#import <Foundation/Foundation.h>
#import "MN1.h"

typedef struct {
    MN1Position head;
    double updated;
    float rate;
    int error;
    BOOL unrecognized;
} MN1TrackingState;

// Polling and publication are independent of the Metal view's frame rate.
@interface MN1Tracking : NSObject
- (void)start;
- (void)stop;
- (MN1TrackingState)state;
@end
