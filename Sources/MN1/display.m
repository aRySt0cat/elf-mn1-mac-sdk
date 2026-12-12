#import "MN1.h"
#import <AppKit/AppKit.h>
#import <CoreGraphics/CoreGraphics.h>
#include <errno.h>
#include <limits.h>

int mn1_panel_viewport(int32_t raster_width, int32_t raster_height, MN1PixelRect *rect) {
    if (!rect) return -EINVAL;
    *rect = (MN1PixelRect){0};
    if (raster_height < 2 || raster_width < raster_height / 2) return -EINVAL;
    rect->width = raster_height / 2;
    rect->height = raster_height;
    rect->x = (raster_width - rect->width) / 2;
    return 0;
}

/* PNP SNY / product 0879 from the ELF-MN1 EDID. These are display IDs,
   distinct from the Sony USB vendor and product IDs. */
static bool is_panel(CGDirectDisplayID display) {
    return display != kCGNullDirectDisplay && CGDisplayVendorNumber(display) == 0x4dd9 &&
        CGDisplayModelNumber(display) == 0x0879;
}

uint32_t mn1_active_display(void) {
    CGDirectDisplayID displays[32], found = 0;
    uint32_t count = 0;
    if (CGGetOnlineDisplayList(32, displays, &count) != kCGErrorSuccess) return 0;
    for (uint32_t i = 0; i < count; i++) {
        CGDirectDisplayID id = displays[i];
        if (is_panel(id) && CGDisplayIsActive(id) && !CGDisplayIsInMirrorSet(id)) {
            if (found) return 0;
            found = id;
        }
    }
    return found;
}

int mn1_prepare_display(uint32_t *display_id) {
    if (!display_id || !NSThread.isMainThread) return -EINVAL;
    *display_id = 0;
    char path[PATH_MAX];
    int status = mn1_port_path(1, path, sizeof(path));
    if (status < 0) return status;
    [NSApplication sharedApplication];
    *display_id = mn1_active_display();
    if (*display_id) return 0;
    return -ENXIO;
}
