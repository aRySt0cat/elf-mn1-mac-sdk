#import "MN1.h"
#import "probe.h"
#include <errno.h>
#include <limits.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

static int sensor(long seconds) {
    MN1Tracker *tracker=NULL;
    int status=mn1_tracker_open(&tracker);
    MN1Sample sample={0};
    uint64_t start=clock_gettime_nsec_np(CLOCK_UPTIME_RAW), last=start;
    int total=0, count=0, changes=0, visible=0, samples=0;
    MN1Position head={0};
    uint8_t previous[24]={0};
    while (!status) {
        int n=mn1_tracker_read(tracker,&sample,40);
        if (n<0) {status=n;break;}
        if (n) {
            count+=n;
            total+=n;
            ++samples;
            if (mn1_sample_position(&sample,&head)==1) ++visible;
            if (memcmp(previous,sample.payload,sizeof(previous))) ++changes;
            memcpy(previous,sample.payload,sizeof(previous));
        }
        uint64_t now=clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
        if (now-last>=NSEC_PER_SEC || now-start>=(uint64_t)seconds*NSEC_PER_SEC) {
            printf("IF3: %.1f Hz, sequence %u, device %u ms, payload changes %d, valid poses %d/%d",
                   count*1e9/(now-last),sample.sequence,sample.time_ms,changes,visible,samples);
            if (head.z>0) printf(", latest centre (%.1f, %.1f, %.1f) mm",head.x,head.y,head.z);
            putchar('\n');
            fflush(stdout);
            last=now;
            count=changes=visible=samples=0;
        }
        if (now-start>=(uint64_t)seconds*NSEC_PER_SEC) break;
    }
    mn1_tracker_close(tracker);
    if (!status && !total) status=-ETIMEDOUT;
    if (status) fprintf(stderr,"IF3: %s\n",strerror(-status));
    return status!=0;
}

static int listen_port(int interface_number, long seconds) {
    MN1Port *port = NULL;
    int status = mn1_open(interface_number, &port);
    uint8_t data[4096];
    uint64_t total = 0;
    uint64_t end = clock_gettime_nsec_np(CLOCK_UPTIME_RAW) + (uint64_t)seconds * NSEC_PER_SEC;
    while (status == 0) {
        uint64_t now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
        if (now >= end) break;
        int wait = (int)MIN((end - now) / NSEC_PER_MSEC + 1, 200);
        int count = mn1_read(port, data, sizeof(data), wait);
        if (count < 0) status = count;
        else if (count > 0) {
            if (fwrite(data, 1, (size_t)count, stdout) != (size_t)count || fflush(stdout)) status = -EIO;
            total += (unsigned)count;
        }
    }
    mn1_close(port);
    fprintf(stderr, "IF%d: %llu bytes\n", interface_number, total);
    if (status) fprintf(stderr, "%s\n", strerror(-status));
    return status != 0;
}

int main(int argc, char **argv) {
    @autoreleasepool {
        if (argc == 2 && strcmp(argv[1], "ports") == 0) {
            int exit_code = 0;
            for (int interface = 1; interface <= 3; interface += 2) {
                char path[PATH_MAX];
                int result = mn1_port_path(interface, path, sizeof(path));
                if (result) exit_code = 1;
                printf("IF%d  %s\n", interface, result ? strerror(-result) : path);
            }
            return exit_code;
        }
        if (argc == 2 && strcmp(argv[1], "descriptor") == 0) {
            uint8_t desc[18];
            int size = mn1_device_descriptor(desc, sizeof(desc));
            if (size < 0) {
                fprintf(stderr, "GET_DESCRIPTOR: %s\n", strerror(-size));
                return 1;
            }
            printf("USB GET_DESCRIPTOR  VID=%02X%02X PID=%02X%02X bcdDevice=%02X%02X\n",
                desc[9],desc[8],desc[11],desc[10],desc[13],desc[12]);
            for (int i = 0; i < size; i++) printf("%s%02X", i ? " " : "", desc[i]);
            puts("");
            return 0;
        }
        if (argc == 2 && strcmp(argv[1], "probe") == 0) {
            NSError *error = nil;
            NSData *data = MN1ProbeReply(&error);
            if (!data) {
                fprintf(stderr, "IF1: %s\n", error.localizedDescription.UTF8String);
                return 1;
            }
            printf("IF1  %lu bytes  ", (unsigned long)data.length);
            const uint8_t *bytes = data.bytes;
            for (NSUInteger i = 0; i < data.length; i++) printf("%s%02X", i ? " " : "", bytes[i]);
            puts("");
            return 0;
        }
        if (argc == 3 && strcmp(argv[1], "sensor") == 0) {
            char *tail;
            long seconds=strtol(argv[2],&tail,10);
            if (*argv[2] && !*tail && seconds>0 && seconds<=86400) return sensor(seconds);
        }
        if (argc == 4 && strcmp(argv[1], "listen") == 0 &&
            (strcmp(argv[2], "1") == 0 || strcmp(argv[2], "3") == 0)) {
            char *tail;
            long seconds = strtol(argv[3], &tail, 10);
            if (*argv[3] && !*tail && seconds > 0 && seconds <= 86400)
                return listen_port(atoi(argv[2]), seconds);
        }
        fprintf(stderr, "mn1 ports | descriptor | probe | sensor <seconds> | listen <1|3> <seconds>  (listen writes raw bytes to stdout)\n");
        return 2;
    }
}
