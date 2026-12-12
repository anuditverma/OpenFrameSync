#import <AppKit/AppKit.h>
#import <ImageCaptureCore/ImageCaptureCore.h>
#import <ImageIO/ImageIO.h>
#import <IOKit/IOKitLib.h>
#import <CommonCrypto/CommonDigest.h>
#include <stdlib.h>
#include <string.h>

enum {
    GetStorageIDs = 0x1004, GetStorageInfo = 0x1005, GetObjectHandles = 0x1007,
    GetObjectInfo = 0x1008, GetObject = 0x1009, DeleteObject = 0x100b, SendObjectInfo = 0x100c, SendObject = 0x100d,
    ResponseOK = 0x2001, FolderFormat = 0x3001, JPEGFormat = 0x3801
};

typedef NS_ENUM(NSUInteger, FrameAction) {
    CheckConnection, SendPhoto, BrowseFiles, CopyFile, DeleteFile
};

static const uint32_t MaxCopyBytes = 128 * 1024 * 1024;

static void append16(NSMutableData *data, uint16_t value) {
    uint16_t le = CFSwapInt16HostToLittle(value);
    [data appendBytes:&le length:sizeof(le)];
}

static void append32(NSMutableData *data, uint32_t value) {
    uint32_t le = CFSwapInt32HostToLittle(value);
    [data appendBytes:&le length:sizeof(le)];
}

static uint16_t read16(NSData *data, NSUInteger offset) {
    uint16_t value;
    [data getBytes:&value range:NSMakeRange(offset, sizeof(value))];
    return CFSwapInt16LittleToHost(value);
}

static uint32_t read32(NSData *data, NSUInteger offset) {
    uint32_t value;
    [data getBytes:&value range:NSMakeRange(offset, sizeof(value))];
    return CFSwapInt32LittleToHost(value);
}

static NSArray<NSNumber *> *readIDsWithLimit(NSData *data, uint32_t limit) {
    if (data.length < 4) return nil;
    uint32_t count = read32(data, 0);
    if (count != (data.length - 4) / 4 || data.length % 4 != 0 || count > limit) return nil;
    NSMutableArray *items = [NSMutableArray arrayWithCapacity:count];
    for (NSUInteger i = 0; i < count; i++) [items addObject:@(read32(data, 4 + i * 4))];
    return items;
}

static NSArray<NSNumber *> *readIDs(NSData *data) {
    return readIDsWithLimit(data, 256);
}

static NSString *objectName(NSData *info) {
    if (info.length < 53) return nil;
    const uint8_t *bytes = info.bytes;
    NSUInteger length = 2 * bytes[52];
    if (length < 2 || info.length < 53 + length || read16(info, 53 + length - 2) != 0) return nil;
    return [[NSString alloc] initWithData:[info subdataWithRange:NSMakeRange(53, length - 2)]
                                encoding:NSUTF16LittleEndianStringEncoding];
}

static NSData *objectInfo(uint32_t storage, uint32_t folder, NSString *name, uint32_t size) {
    NSMutableData *data = [NSMutableData data];
    append32(data, storage);
    append16(data, JPEGFormat);
    append16(data, 0); // Protection status
    append32(data, size);
    append16(data, 0); // Thumbnail format
    for (NSUInteger i = 0; i < 6; i++) append32(data, 0); // Thumbnail size and image dimensions
    append32(data, folder);
    append16(data, 0); // Association type
    append32(data, 0); // Association description
    append32(data, 0); // Sequence number
    uint8_t count = (uint8_t)(name.length + 1);
    [data appendBytes:&count length:1];
    [data appendData:[name dataUsingEncoding:NSUTF16LittleEndianStringEncoding]];
    append16(data, 0);
    const uint8_t emptyStrings[] = {0, 0, 0}; // Capture date, modification date, keywords
    [data appendBytes:emptyStrings length:sizeof(emptyStrings)];
    return data;
}

