#include "MN1.h"
#include <errno.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <time.h>

struct MN1Stream {
    pthread_t thread;
    pthread_mutex_t lock;
    atomic_int stopped;
    MN1StreamState state;
    MN1Sample latest;
};

static void publish(MN1Stream *s,MN1StreamState state,MN1Sample sample) {
    pthread_mutex_lock(&s->lock);
    s->state=state;
    s->latest=sample;
    pthread_mutex_unlock(&s->lock);
}

static void *worker(void *arg) {
    MN1Stream *s=arg;
    pthread_setname_np("MN1 sensor");
    while (!atomic_load(&s->stopped)) {
        MN1Tracker *tracker=NULL;
        MN1StreamState state={0};
        MN1EyeFilter filter={0};
        int status=mn1_tracker_open(&tracker);
        double window=mn1_now();
        int frames=0;
        while (!status && !atomic_load(&s->stopped)) {
            MN1Sample sample;
            int n=mn1_tracker_read(tracker,&sample,35);
            if (n<0) { status=n; break; }
            if (!n) continue;
            double now=mn1_now();
            frames+=n;
            if (now-window>=.75) {
                state.rate=frames/(now-window);
                window=now;
                frames=0;
            }
            state.received=now;
            MN1Eyes pair;
            int valid=mn1_sample_eyes(&sample,&pair);
            state.unrecognized=valid<0;
            if (valid==1) mn1_filter_eyes(&filter,pair,now,&state.pose);
            publish(s,state,sample);
        }
        mn1_tracker_close(tracker);
        if (status) {
            publish(s,(MN1StreamState){.error=status},(MN1Sample){0});
            // Back off while another owner holds IF3, but keep stop responsive.
            const struct timespec pause={0,50000000};
            for (int i=0;i<20 && !atomic_load(&s->stopped);i++) nanosleep(&pause,NULL);
        }
    }
    return NULL;
}

int mn1_stream_start(MN1Stream **out) {
    if (!out) return -EINVAL;
    *out=NULL;
    MN1Stream *s=calloc(1,sizeof(*s));
    if (!s) return -ENOMEM;
    atomic_init(&s->stopped,0);
    int status=pthread_mutex_init(&s->lock,NULL);
    if (status) { free(s); return -status; }
    status=pthread_create(&s->thread,NULL,worker,s);
    if (status) { pthread_mutex_destroy(&s->lock); free(s); return -status; }
    *out=s;
    return 0;
}

MN1StreamState mn1_stream_snapshot(MN1Stream *s,MN1Sample *latest) {
    if (!s) {
        if (latest) *latest=(MN1Sample){0};
        return (MN1StreamState){0};
    }
    pthread_mutex_lock(&s->lock);
    MN1StreamState state=s->state;
    if (latest) *latest=s->latest;
    pthread_mutex_unlock(&s->lock);
    if (mn1_now()-state.received>.35) state.rate=0;
    return state;
}

void mn1_stream_stop(MN1Stream *s) {
    if (!s) return;
    atomic_store(&s->stopped,1);
    pthread_join(s->thread,NULL);
    pthread_mutex_destroy(&s->lock);
    free(s);
}
