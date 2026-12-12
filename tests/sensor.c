#include "MN1.h"
#include <assert.h>
#include <math.h>
#include <stdio.h>
#include <string.h>

static void finish(uint8_t *bytes) {
    bytes[39]=0;
    for (int i=1; i<39; ++i) bytes[39]+=bytes[i];
}

// Recreate a rightward, then upward movement in the IF3 wire format.
// A swapped axis or an unsigned conversion must fail before rendering.
static void check_gesture(void) {
    MN1Decoder decoder={0};
    MN1Filter filter={0};
    MN1Position centre={0};
    MN1Optics start;
    assert(!mn1_optics(400,0,&start));
    for (int i=0;i<=48;i++) {
        uint8_t frame[40]={0x59,0x26,1,2,0x3a,1,0x20};
        int x=i<24 ? i*2 : 48, y=i<24 ? 0 : (i-24)*2;
        int32_t values[8]={16*y,-16*(x+32),6400,16*y,-16*(x-32),6400,i+1,1000+i*6};
        for (int j=0;j<8;j++) for (int k=0;k<4;k++)
            frame[7+4*j+k]=(uint8_t)((uint32_t)values[j]>>(8*k));
        finish(frame);
        MN1Sample sample;
        assert(mn1_decode(&decoder,frame,19,&sample)==0);
        assert(mn1_decode(&decoder,frame+19,21,&sample)==1);
        MN1Position pose;
        assert(mn1_sample_position(&sample,&pose)==1);
        assert(pose.x==x && pose.y==y && pose.z==400);
        int ready=mn1_filter_position(&filter,pose,sample.time_ms/1000.0,&centre);
        assert(ready==(i>=2));
        if (i==24) assert(centre.x>40 && centre.y==0);
    }
    MN1Optics end;
    assert(centre.x>47 && centre.y>40 && !mn1_view_optics(centre,0,&end));
    float shift=end.green-start.green+539.5f*(end.cycles_x-start.cycles_x)
                                     +1079.5f*(end.cycles_y-start.cycles_y);
    assert(shift<-.38f && shift>-.41f);
    puts("IF3 right/up gesture, signed coordinates and optical steering OK");
}

// Measured RGB phase maxima (cycles) from the 12- and 16-step optical
// calibrations. These guard the fit and the sign of head-dependent steering.
// The two camera poses are independent of the IF3 pose decoder.
static void check_calibration(void) {
    static const struct {
        int x,y;
        float rgb[2][3];
    } samples[]={
        {112,116, {{ .4881f,-.2865f,.0352f},{-.2107f,.0076f,.3191f}}},
        {824,628, {{-.4528f,-.2392f,.0438f},{-.1903f,.0309f,.3178f}}},
        {464,980, {{-.4371f,-.2189f,.0584f},{-.1742f,.0487f,.3350f}}},
        {112,1512,{{-.4360f,-.2222f,.0603f},{-.1824f,.0374f,.3415f}}},
        {464,1872,{{-.4267f,-.2181f,.0520f},{-.1960f,.0198f,.3075f}}},
        {824,2052,{{-.4345f,-.2371f,.0317f},{-.2134f,-.0080f,.2756f}}}
    };
    const MN1Position camera[2]={{22.8f,-73,277},{92.22f,-68.83f,271.22f}};
    const MN1Position middle={57.51f,-70.915f,274.11f};
    MN1Optics mask;
    assert(mn1_view_optics(middle,0,&mask)==0);
    const float zone[3]={mask.red,mask.green,mask.blue};
    for (int eye=0;eye<2;eye++) {
        // Remove the left-eye quarter-cycle bias to predict the camera ray.
        MN1Optics ray;
        assert(mn1_view_optics(camera[eye],-.25f,&ray)==0);
        const float peak[3]={ray.red,ray.green,ray.blue};
        for (size_t i=0;i<sizeof(samples)/sizeof(samples[0]);i++) {
            float x=samples[i].x,y=samples[i].y;
            float base=x*.37670f+y*.07748f;
            for (int c=0;c<3;c++) {
                float observed=base+samples[i].rgb[eye][c];
                float predicted=x*ray.cycles_x+y*ray.cycles_y+peak[c];
                float selected=x*mask.cycles_x+y*mask.cycles_y+zone[c]+.5f*eye;
                assert(fabsf(remainderf(predicted-observed,1))<.065f);
                assert(fabsf(remainderf(selected-observed,1))<.20f);
            }
        }
    }
    puts("camera calibration: 2 positions x 6 panel sites x 3 colours OK");
}

