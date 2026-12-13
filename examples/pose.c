#include "MN1.h"
#include <stdio.h>
#include <string.h>
#include <unistd.h>

int main(void) {
    MN1Stream *stream = NULL;
    int status = mn1_stream_start(&stream);
    MN1ViewState state = {0};
    MN1ViewOptions options = mn1_view_defaults();
    options.half_depth_mm = 30; // World Z ranges from -30 to +30 mm.
    unsigned ticks = 0, tracked = 0;
    double start = mn1_now();
    while (!status && mn1_now() - start < 5) {
        MN1StreamState sample = mn1_stream_snapshot(stream, NULL);
        MN1StereoFrame frame;
        MN1AdaptiveMask mask;
        MN1Projection left, right;
        status = mn1_update_view(&state, &sample.pose, mn1_now(), options, &frame);
        if (!status) status = mn1_adaptive_mask(frame.eyes, 0, &mask);
        if (!status) status = mn1_eye_projection(frame.cameras.left, 1, 2000, 1, &left);
        if (!status) status = mn1_eye_projection(frame.cameras.right, 1, 2000, 1, &right);
        if (status) break;
        // Render both eyes at one time, then interleave using mask.
        tracked += frame.tracking;
        if (ticks++ % 15 == 0) {
            if (sample.error) fprintf(stderr, "Retrying USB (%s)\n", strerror(-sample.error));
            else printf("%.0f Hz, tracking %d, stereo %.2f, RGB bits %d\n",
                sample.rate, frame.tracking, frame.factor, mn1_adaptive_channels(&mask, 540, 1080));
        }
        usleep(16667);
    }
    mn1_stream_stop(stream);
    if (status) fprintf(stderr, "ELF-MN1: %s\n", strerror(-status));
    else printf("Tracked %u of %u render frames.\n", tracked, ticks);
    return status != 0;
}
