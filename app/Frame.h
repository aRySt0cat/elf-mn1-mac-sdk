#ifndef MN1_FRAME_H
#define MN1_FRAME_H

#ifdef __METAL_VERSION__
#include <metal_stdlib>
typedef metal::float2 MN1Size;
#else
#include <simd/simd.h>
#include "MN1Optics.h"
typedef simd_float2 MN1Size;
#endif

// This header and MN1Optics.h are also prepended to the runtime Metal source.
typedef struct {
    MN1Size size;
    float time;
    unsigned int mode;
    unsigned int hasImage;
    float panelLeft, panelWidth;
    unsigned int monoImage;
    MN1Eyes cameras;
    MN1AdaptiveMask mask;
} Frame;

enum {
    MN1DefaultDistanceMM = 380,
    MN1Mono = 0,
    MN1SideBySide = 1,
    MN1SideBySideLabels = 2,
    MN1SignalMap = 3,
    MN1Stripes = 4,
    MN1Border = 5,
    MN1Channels = 6,
    MN1ChannelsReversed = 7,
    MN1Stereo = 8,
    MN1StereoLabels = 9
};

#endif
