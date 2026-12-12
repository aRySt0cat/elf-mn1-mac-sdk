#import "probe.h"
#import "MN1.h"
#include <errno.h>
#include <string.h>

NSData *MN1ProbeReply(NSError **error) {
    MN1Port *port = NULL;
    int result = mn1_open(1, &port);
    NSMutableData *reply = [NSMutableData data];
    if (result == 0) result = mn1_probe(port);
    if (result == 0) {
        uint8_t bytes[256];
        /* USB and tty reads need not preserve device message boundaries. */
        while (reply.length < sizeof(bytes)) {
            int count = mn1_read(port, bytes, (int)(sizeof(bytes) - reply.length), reply.length ? 80 : 1800);
            if (count <= 0) {
                result = count < 0 ? count : (reply.length ? 0 : -ETIMEDOUT);
                break;
            }
            [reply appendBytes:bytes length:(NSUInteger)count];
        }
    }
    mn1_close(port);
    if (!result) {
        const uint8_t model[] = {0x59,0x13,1,1,4,'A',13,'E','L','F','-','M','N','1'};
        const uint8_t *p = reply.bytes;
        if (reply.length!=21 || memcmp(p,model,sizeof(model))) result=-EPROTO;
        else {
            uint8_t sum = 0;
            for (int i=1;i<20;++i) sum+=p[i];
            if (sum!=p[20]) result=-EPROTO;
        }
    }
    if (result < 0) {
        if (error) *error = [NSError errorWithDomain:NSPOSIXErrorDomain code:-result userInfo:nil];
        return nil;
    }
    return reply;
}
