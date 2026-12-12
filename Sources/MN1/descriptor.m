#import "MN1.h"
#import <Foundation/Foundation.h>
#import <IOKit/IOCFPlugIn.h>
#import <IOKit/usb/IOUSBLib.h>
#include <errno.h>

int mn1_device_descriptor(uint8_t *buffer, int capacity) {
    if (!buffer || capacity < 18) return -EINVAL;
    NSMutableDictionary *match = CFBridgingRelease(IOServiceMatching("IOUSBHostDevice"));
    match[@"idVendor"] = @0x054c;
    match[@"idProduct"] = @0x1023;
    io_iterator_t it = IO_OBJECT_NULL;
    if (IOServiceGetMatchingServices(kIOMainPortDefault, CFBridgingRetain(match), &it) != KERN_SUCCESS)
        return -EIO;
    io_service_t device = IOIteratorNext(it);
    io_service_t another = IOIteratorNext(it);
    IOObjectRelease(it);
    if (!device) return -ENODEV;
    if (another) {
        IOObjectRelease(another);
        IOObjectRelease(device);
        return -EBUSY;
    }

    IOCFPlugInInterface **plugin = NULL;
    SInt32 score = 0;
    IOReturn status = IOCreatePlugInInterfaceForService(device, kIOUSBDeviceUserClientTypeID,
        kIOCFPlugInInterfaceID, &plugin, &score);
    IOObjectRelease(device);
    if (status != kIOReturnSuccess || !plugin) return -EACCES;
    IOUSBDeviceInterface182 **usb = NULL;
    HRESULT result = (*plugin)->QueryInterface(plugin, CFUUIDGetUUIDBytes(kIOUSBDeviceInterfaceID182), (LPVOID *)&usb);
    (*plugin)->Release(plugin);
    if (result != S_OK || !usb) return -ENOTSUP;

    /* Standard IN request on endpoint zero. Leave the Apple CDC driver in place. */
    uint8_t desc[18] = {0};
    IOUSBDevRequestTO request = {
        .bmRequestType = 0x80, .bRequest = kUSBRqGetDescriptor,
        .wValue = kUSBDeviceDesc << 8, .wLength = sizeof(desc), .pData = desc,
        .noDataTimeout = 800, .completionTimeout = 1200
    };
    status = (*usb)->DeviceRequestTO(usb, &request);
    (*usb)->Release(usb);
    if (status == kIOReturnNoDevice) return -ENODEV;
    if (status == kIOReturnNotPermitted || status == kIOReturnNotOpen) return -EACCES;
    if (status != kIOReturnSuccess) return -EIO;
    if (request.wLenDone != sizeof(desc) || desc[0] != 18 || desc[1] != kUSBDeviceDesc ||
        desc[8] != 0x4c || desc[9] != 0x05 || desc[10] != 0x23 || desc[11] != 0x10)
        return -EPROTO;
    memcpy(buffer, desc, sizeof(desc));
    return (int)sizeof(desc);
}
