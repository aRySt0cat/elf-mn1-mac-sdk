#import <MetalKit/MetalKit.h>
#import "Frame.h"
#import "MN1.h"
#import "Tracking.h"

@interface MN1Renderer : NSObject <MTKViewDelegate>
- (instancetype)initWithView:(MTKView *)view display:(CGDirectDisplayID)display error:(NSError **)error;
- (BOOL)loadStereoImage:(NSURL *)url error:(NSError **)error;
- (void)showDemo;
@property (nonatomic) unsigned mode;
@property (nonatomic) float distanceMM;
@property (nonatomic) float phase;
@property (nonatomic) BOOL follows;
@property (nonatomic, strong) MN1Tracking *tracking;
@property (nonatomic, readonly) uint64_t presented;
@property (atomic, readonly) NSString *gpuError;
@end
