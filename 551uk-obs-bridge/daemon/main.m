#import <Foundation/Foundation.h>
#import <Security/Security.h>

#include <arpa/inet.h>
#include <errno.h>
#include <fcntl.h>
#include <netinet/in.h>
#include <signal.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/time.h>
#include <string.h>
#include <stdlib.h>
#include <unistd.h>

static const uint16_t PCListenPort = 5600;
static const NSUInteger PCMaximumJPEGSize = 8 * 1024 * 1024;
static NSString * const PCBridgeDirectory = @"/var/mobile/Media/DCIM/551UK-OBS-Bridge";
static NSString * const PCTokenPath = @"/var/mobile/Media/DCIM/551UK-OBS-Bridge/token.txt";
static NSString * const PCFramePath = @"/var/mobile/Media/DCIM/551UK-OBS-Bridge/latest.jpg";
static NSString * const PCStatusPath = @"/var/mobile/Media/DCIM/551UK-OBS-Bridge/daemon-status.plist";

static CFTimeInterval PCLastStatusWrite = 0;

static void PCWriteStatus(NSString *message, NSDictionary *extra) {
    CFTimeInterval now = CFAbsoluteTimeGetCurrent();
    if (now - PCLastStatusWrite < 0.5) return;
    PCLastStatusWrite = now;

    NSMutableDictionary *status = [@{
        @"message": message ?: @"551UK OBS Bridge",
        @"updatedAt": @(NSDate.date.timeIntervalSince1970),
        @"port": @(PCListenPort)
    } mutableCopy];
    if (extra) [status addEntriesFromDictionary:extra];
    [status writeToFile:PCStatusPath atomically:YES];
}

static BOOL PCEnsureDirectory(void) {
    NSError *error = nil;
    BOOL ok = [[NSFileManager defaultManager] createDirectoryAtPath:PCBridgeDirectory
                                       withIntermediateDirectories:YES
                                                        attributes:@{NSFilePosixPermissions: @0700}
                                                             error:&error];
    if (!ok && error) NSLog(@"[551UKOBSBridge] directory error: %@", error);
    return ok;
}

