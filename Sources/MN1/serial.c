#include "MN1.h"
#include <CoreFoundation/CoreFoundation.h>
#include <IOKit/IOKitLib.h>
#include <IOKit/serial/IOSerialKeys.h>
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <poll.h>
#include <stdbool.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <termios.h>
#include <time.h>
#include <unistd.h>

struct MN1Port {
    int fd;
    int interface_number;
    struct termios original;
};

static int number(io_registry_entry_t entry, CFStringRef key) {
    CFTypeRef value = IORegistryEntryCreateCFProperty(entry, key, NULL, 0);
    int result = -1;
    if (value) {
        if (CFGetTypeID(value) == CFNumberGetTypeID())
            CFNumberGetValue(value, kCFNumberIntType, &result);
        CFRelease(value);
    }
    return result;
}

/* Stop at the nearest USB device. Another device on the Sony hub is not
   a serial interface of the display. */
static bool matches(io_registry_entry_t client, int wanted_interface) {
    io_registry_entry_t current = client;
    IOObjectRetain(current);
    int interface_number = -1;
    while (current) {
        if (IOObjectConformsTo(current, "IOUSBHostInterface"))
            interface_number = number(current, CFSTR("bInterfaceNumber"));
        if (IOObjectConformsTo(current, "IOUSBHostDevice")) {
            bool found = interface_number == wanted_interface &&
                number(current, CFSTR("idVendor")) == 0x054c &&
                number(current, CFSTR("idProduct")) == 0x1023;
            IOObjectRelease(current);
            return found;
        }
        io_registry_entry_t parent = IO_OBJECT_NULL;
        IORegistryEntryGetParentEntry(current, kIOServicePlane, &parent);
        IOObjectRelease(current);
        current = parent;
    }
    return false;
}

int mn1_port_path(int interface_number, char *buffer, int capacity) {
    if (!buffer || capacity <= 0 || (interface_number != 1 && interface_number != 3))
        return -EINVAL;
    buffer[0] = '\0';
    io_iterator_t iterator = IO_OBJECT_NULL;
    kern_return_t status = IOServiceGetMatchingServices(kIOMainPortDefault,
        IOServiceMatching(kIOSerialBSDServiceValue), &iterator);
    if (status != KERN_SUCCESS) return -EIO;
    int result = -ENODEV;
    int count = 0;
    io_service_t client;
    while ((client = IOIteratorNext(iterator))) {
        if (matches(client, interface_number)) {
            count++;
            CFTypeRef path = IORegistryEntryCreateCFProperty(client, CFSTR(kIOCalloutDeviceKey), NULL, 0);
            if (path && CFGetTypeID(path) == CFStringGetTypeID()) {
                result = CFStringGetCString(path, buffer, capacity, kCFStringEncodingUTF8) ? 0 : -ENOSPC;
            }
            if (path) CFRelease(path);
        }
        IOObjectRelease(client);
    }
    IOObjectRelease(iterator);
    if (count > 1) result = -EBUSY;
    if (result) buffer[0] = '\0';
    return result;
}

int mn1_open(int interface_number, MN1Port **out) {
    if (!out) return -EINVAL;
    *out = NULL;
    char path[PATH_MAX];
    int status = mn1_port_path(interface_number, path, sizeof(path));
    if (status < 0) return status;
    MN1Port *port = calloc(1, sizeof(*port));
    if (!port) return -ENOMEM;
    port->interface_number = interface_number;
    port->fd = open(path, O_RDWR | O_NOCTTY | O_NONBLOCK | O_CLOEXEC);
    if (port->fd < 0) goto fail;
    if (ioctl(port->fd, TIOCEXCL) < 0 || tcgetattr(port->fd, &port->original) < 0) goto fail;
    struct termios settings = port->original;
    cfmakeraw(&settings);
    settings.c_cflag &= ~(CSIZE | CSTOPB | PARENB | CRTSCTS);
    settings.c_cflag |= CS8 | CLOCAL | CREAD;
    settings.c_cc[VMIN] = 1;
    settings.c_cc[VTIME] = 0;
    if (cfsetspeed(&settings, B115200) < 0 || tcsetattr(port->fd, TCSANOW, &settings) < 0) goto fail;
    *out = port;
    return 0;
fail:
    status = -errno;
    if (port->fd >= 0) close(port->fd);
    free(port);
    return status;
}

static int64_t now_ms(void) {
    return (int64_t)(clock_gettime_nsec_np(CLOCK_UPTIME_RAW) / 1000000);
}