int main(void) {
    check_calibration();
    check_gesture();
    for (int metal=0;metal<=1;metal++) for (int side=-1;side<=1;side+=2) {
        MN1Position eye={20+side*31.5f,42,400};
        MN1Projection p;
        assert(mn1_eye_projection(eye,1,1500,metal,&p)==0);
        // Both cameras project the physical top-right corner to (+1,+1).
        assert(fabsf(((34.02f-eye.x)*p.m[0]-eye.z*p.m[8])/eye.z-1)<1e-5f);
        assert(fabsf(((68.04f-eye.y)*p.m[5]-eye.z*p.m[9])/eye.z-1)<1e-5f);
        assert(fabsf(-p.m[10]+p.m[14]-(metal ? 0 : -1))<1e-5f);
        assert(fabsf(-p.m[10]+p.m[14]/1500-1)<1e-5f);
        assert(mn1_eye_projection(eye,100,1,metal,&p)<0);
    }
    // Unoccupied, valid IF3 frame from the connected panel.
    uint8_t empty[40]={0x59,0x26,1,2,0x3a,1,0x20,[31]=0xf,[35]=0x4f,0x79,0xb6,2,0x13};
    MN1Sample s = {0};
    for (int n=0;n<40;n++) {
        MN1Decoder decoder={0};
        assert(mn1_decode(&decoder,empty,n,&s)==0);
        assert(mn1_decode(&decoder,empty+n,40-n,&s)==1);
        assert(s.sequence==15 && s.time_ms==0x2b6794f && !memcmp(s.payload,empty+7,24));
    }
    MN1Decoder d={0};
    uint8_t data[80];
    memcpy(data,empty,40);
    memcpy(data+40,empty,40);
    data[71]++;
    finish(data+40);
    assert(mn1_decode(&d,data,80,&s)==2 && s.sequence==16);
    data[8]^=1;
    assert(mn1_decode(&d,data,80,&s)==1 && s.sequence==16);
    assert(mn1_decode(&d,data,24,&s)==0);
    assert(mn1_decode(&d,data+40,40,&s)==1 && s.sequence==16);
    memcpy(data,empty,40);
    data[31]=0;
    finish(data);
    assert(mn1_decode(&d,data,40,&s)==0);
    data[31]=12;
    memcpy(data+7,"\x02\x01\x0aHX",5);
    finish(data);
    assert(mn1_decode(&d,data,40,&s)==0);
    assert(mn1_decode(&d,NULL,0,&s)<0);

    MN1Position pose={0};
    assert(mn1_sample_position(&s,&pose)==0);
    // Little-endian, signed, first component vertical. Verify byte order,
    // a negative coordinate, two depths and the binocular midpoint.
    uint8_t wire[24]={0x90,0x01,0,0, 0xd0,0xfd,0xff,0xff, 0x00,0x18,0,0,
                      0x70,0x01,0,0, 0xc0,0x01,0,0,       0x80,0x17,0,0};
    memcpy(s.payload,wire,sizeof(wire));
    MN1Eyes pair;
    assert(mn1_sample_eyes(&s,&pair)==1);
    assert(pair.left.x==-28 && pair.right.x==35 && pair.left.y==23 && pair.right.y==25);
    assert(pair.left.z==376 && pair.right.z==384);
    assert(mn1_sample_position(&s,&pose)==1 && pose.x==3.5f && pose.y==24 && pose.z==380);
    int32_t eyes[]={0,-504,6080,0,504,6080};
    memcpy(s.payload,eyes,sizeof(eyes));
    assert(mn1_sample_position(&s,&pose)==1 && pose.z==380 && pose.x==0);
    eyes[4]=INT32_MAX;
    memcpy(s.payload,eyes,sizeof(eyes));
    assert(mn1_sample_position(&s,&pose)<0 && pose.z==0);
    memset(s.payload,0xff,sizeof(s.payload));
    assert(mn1_sample_position(&s,&pose)<0);
    MN1Filter filter={0};
    assert(!mn1_filter_position(&filter,(MN1Position){0,0,380},1.000,&pose));
    assert(!mn1_filter_position(&filter,(MN1Position){2,0,380},1.006,&pose));
    assert(mn1_filter_position(&filter,(MN1Position){5,0,380},1.012,&pose));
    assert(pose.x>0 && pose.x<5);
    assert(!mn1_filter_position(&filter,(MN1Position){120,0,380},1.018,&pose));
    assert(!mn1_filter_position(&filter,(MN1Position){120,0,380},1.400,&pose));
    assert(!mn1_filter_position(&filter,(MN1Position){120,0,380},1.406,&pose));
    assert(mn1_filter_position(&filter,(MN1Position){120,0,380},1.412,&pose));
    assert(pose.x==120);
    assert(!mn1_filter_position(&filter,(MN1Position){0,0,0},1.45,&pose));

    MN1Optics centre, moved;
    assert(!mn1_optics(380,0,&centre));
    assert(!mn1_view_optics((MN1Position){0,0,380},0,&moved));
    assert(!memcmp(&centre,&moved,sizeof(centre)));
    assert(mn1_view_optics((MN1Position){NAN,0,380},0,&moved)<0);
    assert(mn1_view_optics((MN1Position){0,0,0},0,&moved)<0);
    assert(!mn1_view_optics((MN1Position){31.5f,0,380},0,&moved));
    float delta = moved.red-centre.red+539.5f*(moved.cycles_x-centre.cycles_x)
                 +1079.5f*(moved.cycles_y-centre.cycles_y);
    assert(fabsf(delta+.25f)<.01f);
    puts("IF3 fragmentation, corrupt and status frames, pose gating, optical phase OK");
    return 0;
}
