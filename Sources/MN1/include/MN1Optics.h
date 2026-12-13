#ifndef MN1_OPTICS_H
#define MN1_OPTICS_H

/* Shared by the CPU and Metal. Frequencies are cycles per physical pixel.
   Offsets apply to R,G,B in that order, independent of the texture format.
   Pixel (0,0) is the upper left of the portrait aperture. */
typedef struct {
    float cycles_x;
    float cycles_y;
    float red;
    float green;
    float blue;
} MN1Optics;

/* Unsigned fixed point. One turn is 2^32, so arithmetic wraps per lens.
   At pixel x,y use p=x*step_x+y*step_y. Select the right eye when the
   high bit of p + channel + 0x40000000u is set. */
typedef struct {
    unsigned int step_x, step_y;
    unsigned int red, green, blue;
} MN1Mask;

/* Positions in mm relative to the portrait panel: right, up, toward viewer.
   Scalar fields keep the ABI identical in C, Swift and Metal. */
typedef struct { float x, y, z; } MN1Position;
typedef struct { MN1Position left, right; } MN1Eyes;
typedef struct {
    MN1Mask carrier;
    MN1Eyes eyes;
    float top, middle, bottom;
} MN1AdaptiveMask;

/* One RGB phase calculation for both the CPU reference and Metal. The
   floating-point residual is added to an integer carrier to avoid drift. */
#if defined(__METAL_VERSION__) || defined(MN1_OPTICS_IMPLEMENTATION)
#ifdef __METAL_VERSION__
#include <metal_stdlib>
typedef metal::float3 MN1RGB;
static inline float mn1_inv_sqrt(float n) { return metal::rsqrt(n); }
#else
#include <math.h>
typedef float MN1RGB __attribute__((ext_vector_type(3)));
static inline float mn1_inv_sqrt(float n) { return 1.f/sqrtf(n); }
#endif

static inline float mn1_smooth(float t) {
    return t<=0 ? 0 : t>=1 ? 1 : t*t*(3-2*t);
}

static inline float mn1_angle(MN1Position eye,float x,float y) {
    float u=(eye.x-x)/eye.z, v=(-eye.y-y)/eye.z;
    return (u-.1243f*v)*mn1_inv_sqrt(1.f+.48f*(u*u+v*v));
}

static inline MN1RGB mn1_residual(MN1AdaptiveMask m,float px,float py) {
    float mmX=(px-540)*.063f, mmY=(py-1080)*.063f;
    float slope=mn1_angle(m.eyes.left,mmX,mmY)+mn1_angle(m.eyes.right,mmX,mmY);
    float x=px/540.f-1, y=py/1080.f-1;
    float shift=-1.5f*slope+m.middle+(m.top-m.middle)*mn1_smooth(-1.5f*y)
                                   +(m.bottom-m.middle)*mn1_smooth(1.5f*y);
    // Two camera positions, 72 regions, per-channel phase in lens cycles.
    const MN1RGB origin={.0114f,.0139f,.0117f}, dx={.0112f,.0127f,-.0044f};
    const MN1RGB dy={.0142f,.0014f,-.0070f}, xx={-.0015f,.0024f,.0048f};
    const MN1RGB yy={.0523f,.0540f,.0306f}, xy={.0147f,.0217f,.0224f};
    return shift+(origin+dx*x+dy*y+xx*x*x-yy*y*y-xy*x*y);
}

// Shared by the Metal vertex path and the optional SceneKit modifier.
// world, eye and head are float3 positions in the same millimetre space.
#define MN1_LIMIT_VERTEX_BODY \
    float3 other=2*head-eye; \
    float2 a=(world.xy*eye.z-world.z*eye.xy)/max(eye.z-world.z,1.f); \
    float2 b=(world.xy*other.z-world.z*other.xy)/max(other.z-world.z,1.f); \
    float2 panelPoint=.5f*(a+b); \
    float radius=length(panelPoint/float2(34.02f,68.04f)); \
    float viewingDistance=length(head-float3(panelPoint,0)); \
    float cap=clamp(viewingDistance/400.f,.72f,1.15f)*mix(1.25f,.32f,smoothstep(.19f,.47f,radius)); \
    float2 d=b-a; \
    float gain=rsqrt(1.f+dot(d,d)/(cap*cap)); \
    float2 shift=.5f*(1.f-gain)*d*(1.f-world.z/max(eye.z,1.f));

#ifdef __METAL_VERSION__
static inline metal::float3 mn1_limited_vertex(metal::float3 world,metal::float3 eye,metal::float3 head) {
    using namespace metal;
    MN1_LIMIT_VERTEX_BODY
    return world+float3(shift,0);
}
#undef MN1_LIMIT_VERTEX_BODY

// xy is an integer panel pixel (not an absolute 4K drawable coordinate).
static inline metal::bool3 mn1_right_channels(MN1AdaptiveMask m,metal::uint2 xy,float offset=0) {
    using namespace metal;
    float3 residual=mn1_residual(m,float(xy.x)+.5f,float(xy.y)+.5f)+offset;
    uint3 extra=uint3(fract(residual)*16777216.f)<<8;
    MN1Mask c=m.carrier;
    uint base=xy.x*c.step_x+xy.y*c.step_y+0x40000000u;
    return (base+uint3(c.red,c.green,c.blue)+extra)>=0x80000000u;
}
#endif
#endif
#endif
