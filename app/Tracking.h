#import <Foundation/Foundation.h>
#import "MN1.h"

typedef MN1StreamState MN1TrackingState;

// Main-thread owner. The SDK handles threading, USB retries and filtering.
@interface MN1Tracking : NSObject
- (void)start;
- (void)stop;
- (MN1TrackingState)state;
@end
