#include "MN1.h"
#include <errno.h>
#include <math.h>
#include <stddef.h>

int mn1_eye_projection(MN1Position eye, float near_mm, float far_mm,
                       int zero_to_one, MN1Projection *projection) {
    if (!projection || !isfinite(eye.x) || !isfinite(eye.y) || !isfinite(eye.z) ||
        eye.z <= 0 || !isfinite(near_mm) || !isfinite(far_mm) || near_mm <= 0 ||
        far_mm <= near_mm || (zero_to_one != 0 && zero_to_one != 1)) return -EINVAL;
    const float w=68.04f, h=136.08f;
    const float range=far_mm-near_mm;
    *projection=(MN1Projection){.m={
        [0]=2*eye.z/w, [5]=2*eye.z/h,
        [8]=-2*eye.x/w, [9]=-2*eye.y/h,
        [10]=-(far_mm+(zero_to_one ? 0 : near_mm))/range, [11]=-1,
        [14]=-(zero_to_one ? 1 : 2)*near_mm*(far_mm/range)
    }};
    return 0;
}

int mn1_optics(float distance_mm, float phase, MN1Optics *result) {
    return mn1_view_optics((MN1Position){0,0,distance_mm}, phase, result);
}

int mn1_view_optics(MN1Position head, float phase, MN1Optics *result) {
    if (!result || !isfinite(head.x) || !isfinite(head.y) || !isfinite(head.z) ||
        head.z < 250 || head.z > 800 || fabsf(head.x)>head.z || fabsf(head.y)>head.z ||
        !isfinite(phase)) return -EINVAL;

    // Residual phase relative to the measured 0.37670 / 0.07748 carrier.
    // Two camera poses gave a +0.26 cycle change (equivalently -0.74
    // after unwrapping). Model the slanted lens as -3 cycles per unit
    // horizontal viewing slope. This is a fit to one panel, not an EDID field.
    // The aperture's pixel Y points down. Linearize the angular response
    // at the centre so both the phase and its spatial gradient follow the viewer.
    const float u = head.x / head.z, v = -head.y / head.z;
    const float slant = 0.1243f, bend = 0.48f;
    const float f = 1.0f / sqrtf(1 + bend*(u*u + v*v));
    const float a = (u - slant*v)*f;
    const float correction = bend * a * f;
    const float horizontal = 3.0f * 0.063f / head.z * f;
    const float dx = -0.369f / 540.0f + horizontal*(1-u*correction);
    const float dy =  0.113f / 1080.0f - horizontal*(slant+v*correction);
    // Mask maximum for the left eye is a quarter-cycle above the phase
    // at the nose. Anchor distance corrections at the aperture centre.
    float shift = remainderf(phase, 1) + 0.25f - 3.0f*a - dx*539.5f - dy*1079.5f;
    *result = (MN1Optics){
        .cycles_x = 0.37670f + dx,
        .cycles_y = 0.07748f + dy,
        .red = -0.300f + shift,
        .green = -0.083f + shift,
        .blue = 0.193f + shift
    };
    return 0;
}

static uint32_t encode_turn(float cycles) {
    return (uint32_t)(int64_t)(remainder((double)cycles, 1.0) * 4294967296.0);
}

int mn1_pack_optics(const MN1Optics *o, MN1Mask *mask) {
    if (!o || !mask || !isfinite(o->cycles_x) || !isfinite(o->cycles_y) ||
        !isfinite(o->red) || !isfinite(o->green) || !isfinite(o->blue)) return -EINVAL;
    *mask = (MN1Mask){encode_turn(o->cycles_x), encode_turn(o->cycles_y),
                       encode_turn(o->red), encode_turn(o->green), encode_turn(o->blue)};
    return 0;
}

int mn1_weave_rgba(const MN1Optics *optics, const uint8_t *left, const uint8_t *right,
                   int source_stride, uint8_t *output, int output_stride) {
    const int width = 1080, height = 2160;
    if (!optics || !left || !right || !output || source_stride < width*4 || output_stride < width*4)
        return -EINVAL;
    MN1Mask mask;
    if (mn1_pack_optics(optics, &mask)) return -EINVAL;
    for (int y=0; y<height; ++y) {
        const uint8_t *l = left + (size_t)y * source_stride;
        const uint8_t *r = right + (size_t)y * source_stride;
        uint8_t *dst = output + (size_t)y * output_stride;
        uint32_t p = y*mask.step_y + 0x40000000u;
        for (int x=0; x<width; ++x, p+=mask.step_x) {
            dst[4*x] = ((p + mask.red) >> 31) ? r[4*x] : l[4*x];
            dst[4*x+1] = ((p + mask.green) >> 31) ? r[4*x+1] : l[4*x+1];
            dst[4*x+2] = ((p + mask.blue) >> 31) ? r[4*x+2] : l[4*x+2];
            dst[4*x+3] = 255;
        }
    }
    return 0;
}
