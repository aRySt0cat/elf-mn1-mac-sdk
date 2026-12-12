#include "MN1.h"
#include <stdio.h>
#include <string.h>

int main(void) {
    MN1Tracker *tracker = NULL;
    int status = mn1_tracker_open(&tracker);
    unsigned valid = 0;
    for (int i = 0; !status && i < 180; ++i) {
        MN1Sample sample;
        int n = mn1_tracker_read(tracker, &sample, 35);
        if (n < 0) { status = n; break; }
        MN1Position centre;
        if (n && mn1_sample_position(&sample, &centre) == 1) {
            MN1Optics optics;
            status = mn1_view_optics(centre, 0, &optics);
            if (!status && valid++ % 30 == 0)
                printf("Eye centre %.1f %.1f %.1f mm\n", centre.x, centre.y, centre.z);
        }
    }
    mn1_tracker_close(tracker);
    if (status) fprintf(stderr, "ELF-MN1: %s\n", strerror(-status));
    else if (!valid) puts("No face detected.");
    return status != 0;
}