static NSData *testJPEG(NSString *code) {
    NSImage *image = [NSImage imageWithSize:NSMakeSize(900, 600) flipped:NO drawingHandler:^BOOL(NSRect rect) {
        [[NSColor colorWithSRGBRed:0.12 green:0.27 blue:0.58 alpha:1] setFill];
        NSRectFill(rect);
        [@"OpenFrameSync" drawAtPoint:NSMakePoint(60, 295) withAttributes:@{
            NSFontAttributeName: [NSFont boldSystemFontOfSize:76], NSForegroundColorAttributeName: NSColor.whiteColor
        }];
        [[@"Native USB test " stringByAppendingString:code] drawAtPoint:NSMakePoint(65, 217) withAttributes:@{
            NSFontAttributeName: [NSFont systemFontOfSize:37], NSForegroundColorAttributeName: NSColor.whiteColor
        }];
        return YES;
    }];
    NSBitmapImageRep *bitmap = [NSBitmapImageRep imageRepWithData:image.TIFFRepresentation];
    return [bitmap representationUsingType:NSBitmapImageFileTypeJPEG properties:@{NSImageCompressionFactor: @0.85}];
}

static BOOL isJPEG(NSData *data) {
    if (data.length == 0) return NO;
    CGImageSourceRef source = CGImageSourceCreateWithData((__bridge CFDataRef)data, NULL);
    if (!source) return NO;
    CFStringRef type = CGImageSourceGetType(source);
    BOOL valid = type && CFEqual(type, CFSTR("public.jpeg")) &&
        CGImageSourceGetStatusAtIndex(source, 0) == kCGImageStatusComplete;
    CFRelease(source);
    return valid;
}

static NSData *readJPEG(NSString *path) {
    const NSUInteger limit = 32 * 1024 * 1024;
    NSURL *url = [NSURL fileURLWithPath:path isDirectory:NO];
    NSNumber *isRegular = nil;
    NSNumber *size = nil;
    if (![url getResourceValue:&isRegular forKey:NSURLIsRegularFileKey error:NULL] ||
        !isRegular.boolValue ||
        ![url getResourceValue:&size forKey:NSURLFileSizeKey error:NULL] ||
        size.unsignedLongLongValue > limit) return nil;
    NSFileHandle *file = [NSFileHandle fileHandleForReadingFromURL:url error:NULL];
    if (!file) return nil;
    NSData *data = [file readDataUpToLength:limit + 1 error:NULL];
    [file closeFile];
    return data.length <= limit && isJPEG(data) ? data : nil;
}

static BOOL waitFor(BOOL (^condition)(void), NSTimeInterval seconds) {
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:seconds];
    while (!condition() && deadline.timeIntervalSinceNow > 0)
        [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.025]];
    return condition();
}

@interface Probe : NSObject <ICDeviceBrowserDelegate, ICDeviceDelegate>
@property(strong) NSDate *lastDeviceEvent;
@property(strong) NSMutableArray<ICCameraDevice *> *matchingFrames;
@property(strong) ICCameraDevice *frame;
@end

@implementation Probe
- (void)deviceBrowser:(ICDeviceBrowser *)browser didAddDevice:(ICDevice *)device moreComing:(BOOL)moreComing {
    if (![device isKindOfClass:ICCameraDevice.class] || device.usbVendorID != 0x0e8d ||
        device.usbProductID != 0x200b) return;
    ICCameraDevice *frame = (ICCameraDevice *)device;
    if (![self.matchingFrames containsObject:frame]) [self.matchingFrames addObject:frame];
    self.lastDeviceEvent = [NSDate date];
}
- (void)deviceBrowser:(ICDeviceBrowser *)browser didRemoveDevice:(ICDevice *)device moreGoing:(BOOL)moreGoing {
    if (![device isKindOfClass:ICCameraDevice.class]) return;
    [self.matchingFrames removeObject:(ICCameraDevice *)device];
    self.lastDeviceEvent = [NSDate date];
}
- (void)didRemoveDevice:(ICDevice *)device {}
- (void)device:(ICDevice *)device didOpenSessionWithError:(NSError *)error {}
- (void)device:(ICDevice *)device didCloseSessionWithError:(NSError *)error {}
@end

