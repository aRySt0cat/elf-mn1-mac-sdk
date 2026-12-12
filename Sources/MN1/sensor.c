#include "MN1.h"
#include <errno.h>
#include <string.h>
#include <math.h>

static uint32_t read32(const uint8_t *p) {
    return p[0] | ((uint32_t)p[1]<<8) | ((uint32_t)p[2]<<16) | ((uint32_t)p[3]<<24);
}

int mn1_decode(MN1Decoder *decoder, const uint8_t *data, int count, MN1Sample *latest) {
    static const uint8_t prefix[] = {0x59,0x26,0x01,0x02,0x3a,0x01,0x20};
    if (!decoder || decoder->used>=sizeof(decoder->data) || !data || count<0 || !latest)
        return -EINVAL;
    int frames = 0;
    uint8_t *p = decoder->data;
    for (int i=0; i<count; ++i) {
        if (!decoder->used && data[i]!=prefix[0]) continue;
        p[decoder->used++] = data[i];
        if (decoder->used < sizeof(decoder->data)) continue;
        uint8_t sum = 0;
        for (int j=1;j<39;++j) sum += p[j];
        if (memcmp(p,prefix,sizeof(prefix)) || sum!=p[39]) {
            // Recover even when a valid header begins inside a damaged packet.
            size_t skip = 1;
            while (skip<40 && p[skip]!=prefix[0]) ++skip;
            decoder->used = (unsigned)(40-skip);
            memmove(p,p+skip,decoder->used);
            continue;
        }
        decoder->used = 0;
        uint32_t sequence = read32(p+31);
        static const uint8_t status[] = {0x02,0x01,0x0a,'H','X'};
        if (!sequence || !memcmp(p+7,status,sizeof(status))) continue;
        latest->sequence = sequence;
        latest->time_ms = read32(p+35);
        memcpy(latest->payload,p+7,sizeof(latest->payload));
        ++frames;
    }
    return frames;
}

static int in_view(MN1Position p) {
    return isfinite(p.x) && isfinite(p.y) && isfinite(p.z) && p.z>=250 && p.z<=800 &&
           fabsf(p.x)<0.65f*p.z && fabsf(p.y)<0.65f*p.z;
}

static float coordinate(const uint8_t *p) {
    return (int32_t)read32(p) / 16.0f;
}

static MN1Position eye_position(const uint8_t *p) {
    // Portrait panel. The second component increases to the viewer's left.
    return (MN1Position){-coordinate(p+4),coordinate(p),coordinate(p+8)};
}

static MN1Position midpoint(MN1Eyes pair) {
    return (MN1Position){(pair.left.x+pair.right.x)*0.5f,
        (pair.left.y+pair.right.y)*0.5f,(pair.left.z+pair.right.z)*0.5f};
}

int mn1_sample_eyes(const MN1Sample *sample, MN1Eyes *eyes) {
    if (!sample || !eyes) return -EINVAL;
    *eyes=(MN1Eyes){0};
    static const uint8_t empty[24]={0};
    if (memcmp(sample->payload,empty,sizeof(empty))==0) return 0;
    // IF3, firmware 01.02.00: two signed little-endian triples. In the
    // measured stream the median separation is 1023 units (about 64 mm).
    MN1Position l=eye_position(sample->payload+12), r=eye_position(sample->payload);
    float dx=r.x-l.x, dy=r.y-l.y, dz=r.z-l.z;
    float span=sqrtf(dx*dx+dy*dy+dz*dz);
    if (span<40 || span>86 || dx<32 || fabsf(dy)>36 || fabsf(dz)>45) return -EPROTO;
    MN1Eyes pair={l,r};
    if (!in_view(midpoint(pair))) return -ERANGE;
    *eyes=pair;
    return 1;
}

int mn1_sample_position(const MN1Sample *sample, MN1Position *position) {
    if (!position) return -EINVAL;
    MN1Eyes pair={0};
    int result=mn1_sample_eyes(sample,&pair);
    *position=midpoint(pair);
    return result;
}

int mn1_filter_position(MN1Filter *f, MN1Position in, double now, MN1Position *out) {
    if (!f || !out || !isfinite(now) || !in_view(in)) return 0;
    double dt=now-f->seconds;
    if (f->consecutive && dt<=0) return 0;
    float dx=in.x-f->previous.x, dy=in.y-f->previous.y, dz=in.z-f->previous.z;
    float jump=sqrtf(dx*dx+dy*dy+dz*dz);
    f->previous=in;
    f->seconds=now;
    if (!f->consecutive || dt>0.12 || jump>30+1500*dt) {
        f->smoothed=in;
        f->consecutive=1;
        return 0;
    }
    float alpha=1.0f-expf(-(float)dt/0.014f);
    f->smoothed.x+=alpha*(in.x-f->smoothed.x);
    f->smoothed.y+=alpha*(in.y-f->smoothed.y);
    f->smoothed.z+=alpha*(in.z-f->smoothed.z);
    if (f->consecutive<3) ++f->consecutive;
    if (f->consecutive<3) return 0;
    *out=f->smoothed;
    return 1;
}
