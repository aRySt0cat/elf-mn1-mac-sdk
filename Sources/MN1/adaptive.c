#include "MN1.h"
#include <errno.h>
#include <time.h>
#include <math.h>

static float clamp(float v,float a,float b) { return fmaxf(a,fminf(b,v)); }
static float length3(MN1Position p) { return sqrtf(p.x*p.x+p.y*p.y+p.z*p.z); }
static MN1Position delta(MN1Position a,MN1Position b) {
    return (MN1Position){a.x-b.x,a.y-b.y,a.z-b.z};
}
static MN1Position scale(MN1Position p,float k) {
    return (MN1Position){p.x*k,p.y*k,p.z*k};
}
static MN1Position mix(MN1Position a,MN1Position b,float k) {
    MN1Position d=delta(b,a);
    return (MN1Position){a.x+k*d.x,a.y+k*d.y,a.z+k*d.z};
}

double mn1_now(void) { return clock_gettime_nsec_np(CLOCK_UPTIME_RAW)*1e-9; }

static int finite3(MN1Position p) {
    return isfinite(p.x) && isfinite(p.y) && isfinite(p.z);
}
static int valid_span(MN1Position p) {
    float span=length3(p);
    return span>=40 && span<=86 && p.x>=32 && fabsf(p.y)<=36 && fabsf(p.z)<=45;
}
int mn1_filter_eyes(MN1EyeFilter *f,MN1Eyes pair,double now,MN1Pose *out) {
    if (!f || !out || !isfinite(now) || now<0 ||
        (f->mid.consecutive && now<=f->mid.seconds)) return -EINVAL;
    MN1Position input=mix(pair.left,pair.right,.5f),centre;
    MN1Position span=delta(pair.right,pair.left);
    if (!valid_span(span) || !finite3(input) || input.z<250 || input.z>800 ||
        fabsf(input.x)>=.65f*input.z || fabsf(input.y)>=.65f*input.z) return -ERANGE;
    if (!mn1_filter_position(&f->mid,input,now,&centre)) {
        if (f->mid.consecutive==1) f->pose=(MN1Pose){0};
        return 0;
    }
    MN1Pose *p=&f->pose;
    double dt=now-p->updated;
    if (p->updated>0 && dt>0 && dt<.06) {
        // Estimate low-frequency motion, suppress jitter, never extrapolate across loss.
        MN1Position speed=scale(delta(centre,p->head),1.f/dt);
        float v=length3(speed);
        if (v>650) speed=scale(speed,650/v);
        p->velocity=mix(p->velocity,speed,1-expf(-dt/.026));
        p->span=mix(p->span,span,1-expf(-dt/.095));
    } else {
        p->velocity=(MN1Position){0};
        p->span=span;
    }
    p->head=centre;
    p->updated=now;
    *out=*p;
    return 1;
}

int mn1_pose_is_current(const MN1Pose *p,double now) {
    return p && p->updated>0 && now>=p->updated && now-p->updated<.085 &&
        finite3(p->head) && p->head.z>=250 && p->head.z<=800 &&
        fabsf(p->head.x)<=p->head.z && fabsf(p->head.y)<=p->head.z &&
        valid_span(p->span) && finite3(p->velocity);
}

static void advance(MN1ViewState *v,MN1Pose pose,double now,int follows,float fixedZ) {
    float dt=v->last ? clamp(now-v->last,0,.08f) : 1.f/60;
    v->last=now;
    MN1Position centre={0,0,fixedZ},normal={63,0,0};
    if (!v->head.z || !follows) {
        v->head=centre;
        v->span=normal;
        if (!follows) { v->visibility=1; return; }
    }
    double age=now-pose.updated;
    if (mn1_pose_is_current(&pose,now)) {
        float speed=length3(pose.velocity);
        // About two refresh periods, tapered for static poses and stale samples.
        float lead=clamp(.033f+age,0,.044f)*clamp((speed-12)/55,0,1)*clamp((.065-age)/.045,0,1);
        lead=fminf(lead,10/fmaxf(speed,1));
        MN1Position aim=delta(pose.head,scale(pose.velocity,-lead));
        aim.z=clamp(aim.z,250,800);
        if (length3(delta(v->head,aim))>40) v->visibility=0;
        v->head=aim;
        v->span=pose.span;
        v->visibility=clamp(v->visibility+dt/.19f,0,1);
    } else {
        // Keep the last viewpoint still while binocular disparity fades away.
        v->visibility=clamp(v->visibility-dt/.15f,0,1);
        if (v->visibility==0) {
            v->head=mix(v->head,centre,1-expf(-dt/.38));
            v->span=normal;
        }
    }
}

// Project a depth interval onto the physical screen. Bound the virtual
// binocular separation; leave the optical targeting and motion parallax intact.
float mn1_depth_factor(MN1Position span,float z,float depth,float extent,float strength) {
    if (strength<=0 || z<250 || z>800 || extent<0 || !finite3(span) || !isfinite(z+depth+extent+strength)) return 0;
    float far=fmaxf(0,extent-depth),near=fmaxf(0,depth+extent);
    if (near>=z-1) return 0;
    float ratio=fmaxf(near/(z-near),far/(z+far));
    float disparity=length3(span)*ratio;
    // Use the tested baseline at normal viewing distance. Reduce the allowed
    // on-screen separation close up or when the model fills more of the view.
    float cap=5.5f*clamp(z/400,.60f,1.15f);
    return clamp(strength,0,1)*fminf(1,cap/fmaxf(disparity,.001f));
}

MN1ViewOptions mn1_view_defaults(void) {
    return (MN1ViewOptions){.fixed_distance_mm=400,.strength=1,.follows=1};
}

static MN1Eyes split(MN1Position head,MN1Position span,float factor) {
    return (MN1Eyes){delta(head,scale(span,.5f*factor)),delta(head,scale(span,-.5f*factor))};
}

int mn1_update_view(MN1ViewState *v,const MN1Pose *pose,double now,MN1ViewOptions o,MN1StereoFrame *out) {
    if (!v || !out || !isfinite(now) || now<0 || now<v->last ||
        !isfinite(o.fixed_distance_mm+o.strength+o.depth_mm+o.half_depth_mm) ||
        o.fixed_distance_mm<250 || o.fixed_distance_mm>800 || o.strength<0 ||
        o.strength>1 || o.half_depth_mm<0 || (o.follows!=0 && o.follows!=1)) return -EINVAL;
    advance(v,pose ? *pose : (MN1Pose){0},now,o.follows,o.fixed_distance_mm);
    float k=v->visibility*mn1_depth_factor(v->span,v->head.z,o.depth_mm,o.half_depth_mm,o.strength);
    *out=(MN1StereoFrame){.head=v->head,.eyes=split(v->head,v->span,1),
        .cameras=split(v->head,v->span,k),.factor=k,
        .tracking=o.follows && mn1_pose_is_current(pose,now)};
    return 0;
}

float mn1_phase_for_row(int row) { return (row>=1 && row<=9) ? (row-5)*.11f : 0; }

// Estimate the optical midpoint on a circle. Rows 1 and 9 are neighbours.
float mn1_paired_phase(int leftRow,int rightRow) {
    if (leftRow<1 || leftRow>9 || rightRow<1 || rightRow>9) return 0;
    float l=mn1_phase_for_row(leftRow),r=mn1_phase_for_row(rightRow);
    return remainderf(l+.5f*remainderf(r-l,1),1);
}