static NSData *request(ICCameraDevice *frame, uint16_t operation, NSArray<NSNumber *> *params,
                       NSData *outData, NSData **responseOut) {
    NSMutableData *command = [NSMutableData data];
    append32(command, (uint32_t)(12 + params.count * 4));
    append16(command, 1);
    append16(command, operation);
    append32(command, 0); // ImageCaptureCore owns the USB session.
    for (NSNumber *param in params) append32(command, param.unsignedIntValue);
    __block BOOL finished = NO;
    __block NSData *result = nil;
    __block NSData *reply = nil;
    __block NSError *failure = nil;
    [frame requestSendPTPCommand:command outData:outData completion:^(NSData *data, NSData *response, NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            result = data;
            reply = response;
            failure = error;
            finished = YES;
        });
    }];
    if (!waitFor(^BOOL { return finished; }, (operation == SendObject || operation == GetObject) ? 45 : 8)) {
        printf("PTP 0x%04x timed out.\n", operation);
        return nil;
    }
    if (failure) {
        printf("PTP 0x%04x failed (%s %ld).\n", operation, failure.domain.UTF8String, (long)failure.code);
        return nil;
    }
    unsigned code = reply.length >= 12 && read16(reply, 4) == 3 && read32(reply, 0) == reply.length
        ? read16(reply, 6) : 0;
    printf("PTP 0x%04x → 0x%04x\n", operation, code);
    if (code != ResponseOK) return nil;
    if (responseOut) *responseOut = reply;
    return result ?: [NSData data];
}

static NSString *connectionID(uint32_t location) {
    io_iterator_t iterator = IO_OBJECT_NULL;
    if (IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOUSBHostDevice"), &iterator)
        != KERN_SUCCESS) return nil;
    uint64_t identifier = 0;
    io_service_t device;
    while ((device = IOIteratorNext(iterator))) {
        NSNumber *deviceLocation = CFBridgingRelease(IORegistryEntryCreateCFProperty(
            device, CFSTR("locationID"), kCFAllocatorDefault, 0
        ));
        if (deviceLocation.unsignedIntValue == location) IORegistryEntryGetRegistryEntryID(device, &identifier);
        IOObjectRelease(device);
        if (identifier != 0) break;
    }
    IOObjectRelease(iterator);
    return identifier == 0 ? nil : [NSString stringWithFormat:@"%016llX", (unsigned long long)identifier];
}

