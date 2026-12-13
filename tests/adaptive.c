#include "MN1.h"
#include <assert.h>
#include <math.h>
#include <stdio.h>
#include <string.h>

static void trajectory(void) {
    MN1EyeFilter filter={0};
    MN1Pose pose={0};
    MN1ViewState view={0};
    MN1StereoFrame frame;
    MN1ViewOptions opts=mn1_view_defaults();
    double t=1;
    for (int i=0;i<=90;i++) {
        t=1+i/180.;
        float centre=(i-45)*1.1f;
        MN1Eyes pair={{centre-32,5,398},{centre+32,7,402}};
        assert(mn1_filter_eyes(&filter,pair,t,&pose)==(i>=2));
        if (i%3==0) assert(!mn1_update_view(&view,&pose,t,opts,&frame));
    }
    assert(frame.tracking && frame.factor==1 && view.span.x==64 && view.span.y==2 && view.span.z==4);
    assert(frame.head.x>49.5 && frame.head.x<59.5 && frame.head.z==400);
    assert(mn1_filter_eyes(&filter,(MN1Eyes){0},t+.01,&pose)<0);
    assert(!mn1_update_view(&view,&pose,t+.1,opts,&frame));
    assert(!frame.tracking && frame.factor<1 && frame.factor>0);
    for (int i=7;i<=65;i++) assert(!mn1_update_view(&view,NULL,t+i/60.,opts,&frame));
    assert(frame.factor==0 && fabsf(frame.head.x)<6 && frame.cameras.left.x==frame.cameras.right.x);
    for (int i=0;i<60;i++) {
        double now=3+i/180.;
        int ready=mn1_filter_eyes(&filter,(MN1Eyes){{-30,0,420},{30,0,420}},now,&pose);
        assert(ready==(i>=2));
        assert(!mn1_update_view(&view,&pose,now,opts,&frame));
    }
    assert(frame.factor==1 && frame.head.z==420 && fabsf(frame.head.x)<.001);
    opts.follows=0;
    assert(!mn1_update_view(&view,NULL,3.5,opts,&frame));
    assert(!frame.tracking && frame.factor==1 && frame.head.z==400 && view.span.x==63);
    opts.strength=NAN;
    assert(mn1_update_view(&view,NULL,3.6,opts,&frame)<0);
}

static void disparity(void) {
    MN1Position span={64,0,0};
    for (int z=250;z<=800;z+=10) {
        for (int r=1;r<=150;r+=5) for (int d=-40;d<=30;d+=5) {
            float s=mn1_depth_factor(span,z,d,r,1);
            assert(isfinite(s) && s>=0 && s<=1);
            assert(mn1_depth_factor(span,z,d,r,0)==0);
            assert(fabsf(mn1_depth_factor(span,z,d,r,.6f)-s*.6f)<1e-5);
            for (int j=-r;j<=r;j+=2*r) {
                float disp=64*s*fabsf((float)(j+d))/(z-j-d);
                assert(disp<=5.5f*fminf(z/400.f,1.15f)+.0001f);
            }
        }
    }
    assert(mn1_depth_factor(span,300,0,36,1)<mn1_depth_factor(span,400,0,36,1));
    assert(mn1_depth_factor(span,400,0,240,1)<mn1_depth_factor(span,400,0,36,1));
    assert(mn1_depth_factor(span,400,0,410,1)==0);
    assert(mn1_depth_factor(span,400,0,NAN,1)==0);
}
int main(void) {
    trajectory();
    disparity();
    MN1Eyes eyes={{-32,0,400},{32,0,400}},p,q;
    assert(!mn1_limit_disparity(eyes,(MN1Position){0,0,32},&p));
    assert(!mn1_limit_disparity(eyes,(MN1Position){0,50,32},&q));
    float cap=.32f*hypotf(400,50.f*400/(400-32))/400;
    float raw=64.f*32/(400-32);
    assert(p.left.x>q.left.x && q.left.x>0);
    assert(fabsf((q.left.x-q.right.x)-raw*cap/hypotf(cap,raw))<1e-5);
    assert(fabsf(q.left.x+q.right.x)<1e-6 && q.left.y==q.right.y);
    assert(mn1_limit_disparity(eyes,(MN1Position){0,0,400},&p)<0);
    assert(strstr(mn1_scenekit_modifier(),"mn1HeadLimit"));
    MN1AdaptiveMask a,b;
    assert(!mn1_adaptive_mask(eyes,0,&a) && !mn1_adaptive_mask(eyes,.5f,&b));
    assert(sizeof(a)==56);
    for (int y=0;y<2160;y+=103) for (int x=0;x<1080;x+=59)
        assert((mn1_adaptive_channels(&a,x,y)^mn1_adaptive_channels(&b,x,y))==7);
    assert(mn1_adaptive_channels(&a,-1,0)<0 && mn1_adaptive_channels(&a,0,2160)<0);
    assert(mn1_adaptive_mask((MN1Eyes){0},0,&a)<0);
    assert(mn1_weave_adaptive_rgba(NULL,NULL,NULL,0,NULL,0)<0);
    assert(mn1_phase_for_row(5)==0 && mn1_phase_for_row(1)==-mn1_phase_for_row(9));
    assert(fabsf(mn1_paired_phase(4,6))<1e-6);
    assert(fabsf(mn1_paired_phase(6,7)-.165f)<1e-6);
    assert(fabsf(fabsf(mn1_paired_phase(9,1))-.5f)<1e-6);
    assert(mn1_paired_phase(0,4)==0);
    puts("Prediction, loss, recovery, disparity limits and adaptive masks OK");
}