int mn1_read(MN1Port *port, uint8_t *buffer, int capacity, int timeout_ms) {
    if (!port || !buffer || capacity <= 0 || timeout_ms < 0) return -EINVAL;
    int64_t deadline = now_ms() + timeout_ms;
    struct pollfd watch = { .fd = port->fd, .events = POLLIN };
    int remaining = timeout_ms;
    do {
        int ready = poll(&watch, 1, remaining);
        if (ready == 0) return 0;
        if (ready > 0) {
            if (watch.revents & POLLIN) {
                ssize_t n = read(port->fd, buffer, (size_t)capacity);
                if (n > 0) return (int)n;
                if (n == 0) return -ENODEV;
                if (errno != EINTR && errno != EAGAIN) return -errno;
            }
            if (watch.revents & (POLLERR | POLLNVAL | POLLHUP)) return -ENODEV;
        } else if (errno != EINTR) return -errno;
        remaining = (int)(deadline - now_ms());
    } while (remaining > 0);
    return 0;
}

// Restrict commands to observed read requests with zero payload.
static int query(MN1Port *port, uint8_t code) {
    if (!port || port->interface_number != 1) return -EINVAL;
    uint8_t message[] = {0x59, 6, 1, 0, code, 'R', 0, 0};
    for (size_t i=1; i<sizeof(message)-1; ++i) message[7] += message[i];
    size_t offset = 0;
    while (offset < sizeof(message)) {
        ssize_t n = write(port->fd, message + offset, sizeof(message) - offset);
        if (n < 0 && errno == EINTR) continue;
        if (n <= 0) return n == 0 ? -EIO : -errno;
        offset += (size_t)n;
    }
    return 0;
}

int mn1_probe(MN1Port *port) { return query(port, 0x04); }

int mn1_request_sensor(void) {
    MN1Port *port = NULL;
    int r = mn1_open(1, &port);
    if (r) return r;
    r = query(port, 0x20);
    // The actual IF1 acknowledgement is eight bytes, despite its length byte.
    const uint8_t ack[] = {0x59,0x07,0x01,0x01,0x20,0x41,0x01,0x6b};
    uint8_t buffer[sizeof(ack)];
    int offset = 0;
    int64_t end = now_ms()+400;
    while (r==0 && offset < (int)sizeof(buffer)) {
        int64_t remaining = end-now_ms();
        if (remaining<=0) { r=-ETIMEDOUT; break; }
        int n = mn1_read(port,buffer+offset,(int)sizeof(buffer)-offset,(int)remaining);
        if (n<=0) { r=n ? n : -ETIMEDOUT; break; }
        offset += n;
    }
    if (!r && memcmp(ack,buffer,sizeof(ack))) r=-EPROTO;
    mn1_close(port);
    return r;
}

void mn1_close(MN1Port *port) {
    if (!port) return;
    tcsetattr(port->fd, TCSANOW, &port->original);
    close(port->fd);
    free(port);
}

struct MN1Tracker {
    MN1Port *port;
    MN1Decoder decoder;
    int64_t next_request, last_frame;
};

int mn1_tracker_open(MN1Tracker **out) {
    if (!out) return -EINVAL;
    *out = NULL;
    MN1Tracker *tracker = calloc(1,sizeof(*tracker));
    if (!tracker) return -ENOMEM;
    int r = mn1_open(3,&tracker->port);
    if (!r) r = mn1_request_sensor();
    if (r) {
        mn1_tracker_close(tracker);
        return r;
    }
    tracker->last_frame = now_ms();
    tracker->next_request = tracker->last_frame+20000;
    *out = tracker;
    return 0;
}

int mn1_tracker_read(MN1Tracker *tracker, MN1Sample *latest, int timeout_ms) {
    if (!tracker || !latest || timeout_ms<0) return -EINVAL;
    int64_t now = now_ms();
    if (now>=tracker->next_request) {
        int result = mn1_request_sensor();
        if (result && result!=-EBUSY) return result;
        tracker->next_request = now + (result ? 1000 : 20000);
    }
    uint8_t buffer[2048];
    int frames = 0;
    // Drain queued frames after opening, resuming, or waiting for the IF1 reply.
    // Keep the newest sample; never let stale poses queue up in the renderer.
    for (int pass=0;pass<8;pass++) {
        int n = mn1_read(tracker->port,buffer,sizeof(buffer),pass==0 ? timeout_ms : 0);
        if (n<0) return n;
        if (!n) break;
        int decoded=mn1_decode(&tracker->decoder,buffer,n,latest);
        if (decoded<0) return decoded;
        frames+=decoded;
    }
    if (frames) tracker->last_frame=now_ms();
    else if (now_ms()-tracker->last_frame>1800) return -ETIMEDOUT;
    return frames;
}

void mn1_tracker_close(MN1Tracker *tracker) {
    if (!tracker) return;
    mn1_close(tracker->port);
    free(tracker);
}