static NSString *PCCreateOrLoadToken(void) {
    NSString *existing = [NSString stringWithContentsOfFile:PCTokenPath
                                                   encoding:NSUTF8StringEncoding
                                                      error:nil];
    existing = [existing stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (existing.length >= 32) return existing;

    uint8_t randomBytes[24] = {0};
    if (SecRandomCopyBytes(kSecRandomDefault, sizeof(randomBytes), randomBytes) != errSecSuccess) {
        arc4random_buf(randomBytes, sizeof(randomBytes));
    }

    NSMutableString *token = [NSMutableString stringWithCapacity:sizeof(randomBytes) * 2];
    for (NSUInteger i = 0; i < sizeof(randomBytes); i++) {
        [token appendFormat:@"%02x", randomBytes[i]];
    }

    NSError *error = nil;
    [token writeToFile:PCTokenPath
            atomically:YES
              encoding:NSUTF8StringEncoding
                 error:&error];
    chmod(PCTokenPath.fileSystemRepresentation, 0600);
    if (error) NSLog(@"[551UKOBSBridge] token write error: %@", error);
    return token;
}

static BOOL PCReadPairingHeader(int client, NSString *token) {
    struct timeval timeout = {.tv_sec = 5, .tv_usec = 0};
    setsockopt(client, SOL_SOCKET, SO_RCVTIMEO, &timeout, sizeof(timeout));

    NSMutableData *line = [NSMutableData data];
    while (line.length < 256) {
        uint8_t byte = 0;
        ssize_t count = recv(client, &byte, 1, 0);
        if (count != 1) return NO;
        if (byte == '\n') break;
        [line appendBytes:&byte length:1];
    }

    NSString *header = [[NSString alloc] initWithData:line encoding:NSUTF8StringEncoding];
    if ([header hasSuffix:@"\r"]) {
        header = [header substringToIndex:header.length - 1];
    }
    NSString *expected = [NSString stringWithFormat:@"551UKOBS/1 %@", token];
    return token.length >= 32 && [header isEqualToString:expected];
}

static void PCPublishJPEG(NSData *jpeg, NSUInteger *frameCount) {
    if (jpeg.length < 4 || jpeg.length > PCMaximumJPEGSize) return;
    const uint8_t *bytes = jpeg.bytes;
    if (bytes[0] != 0xFF || bytes[1] != 0xD8 ||
        bytes[jpeg.length - 2] != 0xFF || bytes[jpeg.length - 1] != 0xD9) {
        return;
    }

    NSError *error = nil;
    if (![jpeg writeToFile:PCFramePath options:NSDataWritingAtomic error:&error]) {
        if (error) NSLog(@"[551UKOBSBridge] frame write error: %@", error);
        return;
    }

    (*frameCount)++;
    PCWriteStatus(@"OBS connected; receiving MJPEG frames", @{
        @"connected": @YES,
        @"framesReceived": @(*frameCount),
        @"lastFrameAt": @(NSDate.date.timeIntervalSince1970),
        @"lastFrameBytes": @(jpeg.length)
    });
}

static void PCHandleClient(int client, NSString *token) {
    if (!PCReadPairingHeader(client, token)) {
        PCWriteStatus(@"Rejected client: invalid pairing token", @{@"connected": @NO});
        close(client);
        return;
    }

    struct timeval timeout = {.tv_sec = 10, .tv_usec = 0};
    setsockopt(client, SOL_SOCKET, SO_RCVTIMEO, &timeout, sizeof(timeout));
    int keepAlive = 1;
    setsockopt(client, SOL_SOCKET, SO_KEEPALIVE, &keepAlive, sizeof(keepAlive));

    PCWriteStatus(@"OBS relay paired", @{@"connected": @YES});

    NSMutableData *jpeg = [NSMutableData data];
    BOOL collecting = NO;
    uint8_t previous = 0;
    uint8_t buffer[32768];
    NSUInteger frameCount = 0;

    while (YES) {
        ssize_t count = recv(client, buffer, sizeof(buffer), 0);
        if (count <= 0) break;

        for (ssize_t index = 0; index < count; index++) {
            uint8_t byte = buffer[index];

            if (!collecting) {
                if (previous == 0xFF && byte == 0xD8) {
                    uint8_t startMarker[2] = {0xFF, 0xD8};
                    [jpeg setLength:0];
                    [jpeg appendBytes:startMarker length:sizeof(startMarker)];
                    collecting = YES;
                }
            } else {
                [jpeg appendBytes:&byte length:1];

                if (previous == 0xFF && byte == 0xD9) {
                    PCPublishJPEG([jpeg copy], &frameCount);
                    collecting = NO;
                    [jpeg setLength:0];
                } else if (jpeg.length > PCMaximumJPEGSize) {
                    collecting = NO;
                    [jpeg setLength:0];
                }
            }
            previous = byte;
        }
    }

    close(client);
    PCWriteStatus(@"OBS relay disconnected", @{
        @"connected": @NO,
        @"framesReceived": @(frameCount),
        @"disconnectedAt": @(NSDate.date.timeIntervalSince1970)
    });
}

static int PCCreateListener(void) {
    int fd = socket(AF_INET, SOCK_STREAM, 0);
    if (fd < 0) return -1;

    int reuse = 1;
    setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &reuse, sizeof(reuse));

    struct sockaddr_in address = {0};
    address.sin_len = sizeof(address);
    address.sin_family = AF_INET;
    address.sin_port = htons(PCListenPort);
    address.sin_addr.s_addr = htonl(INADDR_ANY);

    if (bind(fd, (struct sockaddr *)&address, sizeof(address)) != 0 ||
        listen(fd, 2) != 0) {
        NSLog(@"[551UKOBSBridge] bind/listen failed: %s", strerror(errno));
        close(fd);
        return -1;
    }

    return fd;
}

int main(int argc, char *argv[]) {
    @autoreleasepool {
        signal(SIGPIPE, SIG_IGN);
        if (!PCEnsureDirectory()) return 2;

        NSString *token = PCCreateOrLoadToken();
        if (token.length < 32) return 3;

        int listener = PCCreateListener();
        if (listener < 0) {
            PCWriteStatus(@"Could not open TCP listener", @{@"connected": @NO});
            return 4;
        }

        chmod(PCBridgeDirectory.fileSystemRepresentation, 0700);
        PCWriteStatus(@"Ready for OBS MJPEG relay", @{
            @"connected": @NO,
            @"tokenFile": PCTokenPath,
            @"port": @(PCListenPort)
        });
        NSLog(@"[551UKOBSBridge] listening on TCP %u", PCListenPort);

        while (YES) {
            @autoreleasepool {
                int client = accept(listener, NULL, NULL);
                if (client < 0) {
                    if (errno == EINTR) continue;
                    sleep(1);
                    continue;
                }
                PCHandleClient(client, token);
            }
        }
    }
    return 0;
}
