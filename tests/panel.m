#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#define MN1_OPTICS_IMPLEMENTATION
#import "MN1.h"
#import "Frame.h"
#include <math.h>
#include <stdint.h>
#include <stdio.h>

// 16:9 signal at one sixth of 4K; its 1:2 portrait aperture is [230,410).
enum { Width = 640, Height = 360, First = 230, End = 410 };
static const uint32_t Black = 0xff000000, Red = 0xff0000ff, Blue = 0xffff0000;

static BOOL hasPixel(uint32_t *pixels, int x, int y, uint32_t color, unsigned mode) {
    if (pixels[y*Width+x] == color) return YES;
    fprintf(stderr, "mode %u at (%d,%d): got %08x, expected %08x\n",
        mode, x, y, pixels[y*Width+x], color);
    return NO;
}

// Exercise the native raster. A scaled preview can hide a half-pixel offset,
// a vertical inversion, or filtering across the split between eye images.
static BOOL checkStereo(id<MTLDevice> gpu, id<MTLCommandQueue> queue,
                        id<MTLRenderPipelineState> state, id<MTLTexture> image) {
    enum { W = 3840, H = 2160, X = 1380, P = 1080, N = P*H };
    MN1Optics o;
    if (mn1_optics(249,0,&o) >= 0 || mn1_optics(801,0,&o) >= 0 ||
        mn1_optics(380,NAN,&o) >= 0 || mn1_optics(380,0,NULL) >= 0) return NO;
    MTLTextureDescriptor *desc = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm
        width:W height:H mipmapped:NO];
    desc.storageMode = MTLStorageModeShared;
    desc.usage = MTLTextureUsageRenderTarget;
    id<MTLTexture> target = [gpu newTextureWithDescriptor:desc];
    if (!target) return NO;
    NSMutableData *memory = [NSMutableData dataWithLength:(W*H+3*N)*sizeof(uint32_t)];
    uint32_t *pixels = memory.mutableBytes;
    uint32_t *left = pixels + W*H, *right = left + N, *cpu = right + N;
    uint32_t yellow = 0xff00ffff, pair[] = {yellow,Blue,yellow,Blue};
    [image replaceRegion:MTLRegionMake2D(0,0,2,2) mipmapLevel:0 withBytes:pair bytesPerRow:8];
    for (int i=0; i<N; i++) { left[i] = yellow; right[i] = Blue; }
    if (mn1_weave_rgba(&o,(void *)left,(void *)right,P*4-1,(void *)cpu,P*4) >= 0) return NO;
    double centroid[2][2] = {0};
    for (int test=0; test<8; test++) {
        Frame frame = { .size = {W,H}, .mode = test==3 ? MN1StereoLabels : MN1Stereo,
                        .hasImage = test<6, .panelLeft = X, .panelWidth = P };
        MN1Size head = {0,0};
        if (test>=4) head = test%2 ? (MN1Size){85,72} : (MN1Size){-85,-72};
        float shift = test==1 ? 0.5f : test==2 ? -0.17f : 0;
        MN1Optics optics;
        MN1Position viewer = {head.x,head.y,test==2 ? 600 : MN1DefaultDistanceMM};
        float dy=test>=4 ? 4 : 0, dz=test>=4 ? 7 : 0;
        frame.cameras=(MN1Eyes){{head.x-31.5f,head.y-dy,viewer.z-dz},{head.x+31.5f,head.y+dy,viewer.z+dz}};
        if (mn1_adaptive_mask(frame.cameras,shift,&frame.mask)) return NO;
        if (mn1_view_optics(viewer,shift,&optics)) return NO;
        if (test == 0) o = optics;
        if (test == 1 && (fabsf(optics.red-o.red-.5f) > 1e-5f ||
            fabsf(optics.green-o.green-.5f) > 1e-5f ||
            fabsf(optics.blue-o.blue-.5f) > 1e-5f)) return NO;
        if (test == 2 && !(optics.cycles_x < o.cycles_x && optics.cycles_y > o.cycles_y))
            return NO;
        if (mn1_weave_adaptive_rgba(&frame.mask,(void *)left,(void *)right,P*4,(void *)cpu,P*4)) return NO;
        MTLRenderPassDescriptor *pass = [MTLRenderPassDescriptor renderPassDescriptor];
        pass.colorAttachments[0].texture = target;
        pass.colorAttachments[0].storeAction = MTLStoreActionStore;
        id<MTLCommandBuffer> buffer = [queue commandBuffer];
        id<MTLRenderCommandEncoder> draw = [buffer renderCommandEncoderWithDescriptor:pass];
        [draw setRenderPipelineState:state];
        [draw setFragmentBytes:&frame length:sizeof(frame) atIndex:0];
        [draw setFragmentTexture:image atIndex:0];
        [draw drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
        [draw endEncoding];
        [buffer commit];
        [buffer waitUntilCompleted];
        if (buffer.status != MTLCommandBufferStatusCompleted) return NO;
        [target getBytes:pixels bytesPerRow:W*4 fromRegion:MTLRegionMake2D(0,0,W,H) mipmapLevel:0];
        if (test>=6) {
            // At time zero the blue satellite is behind the panel. Its
            // projection must move with the observer in X and opposite Y in the raster.
            int count=0;
            for (int y=H/3; y<2*H/3; ++y) for (int x=P*3/4; x<P; ++x) {
                uint32_t color=pixels[y*W+X+x];
                int red=color&255, blue=(color>>16)&255;
                if (blue>110 && blue>red+50) {
                    centroid[test-6][0]+=x;
                    centroid[test-6][1]+=y;
                    count++;
                }
            }
            if (count<100) return NO;
            for (int coord=0; coord<2; coord++) centroid[test-6][coord]/=count;
            continue;
        }
        int mismatches=0, redOn=0, different=0;
        for (int y=0; y<H; ++y) {
            if (pixels[y*W+X-1] != Black || pixels[y*W+X+P] != Black) return NO;
            for (int x=0; x<P; ++x) {
                uint32_t got = pixels[y*W+X+x], expected = cpu[y*P+x];
                redOn += (expected & 255) != 0;
                different += (expected & 255) != ((expected >> 8) & 255);
                if (test==3) {
                    // Outside the letters: infer the selected eye per component
                    // from the two known label background colours.
                    if (y>H/4 && y<3*H/4) continue;
                    if (got==Black) return NO;
                    got = Black | ((got&255)>85 ? 255 : 0) |
                          (((got>>8)&255)<47 ? 0xff00 : 0) |
                          (((got>>16)&255)>90 ? 0xff0000 : 0);
                }
                if (got!=expected) {
                    ++mismatches;
                    MN1Mask c=frame.mask.carrier;
                    MN1RGB f=mn1_residual(frame.mask,x+.5f,y+.5f);
                    uint32_t offsets[]={c.red,c.green,c.blue};
                    for (int k=0;k<3;k++) if ((got^expected)&(255u<<(8*k))) {
                        uint32_t phase=x*c.step_x+y*c.step_y+0x40000000u+offsets[k];
                        double cycles=phase/4294967296.0+f[k];
                        // Only tolerate a difference within 1 ppm of an eye boundary.
                        if (fabs(remainder(cycles,.5))>1e-6) return NO;
                    }
                    if ((got^expected)&0xff000000u) return NO;
                }
            }
        }
        printf("mode %u, eye centre (%.0f,%.0f,%.0f) mm, phase %+.2f: %d CPU/GPU differences\n",
               frame.mode,viewer.x,viewer.y,viewer.z,shift,mismatches);
        // A near-boundary subpixel can round differently with fast GPU rsqrt.
        if (mismatches>N/50000 || abs(redOn-N/2) > N/500 || different<N/3) return NO;
    }
    printf("satellite projection (%.1f, %.1f) -> (%.1f, %.1f) px\n",
        centroid[0][0],centroid[0][1],centroid[1][0],centroid[1][1]);
    return centroid[1][0]>centroid[0][0]+20 && centroid[1][1]<centroid[0][1]-20;
}

