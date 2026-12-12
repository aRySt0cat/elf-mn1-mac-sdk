#import <AppKit/AppKit.h>
#import "MN1.h"
#include <errno.h>
#include <dlfcn.h>

/* PNP SNY / product 0879 from the ELF-MN1 EDID. These are display IDs,
   distinct from the Sony USB vendor and product IDs. */
static bool is_panel(CGDirectDisplayID display) {
    return display != kCGNullDirectDisplay && CGDisplayVendorNumber(display) == 0x4dd9 &&
        CGDisplayModelNumber(display) == 0x0879;
}

/* WindowServer omits independent outputs from CGGetOnlineDisplayList.
   Resolve the saved UUID then check its live CG vendor/model before use. */
static CGDirectDisplayID independent_panel(void) {
    NSString *path = @"/Library/Preferences/com.apple.windowserver.displays.plist";
    NSDictionary *settings = [NSDictionary dictionaryWithContentsOfURL:[NSURL fileURLWithPath:path] error:nil];
    for (NSDictionary *config in settings[@"DisplayAnyUserSets"][@"Configs"]) {
        for (NSDictionary *item in config[@"DisplayConfig"]) {
            NSString *key = item[@"UUID"];
            if (![item[@"IndependentOutput"] boolValue] || ![key isKindOfClass:NSString.class]) continue;
            CFUUIDRef uuid = CFUUIDCreateFromString(NULL, (__bridge CFStringRef)key);
            if (!uuid) continue;
            CGDirectDisplayID id = CGDisplayGetDisplayIDFromUUID(uuid);
            CFRelease(uuid);
            if (is_panel(id) && !CGDisplayIsOnline(id)) return id;
        }
    }
    return 0;
}

int MN1ExtendOutput(uint32_t *display_id) {
    CGDirectDisplayID target = independent_panel();
    if (!target) return -ENXIO;

    /* macOS has no public function to extend an independent output. Only
       this fallback uses SkyLight, with an application-lifetime transaction. */
    void *sky = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY | RTLD_LOCAL);
    if (!sky) return -ENOTSUP;
    typedef CGError (*ConfigureIndependent)(CGDisplayConfigRef, CGDirectDisplayID, bool);
    ConfigureIndependent configure = (ConfigureIndependent)dlsym(sky, "SLSConfigureDisplayIndependentOutput");
    CGDisplayConfigRef config = NULL;
    if (!configure || CGBeginDisplayConfiguration(&config) != kCGErrorSuccess) {
        dlclose(sky);
        return -ENOTSUP;
    }
    CGError err = configure(config, target, false);
    if (!err) {
        CGRect mainBounds = CGDisplayBounds(CGMainDisplayID());
        err = CGConfigureDisplayOrigin(config, target, (int32_t)CGRectGetMaxX(mainBounds), 0);
    }
    if (err) CGCancelDisplayConfiguration(config);
    else err = CGCompleteDisplayConfiguration(config, kCGConfigureForAppOnly);
    dlclose(sky);
    if (err) return -EIO;
    for (int i = 0; i < 80; i++) {
        if (mn1_active_display() == target) {
            *display_id = target;
            return 0;
        }
        [NSThread sleepForTimeInterval:0.025];
    }
    return -ETIMEDOUT;
}
