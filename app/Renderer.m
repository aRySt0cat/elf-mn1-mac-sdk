#import "Renderer.h"
#import "MN1.h"
#import <QuartzCore/QuartzCore.h>
#include <stdatomic.h>
#include <stdio.h>

@implementation MN1Renderer {
    CGDirectDisplayID _display;
    id<MTLDevice> _device;
    id<MTLCommandQueue> _queue;
    id<MTLRenderPipelineState> _pipeline;
    id<MTLTexture> _empty, _image;
    CFTimeInterval _start;
    atomic_uint_fast64_t _presented;
    MN1ViewState _view;
    MN1Eyes _alignment;
    unsigned _traceRemaining;
    double _nextTrace;
}
@synthesize gpuError = _gpuError;

- (instancetype)initWithView:(MTKView *)view display:(CGDirectDisplayID)display error:(NSError **)error {
    if (!(self = [super init])) return nil;
    _distanceMM = MN1DefaultDistanceMM;
    _display = display;
    _device = view.device;
    _queue = [_device newCommandQueue];
    NSURL *url = [NSBundle.mainBundle URLForResource:@"Scene" withExtension:@"metal"];
    NSString *source = url ? [NSString stringWithContentsOfURL:url encoding:NSUTF8StringEncoding error:error] : nil;
    if (!source) return nil;
    id<MTLLibrary> library = [_device newLibraryWithSource:source options:nil error:error];
    if (!library) return nil;
    MTLRenderPipelineDescriptor *descriptor = [MTLRenderPipelineDescriptor new];
    descriptor.vertexFunction = [library newFunctionWithName:@"screenVertex"];
    descriptor.fragmentFunction = [library newFunctionWithName:@"panelFragment"];
    descriptor.colorAttachments[0].pixelFormat = view.colorPixelFormat;
    _pipeline = [_device newRenderPipelineStateWithDescriptor:descriptor error:error];
    if (!_pipeline || !_queue) return nil;
    MTLTextureDescriptor *blank = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm
        width:1 height:1 mipmapped:NO];
    _empty = [_device newTextureWithDescriptor:blank];
    if (!_empty) return nil;
    uint32_t black = 0;
    [_empty replaceRegion:MTLRegionMake2D(0,0,1,1) mipmapLevel:0 withBytes:&black bytesPerRow:4];
    _start = CACurrentMediaTime();
    if ([NSProcessInfo.processInfo.arguments containsObject:@"--trace-view"]) _traceRemaining=900;
    atomic_init(&_presented, 0);
    return self;
}

- (BOOL)loadStereoImage:(NSURL *)url error:(NSError **)error {
    MTKTextureLoader *loader = [[MTKTextureLoader alloc] initWithDevice:_device];
    NSDictionary *options = @{ MTKTextureLoaderOptionSRGB: @NO,
                               MTKTextureLoaderOptionOrigin: MTKTextureLoaderOriginTopLeft };
    id<MTLTexture> image = [loader newTextureWithContentsOfURL:url options:options error:error];
    if (!image) return NO;
    if (image.width < 2 || image.width % 2 != 0) {
        if (error) *error = [NSError errorWithDomain:@"MN1" code:1
            userInfo:@{NSLocalizedDescriptionKey: @"左右を等分できる偶数幅のSBS画像を選んでください。"}];
        return NO;
    }
    _image = image;
    return YES;
}

- (void)showDemo { _image = nil; }
- (uint64_t)presented { return atomic_load_explicit(&_presented, memory_order_relaxed); }
- (void)mtkView:(MTKView *)view drawableSizeWillChange:(CGSize)size { (void)view; (void)size; }
- (void)drawInMTKView:(MTKView *)view {
    // A disconnected window may be moved to the primary monitor by AppKit.
    if ([view.window.screen.deviceDescription[@"NSScreenNumber"] unsignedIntValue] != _display ||
        !CGDisplayIsActive(_display) || CGDisplayIsInMirrorSet(_display)) return;
    MTLRenderPassDescriptor *pass = view.currentRenderPassDescriptor;
    id<CAMetalDrawable> drawable = view.currentDrawable;
    if (!pass || !drawable) return;
    MN1PixelRect panel;
    if (mn1_panel_viewport((int32_t)drawable.texture.width, (int32_t)drawable.texture.height, &panel)) return;
    MN1TrackingState sample=self.tracking.state;
    MN1ViewOptions options=mn1_view_defaults();
    options.fixed_distance_mm=self.distanceMM;
    options.follows=self.follows && self.mode!=MN1Mono;
    options.strength=self.mode==MN1Mono ? 0 : 1;
    options.depth_mm=-9;
    options.half_depth_mm=29;
    MN1StereoFrame viewFrame;
    if (mn1_update_view(&_view,&sample.pose,mn1_now(),options,&viewFrame)) return;
    MN1Position head=viewFrame.head;
    BOOL tracked=viewFrame.tracking;
    // Preserve alignment while a viewer covers one eye to read the chart.
    if (self.mode!=MN1StereoLabels || !_alignment.left.z || tracked || !self.follows)
        _alignment=viewFrame.eyes;
    Frame frame = { .size = {(float)drawable.texture.width, (float)drawable.texture.height},
                    .time = (float)(CACurrentMediaTime() - _start), .mode = self.mode, .hasImage = _image != nil,
                    .panelLeft = panel.x, .panelWidth = panel.width, .cameras=viewFrame.cameras,
                    .monoImage = self.mode==MN1Stereo && options.follows && !tracked };
    if (mn1_adaptive_mask(_alignment,self.phase,&frame.mask)) return;
    id<MTLCommandBuffer> buffer = [_queue commandBuffer];
    id<MTLRenderCommandEncoder> encoder = [buffer renderCommandEncoderWithDescriptor:pass];
    [encoder setRenderPipelineState:_pipeline];
    [encoder setFragmentBytes:&frame length:sizeof(frame) atIndex:0];
    [encoder setFragmentTexture:_image ?: _empty atIndex:0];
    [encoder drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
    [encoder endEncoding];
    BOOL report = _traceRemaining && frame.time>=_nextTrace;
    if (report) {
        --_traceRemaining;
        _nextTrace=frame.time+0.19;
    }
    [drawable addPresentedHandler:^(id<MTLDrawable> result) {
        if (result.presentedTime<=0) return;
        uint64_t number=1+atomic_fetch_add_explicit(&self->_presented, 1, memory_order_relaxed);
        if (report) {
            printf("view %.3f %llu %u %d %.2f %.2f %.2f %08x %08x %08x %.1f\n",
                frame.time,number,frame.mode,tracked,head.x,head.y,head.z,
                frame.mask.carrier.step_x,frame.mask.carrier.step_y,frame.mask.carrier.green,
                1000*(result.presentedTime-self->_start-frame.time));
            fflush(stdout);
        }
    }];
    [buffer addCompletedHandler:^(id<MTLCommandBuffer> command) {
        if (command.status == MTLCommandBufferStatusError) {
            NSString *message = command.error.localizedDescription ?: @"Metal command failed";
            dispatch_async(dispatch_get_main_queue(), ^{ self->_gpuError = message; });
        }
    }];
    [buffer presentDrawable:drawable];
    [buffer commit];
}
@end