int main(int argc, char **argv) { @autoreleasepool {
    if (argc != 2) return 2;
    MN1PixelRect rect;
    if (mn1_panel_viewport(3840,2160,&rect) || rect.x != 1380 || rect.y ||
        rect.width != 1080 || rect.height != 2160) return 1;
    if (mn1_panel_viewport(0,0,&rect) >= 0 || rect.width || rect.height) return 1;
    if (mn1_panel_viewport(Width,Height,&rect) || rect.x != First || rect.width != End-First) return 1;
    id<MTLDevice> gpu = MTLCreateSystemDefaultDevice();
    if (!gpu) { fputs("Metal device unavailable\n", stderr); return 1; }
    NSError *error = nil;
    NSString *source = [NSString stringWithContentsOfFile:@(argv[1])
        encoding:NSUTF8StringEncoding error:&error];
    id<MTLLibrary> lib = source ? [gpu newLibraryWithSource:source options:nil error:&error] : nil;
    if (!lib) { fprintf(stderr,"%s\n",error.localizedDescription.UTF8String); return 1; }
    MTLRenderPipelineDescriptor *pipeline = [MTLRenderPipelineDescriptor new];
    pipeline.vertexFunction = [lib newFunctionWithName:@"screenVertex"];
    pipeline.fragmentFunction = [lib newFunctionWithName:@"panelFragment"];
    pipeline.colorAttachments[0].pixelFormat = MTLPixelFormatRGBA8Unorm;
    id<MTLRenderPipelineState> state = [gpu newRenderPipelineStateWithDescriptor:pipeline error:&error];
    if (!state) { fprintf(stderr,"%s\n",error.localizedDescription.UTF8String); return 1; }

    MTLTextureDescriptor *input = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm
        width:2 height:2 mipmapped:NO];
    uint32_t eyes[] = {Red, Blue, Red, Blue};
    id<MTLTexture> image = [gpu newTextureWithDescriptor:input];
    [image replaceRegion:MTLRegionMake2D(0,0,2,2) mipmapLevel:0 withBytes:eyes bytesPerRow:8];
    MTLTextureDescriptor *output = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm
        width:Width height:Height mipmapped:NO];
    output.storageMode = MTLStorageModeShared;
    output.usage = MTLTextureUsageRenderTarget;
    id<MTLTexture> target = [gpu newTextureWithDescriptor:output];
    id<MTLCommandQueue> queue = [gpu newCommandQueue];
    if (!image || !target || !queue) return 1;
    NSMutableData *data = [NSMutableData dataWithLength:Width*Height*sizeof(uint32_t)];
    uint32_t *pixels = data.mutableBytes;
    uint32_t unswapped[8] = {0};

    for (unsigned mode = 0; mode <= 7; mode++) {
        Frame frame = { .size = {Width,Height}, .mode = mode, .hasImage = 1,
                        .panelLeft = rect.x, .panelWidth = rect.width };
        MTLRenderPassDescriptor *pass = [MTLRenderPassDescriptor renderPassDescriptor];
        pass.colorAttachments[0].texture = target;
        pass.colorAttachments[0].storeAction = MTLStoreActionStore;
        id<MTLCommandBuffer> buffer = [queue commandBuffer];
        id<MTLRenderCommandEncoder> draw = [buffer renderCommandEncoderWithDescriptor:pass];
        [draw setRenderPipelineState:state];
        [draw setFragmentBytes:&frame length:sizeof(frame) atIndex:0];
        [draw setFragmentTexture:image atIndex:0];
        [draw drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
        [draw endEncoding];
        [buffer commit];
        [buffer waitUntilCompleted];
        if (buffer.status != MTLCommandBufferStatusCompleted) return 1;
        [target getBytes:pixels bytesPerRow:Width*4 fromRegion:MTLRegionMake2D(0,0,Width,Height) mipmapLevel:0];

        if (mode == 3) {
            if (pixels[Height/2*Width] == Black || pixels[Height/2*Width+Width-1] == Black) return 1;
            continue;
        }
        if (!hasPixel(pixels,First-1,Height/2,Black,mode) || !hasPixel(pixels,End,Height/2,Black,mode))
            return 1;
        if (mode <= 1) {
            uint32_t right = mode ? Blue : Red;
            if (!hasPixel(pixels,First,0,Red,mode) || !hasPixel(pixels,Width/2-1,Height/2,Red,mode) ||
                !hasPixel(pixels,Width/2,Height/2,right,mode) || !hasPixel(pixels,End-1,Height-1,right,mode))
                return 1;
        }
        if (mode == 5) {
            uint32_t edge = pixels[First];
            if (edge == Black || !hasPixel(pixels,End-1,0,edge,mode) ||
                !hasPixel(pixels,First,Height-1,edge,mode) || !hasPixel(pixels,End-1,Height-1,edge,mode))
                return 1;
        }
        if (mode == 6 || mode == 7) {
            for (int row = 0; row < 8; row++) {
                int y = (2*row+1) * Height / 16;
                uint32_t sample = pixels[y*Width+First+45];
                if (mode == 6) unswapped[row] = sample;
                else if (sample == unswapped[row]) return 1;
            }
        }
    }
    if (!checkStereo(gpu,queue,state,image)) { fputs("4K stereo check failed\n",stderr); return 1; }
    printf("%s: portrait bounds, SBS eye order, calibration patterns, 4K stereo OK\n", gpu.name.UTF8String);
    return 0;
} }