static NSString *fingerprint(NSData *info) {
    if (info.length < 53 || info.length > 65536) return nil;
    unsigned char hash[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(info.bytes, (CC_LONG)info.length, hash);
    return [[NSData dataWithBytes:hash length:sizeof(hash)] base64EncodedStringWithOptions:0];
}

static BOOL canDelete(ICCameraDevice *frame, NSData *storageInfo) {
    uint16_t access = read16(storageInfo, 4);
    return (access == 0 || access == 2) &&
        [frame.capabilities containsObject:ICCameraDeviceCanDeleteOneFile];
}

static NSArray<NSNumber *> *contents(ICCameraDevice *frame, NSNumber *storage, NSNumber *folder) {
    return readIDsWithLimit(
        request(frame, GetObjectHandles, @[storage, @0, folder], nil, NULL), 100000
    );
}

static NSDictionary *fileEntry(NSNumber *handle, NSData *info, NSNumber *storage) {
    NSString *name = objectName(info);
    NSString *identity = fingerprint(info);
    if (name.length == 0 || !identity || read32(info, 0) != storage.unsignedIntValue) return nil;
    BOOL isFolder = read16(info, 4) == FolderFormat;
    uint32_t size = read32(info, 8);
    return @{
        @"id": handle, @"name": name, @"isFolder": isFolder ? @YES : @NO,
        @"bytes": !isFolder && size != UINT32_MAX ? @(size) : NSNull.null,
        @"fingerprint": identity, @"isProtected": read16(info, 6) != 0 ? @YES : @NO
    };
}

static int listDCIM(ICCameraDevice *frame, NSNumber *storage, NSNumber *folder, NSData *storageInfo) {
    NSArray<NSNumber *> *objects = contents(frame, storage, folder);
    if (!objects) return 10;

    NSMutableArray *entries = [NSMutableArray array];
    const NSUInteger limit = 100;
    NSMutableSet<NSNumber *> *seen = [NSMutableSet set];
    for (NSNumber *handle in objects) {
        if (entries.count >= limit) break;
        if (handle.unsignedIntValue == 0 || [seen containsObject:handle]) return 10;
        [seen addObject:handle];
        NSData *info = request(frame, GetObjectInfo, @[handle], nil, NULL);
        NSDictionary *entry = fileEntry(handle, info, storage);
        if (!entry) return 10;
        [entries addObject:entry];
    }
    NSData *json = [NSJSONSerialization dataWithJSONObject:@{
        @"entries": entries, @"totalCount": @(objects.count),
        @"connectionID": connectionID((uint32_t)frame.usbLocationID) ?: (id)NSNull.null,
        @"canDelete": canDelete(frame, storageInfo) ? @YES : @NO
    } options:0 error:NULL];
    if (!json) return 10;
    fputs("FILES ", stdout);
    fwrite(json.bytes, 1, json.length, stdout);
    fputc('\n', stdout);
    return 0;
}

static int actOnFile(ICCameraDevice *frame, NSNumber *storage, NSNumber *folder, NSData *storageInfo,
                     FrameAction action, NSString *expectedConnection, NSNumber *handle,
                     NSString *expectedFingerprint, NSString *copyPath) {
    NSString *connection = connectionID((uint32_t)frame.usbLocationID);
    if (![connection isEqualToString:expectedConnection] || handle.unsignedIntValue == UINT32_MAX) return 11;
    NSArray<NSNumber *> *objects = contents(frame, storage, folder);
    if (![objects containsObject:handle]) return 11;
    NSData *info = request(frame, GetObjectInfo, @[handle], nil, NULL);
    if (![fingerprint(info) isEqualToString:expectedFingerprint] || read16(info, 4) == FolderFormat ||
        read32(info, 0) != storage.unsignedIntValue) return 11;

    if (action == CopyFile) {
        uint32_t size = read32(info, 8);
        if (size > MaxCopyBytes) return 14;
        NSData *data = request(frame, GetObject, @[handle], nil, NULL);
        if (!data || data.length != size ||
            ![data writeToURL:[NSURL fileURLWithPath:copyPath] options:NSDataWritingWithoutOverwriting error:NULL])
            return 12;
        puts("COPIED");
        return 0;
    }

    if (!canDelete(frame, storageInfo) || read16(info, 6) != 0) return 15;
    if (!request(frame, DeleteObject, @[handle, @0], nil, NULL)) return 13;
    NSArray<NSNumber *> *remaining = contents(frame, storage, folder);
    if (!remaining || [remaining containsObject:handle]) return 13;
    puts("DELETED");
    return 0;
}

static int transfer(ICCameraDevice *frame, FrameAction action, uint32_t expectedLocation, NSData *selectedJPEG,
                    NSString *expectedConnection, NSNumber *handle, NSString *expectedFingerprint, NSString *copyPath) {
    if (![frame.capabilities containsObject:ICCameraDeviceCanAcceptPTPCommands]) {
        puts("The Pexar did not advertise PTP command support.");
        return 2;
    }

    NSArray<NSNumber *> *stores = readIDs(request(frame, GetStorageIDs, @[], nil, NULL));
    if (stores.count != 1 || stores.firstObject.unsignedIntValue == 0) {
        puts("Expected exactly one storage device. No photo sent.");
        return 3;
    }
    NSNumber *storage = stores.firstObject;
    NSData *storageInfo = request(frame, GetStorageInfo, @[storage], nil, NULL);
    if (storageInfo.length < 6 || ((action == CheckConnection || action == SendPhoto) && read16(storageInfo, 4) != 0)) {
        puts("Could not confirm writable storage. No photo sent.");
        return 3;
    }

    NSArray<NSNumber *> *roots = readIDs(request(frame, GetObjectHandles, @[storage, @0, @(UINT32_MAX)], nil, NULL));
    NSNumber *destination = nil;
    for (NSNumber *handle in roots) {
        NSData *info = request(frame, GetObjectInfo, @[handle], nil, NULL);
        if (info.length < 53) return 3;
        if (read32(info, 0) != storage.unsignedIntValue || read16(info, 4) != FolderFormat) continue;
        if (![objectName(info) isEqualToString:@"DCIM"]) continue;
        if (destination) {
            puts("More than one DCIM folder matched. No photo sent.");
            return 3;
        }
        destination = handle;
    }
    if (!destination || destination.unsignedIntValue == 0 || destination.unsignedIntValue == UINT32_MAX) {
        puts("Could not find the frame’s DCIM folder. No photo sent.");
        return 3;
    }

    uint32_t location = (uint32_t)frame.usbLocationID;
    if (location == 0 || (action != CheckConnection && expectedLocation != location)) {
        puts("The frame connection changed. No photo sent.");
        return 6;
    }
    if (action == BrowseFiles) return listDCIM(frame, storage, destination, storageInfo);
    if (action == CopyFile || action == DeleteFile) {
        return actOnFile(frame, storage, destination, storageInfo, action, expectedConnection, handle,
                         expectedFingerprint, copyPath);
    }
    if (action == CheckConnection) {
        printf("READY %08X\n", location);
        return 0;
    }

    NSString *code = [NSUUID.UUID.UUIDString substringToIndex:8];
    NSString *filename = [NSString stringWithFormat:@"OpenFrameSync-PTP-%@.jpg", code];
    NSData *jpeg = selectedJPEG ?: testJPEG(code);
    if (jpeg.length == 0 || jpeg.length > UINT32_MAX) return 4;

    printf("SENDING %s\n", code.UTF8String);
    NSData *reply = nil;
    NSData *metadata = objectInfo(storage.unsignedIntValue, destination.unsignedIntValue, filename, (uint32_t)jpeg.length);
    if (!request(frame, SendObjectInfo, @[storage, destination], metadata, &reply) ||
        reply.length < 24 || read32(reply, 12) != storage.unsignedIntValue ||
        read32(reply, 16) != destination.unsignedIntValue || read32(reply, 20) == 0) {
        puts("The frame did not confirm the requested destination. JPEG data was not sent.");
        return 4;
    }
    if (!request(frame, SendObject, @[], jpeg, NULL)) {
        printf("Upload outcome unknown. Check the frame for %s before retrying.\n", code.UTF8String);
        return 5;
    }
    printf("SENT %s\n", code.UTF8String);
    return 0;
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        setvbuf(stdout, NULL, _IOLBF, 0);
        if (argc == 2 && !strcmp(argv[1], "--self-test")) {
            NSData *jpeg = testJPEG(@"TEST");
            NSData *info = objectInfo(0x10001, 0x55, @"test.jpg", (uint32_t)jpeg.length);
            if (jpeg.length < 100 || !isJPEG(jpeg) || fingerprint(info).length != 44 || isJPEG([@"not an image" dataUsingEncoding:NSUTF8StringEncoding]) ||
                read16(info, 4) != JPEGFormat || ![objectName(info) isEqualToString:@"test.jpg"] ||
                read32(info, 8) != jpeg.length || read32(info, 38) != 0x55 ||
                ((const uint8_t *)info.bytes)[52] != 9) return 1;
            NSMutableData *protectedInfo = [info mutableCopy];
            uint8_t protection = 1;
            [protectedInfo replaceBytesInRange:NSMakeRange(6, 1) withBytes:&protection];
            NSDictionary *unprotectedEntry = fileEntry(@1, info, @0x10001);
            NSDictionary *protectedEntry = fileEntry(@2, protectedInfo, @0x10001);
            if (!unprotectedEntry || !protectedEntry) return 1;
            NSData *json = [NSJSONSerialization dataWithJSONObject:@[unprotectedEntry, protectedEntry]
                                                          options:0 error:NULL];
            if (!json) return 1;
            NSArray *decoded = [NSJSONSerialization JSONObjectWithData:json options:0 error:NULL];
            if (decoded.count != 2 || (__bridge CFTypeRef)decoded[0][@"isProtected"] != kCFBooleanFalse ||
                (__bridge CFTypeRef)decoded[1][@"isProtected"] != kCFBooleanTrue ||
                (__bridge CFTypeRef)decoded[0][@"isFolder"] != kCFBooleanFalse) return 1;
            puts("JPEG, PTP metadata, and browser JSON checks passed.");
            return 0;
        }
        BOOL check = argc == 2 && strcmp(argv[1], "--check-connection") == 0;
        BOOL browse = argc == 3 && strcmp(argv[1], "--list-files") == 0;
        BOOL sendSample = argc == 3 && strcmp(argv[1], "--send-test-photo") == 0;
        BOOL sendSelected = argc == 4 && strcmp(argv[1], "--send-photo") == 0;
        BOOL send = sendSample || sendSelected;
        BOOL copy = argc == 7 && strcmp(argv[1], "--copy-file") == 0;
        BOOL remove = argc == 6 && strcmp(argv[1], "--delete-file") == 0;
        if (!check && !send && !browse && !copy && !remove) return 1;
        FrameAction action = send ? SendPhoto : browse ? BrowseFiles :
            copy ? CopyFile : remove ? DeleteFile : CheckConnection;
        uint32_t expectedLocation = 0;
        if (action != CheckConnection) {
            char *end = NULL;
            unsigned long location = strtoul(argv[2], &end, 16);
            if (strlen(argv[2]) != 8 || *end != '\0' || location == 0 || location > UINT32_MAX) return 1;
            expectedLocation = (uint32_t)location;
        }
        NSString *expectedConnection = nil;
        NSNumber *handle = nil;
        NSString *expectedFingerprint = nil;
        NSString *copyPath = nil;
        if (copy || remove) {
            expectedConnection = [NSString stringWithUTF8String:argv[3]];
            char *end = NULL;
            unsigned long selectedHandle = strtoul(argv[4], &end, 10);
            expectedFingerprint = [NSString stringWithUTF8String:argv[5]];
            if (expectedConnection.length != 16 || *end != '\0' || selectedHandle == 0 ||
                selectedHandle >= UINT32_MAX || expectedFingerprint.length != 44) return 1;
            handle = @(selectedHandle);
            if (copy) {
                copyPath = [NSFileManager.defaultManager stringWithFileSystemRepresentation:argv[6]
                                                                                   length:strlen(argv[6])];
                if (!copyPath.isAbsolutePath) return 1;
            }
        }
        NSData *selectedJPEG = nil;
        if (sendSelected) {
            NSString *path = [NSFileManager.defaultManager stringWithFileSystemRepresentation:argv[3]
                                                                                     length:strlen(argv[3])];
            selectedJPEG = readJPEG(path);
            if (!selectedJPEG) {
                puts("The selected file couldn’t be read as a JPEG up to 32 MiB. No photo sent.");
                return 9;
            }
        }

        Probe *probe = [Probe new];
        ICDeviceBrowser *browser = [ICDeviceBrowser new];
        browser.browsedDeviceTypeMask = ICDeviceTypeMaskCamera | ICDeviceLocationTypeMaskLocal;
        browser.delegate = probe;
        probe.matchingFrames = [NSMutableArray array];
        [browser start];
        // A frame can reappear after the previous transfer's session closes.
        waitFor(^BOOL {
            return probe.matchingFrames.count > 0 && probe.lastDeviceEvent.timeIntervalSinceNow <= -0.6;
        }, send ? 16 : 8);
        NSUInteger frameCount = probe.matchingFrames.count;
        printf("Apple Image Capture found %lu Pexar frame(s) in transfer mode.\n", (unsigned long)frameCount);
        if (frameCount != 1) {
            puts("Exactly one matching Pexar is required. No photo sent.");
            [browser stop];
            return frameCount == 0 ? 7 : 8;
        }

        probe.frame = probe.matchingFrames.firstObject;
        probe.frame.delegate = probe;
        __block BOOL opened = NO;
        __block NSError *openError = nil;
        [probe.frame requestOpenSessionWithOptions:nil completion:^(NSError *error) {
            dispatch_async(dispatch_get_main_queue(), ^{
                openError = error;
                opened = YES;
            });
        }];
        int result = 2;
        if (waitFor(^BOOL { return opened; }, 8) && !openError) {
            puts("Apple Image Capture opened the Pexar session.");
            result = transfer(probe.frame, action, expectedLocation, selectedJPEG, expectedConnection, handle,
                              expectedFingerprint, copyPath);
            __block BOOL closed = NO;
            [probe.frame requestCloseSessionWithOptions:nil completion:^(NSError *error) {
                dispatch_async(dispatch_get_main_queue(), ^{ closed = YES; });
            }];
            waitFor(^BOOL { return closed; }, 2);
        } else {
            printf("Could not open the Pexar session (%s %ld). No photo sent.\n",
                   openError ? openError.domain.UTF8String : "timeout", (long)openError.code);
        }
        [browser stop];
        return result;
    }
}
