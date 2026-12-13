#define MN1_OPTICS_IMPLEMENTATION
#include "MN1.h"
#include <errno.h>
#include <stddef.h>
#include <math.h>

static int usable(MN1Position eye) {
    return isfinite(eye.x) && isfinite(eye.y) && isfinite(eye.z) &&
           eye.z>=220 && eye.z<=830 && fabsf(eye.x)<=900 && fabsf(eye.y)<=900;
}

int mn1_adaptive_mask(MN1Eyes eyes,float phase,MN1AdaptiveMask *mask) {
    if (!mask || !isfinite(phase) || !usable(eyes.left) || !usable(eyes.right) ||
        eyes.left.x>=eyes.right.x) return -EINVAL;
    const float dx=-.369f/540,dy=.113f/1080;
    float origin=remainderf(phase,1)+.25f-dx*539.5f-dy*1079.5f;
    MN1Optics o={.37670f+dx,.07748f+dy,-.300f+origin,-.083f+origin,.193f+origin};
    *mask=(MN1AdaptiveMask){.eyes=eyes,.top=.0175f,.middle=.0175f,.bottom=.0525f};
    return mn1_pack_optics(&o,&mask->carrier);
}

static int valid(const MN1AdaptiveMask *m) {
    return m && usable(m->eyes.left) && usable(m->eyes.right) &&
        m->eyes.left.x<m->eyes.right.x && isfinite(m->top) && isfinite(m->middle) &&
        isfinite(m->bottom) && fabsf(m->top)<=1 && fabsf(m->middle)<=1 && fabsf(m->bottom)<=1;
}
static uint32_t extra(float phase) {
    return (uint32_t)((phase-floorf(phase))*16777216.f)<<8;
}
static int channels(const MN1AdaptiveMask *m,int x,int y) {
    MN1RGB residual=mn1_residual(*m,x+.5f,y+.5f);
    MN1Mask c=m->carrier;
    uint32_t base=x*c.step_x+y*c.step_y+0x40000000u;
    return (int)(((base+c.red+extra(residual.x))>>31)
             | (((base+c.green+extra(residual.y))>>31)<<1)
             | (((base+c.blue+extra(residual.z))>>31)<<2));
}
int mn1_adaptive_channels(const MN1AdaptiveMask *m,int x,int y) {
    if (!valid(m) || x<0 || y<0 || x>=1080 || y>=2160) return -EINVAL;
    return channels(m,x,y);
}
int mn1_weave_adaptive_rgba(const MN1AdaptiveMask *m,const uint8_t *l,const uint8_t *r,
                             int stride,uint8_t *dst,int out_stride) {
    if (!valid(m) || !l || !r || !dst || stride<4320 || out_stride<4320) return -EINVAL;
    for (int y=0;y<2160;y++) {
        for (int x=0;x<1080;x++) {
            int bits=channels(m,x,y);
            size_t i=(size_t)y*stride+x*4;
            uint8_t *o=dst+(size_t)y*out_stride+x*4;
            o[0]=(bits&1 ? r:l)[i];
            o[1]=(bits&2 ? r:l)[i+1];
            o[2]=(bits&4 ? r:l)[i+2];
            o[3]=255;
        }
    }
    return 0;
}

static MN1Position project(MN1Position e,MN1Position p) {
    return (MN1Position){(p.x*e.z-p.z*e.x)/(e.z-p.z),(p.y*e.z-p.z*e.y)/(e.z-p.z),0};
}
int mn1_limit_disparity(MN1Eyes cameras,MN1Position p,MN1Eyes *out) {
    MN1Position l=cameras.left,r=cameras.right;
    if (!out || !usable(l) || !usable(r) || !isfinite(p.x+p.y+p.z) ||
        p.z>fminf(l.z,r.z)-1) return -EINVAL;
    MN1Position a=project(l,p), b=project(r,p);
    float x=.5f*(a.x+b.x), y=.5f*(a.y+b.y);
    float radius=hypotf(x/34.02f,y/68.04f);
    float dist=hypotf(hypotf(.5f*(l.x+r.x)-x,.5f*(l.y+r.y)-y),.5f*(l.z+r.z));
    float cap=fminf(1.15f,fmaxf(.72f,dist/400))*(1.25f-.93f*mn1_smooth((radius-.19f)/.28f));
    float gain=cap/hypotf(cap,hypotf(b.x-a.x,b.y-a.y));
    if (!isfinite(x+y+gain)) return -ERANGE;
    *out=(MN1Eyes){{x+gain*(a.x-x),y+gain*(a.y-y),0},{x+gain*(b.x-x),y+gain*(b.y-y),0}};
    return 0;
}

#define STRINGIFY_IMPL(...) #__VA_ARGS__
#define STRINGIFY(...) STRINGIFY_IMPL(__VA_ARGS__)
const char *mn1_scenekit_modifier(void) {
    return "#pragma arguments\nfloat4 mn1HeadLimit;\n#pragma body\n"
           "if (mn1HeadLimit.w>0.f) {\n"
           "float3 world=(scn_node.modelTransform*_geometry.position).xyz;\n"
           "float3 eye=scn_frame.inverseViewTransform[3].xyz;\n"
           "float3 head=mn1HeadLimit.xyz;\n"
           STRINGIFY(MN1_LIMIT_VERTEX_BODY)
           "\n_geometry.position+=scn_node.inverseModelTransform*float4(shift,0,0);\n}\n";
}
