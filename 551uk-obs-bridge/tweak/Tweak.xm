#import <Foundation/Foundation.h>
#import <CoreMedia/CoreMedia.h>
#import <CoreVideo/CoreVideo.h>
#import <CoreImage/CoreImage.h>
#import <objc/runtime.h>
#import <substrate.h>
#import <dlfcn.h>
#import <string.h>

static NSString * const PCConfigPath = @"/var/mobile/Media/DCIM/vcam.plist";
static NSString * const PCFramePath = @"/var/mobile/Media/DCIM/551UK-OBS-Bridge/latest.jpg";
static NSString * const PCStatusPath = @"/var/mobile/Media/DCIM/551UK-OBS-Bridge/camera-status.plist";

typedef CMSampleBufferRef (*PCNextSampleFunction)(id, SEL);
static PCNextSampleFunction PCOriginalCopyNextSampleBuffer = NULL;

static NSLock *PCStateLock;
static NSDictionary *PCConfiguration;
static CIImage *PCOBSImage;
static NSDate *PCOBSImageDate;
static CFTimeInterval PCLastConfigurationRead = 0;
static CFTimeInterval PCLastFrameStat = 0;
static CFTimeInterval PCLastStatusWrite = 0;
static BOOL PCHookInstalled = NO;

// 551UK's own renderer explicitly requests sRGB. Preserve the decoded
// CIImage's source colour space instead of forcing an sRGB conversion.
typedef void (*PCRenderWithColorSpaceFunction)(id, SEL, CIImage *, CVPixelBufferRef, CGRect, CGColorSpaceRef);
static PCRenderWithColorSpaceFunction PCOriginalRenderWithColorSpace = NULL;
static BOOL PCCallerIs551UKCore(void *returnAddress);

static void PCBridgeRenderPreservingSourceColorSpace(id self, SEL selector, CIImage *image,
                                                       CVPixelBufferRef pixelBuffer, CGRect bounds,
                                                       CGColorSpaceRef requestedColorSpace) {
    void *caller = __builtin_return_address(0);
    if (PCCallerIs551UKCore(caller)) {
        CGColorSpaceRef sourceColorSpace = image ? image.colorSpace : NULL;
        requestedColorSpace = sourceColorSpace;
    }
    if (PCOriginalRenderWithColorSpace) {
        PCOriginalRenderWithColorSpace(self, selector, image, pixelBuffer, bounds, requestedColorSpace);
    }
}

typedef int (*PCApplyLibSandyProfileFunction)(const char *);
static void *PCLibSandyHandle = NULL;
static BOOL PCSandboxProfileApplied = NO;

static BOOL PCApplySandboxProfile(void) {
    if (PCSandboxProfileApplied) return YES;

    if (!PCLibSandyHandle) {
        PCLibSandyHandle = dlopen("/var/jb/usr/lib/libsandy.dylib", RTLD_NOW);
    }
    if (!PCLibSandyHandle) {
        NSLog(@"[551UKOBSBridge] could not load libSandy: %s", dlerror());
        return NO;
    }

    PCApplyLibSandyProfileFunction applyProfile =
        (PCApplyLibSandyProfileFunction)dlsym(PCLibSandyHandle, "libSandy_applyProfile");
    if (!applyProfile) {
        NSLog(@"[551UKOBSBridge] libSandy_applyProfile is unavailable");
        return NO;
    }

    int result = applyProfile("551UKOBSBridge");
    PCSandboxProfileApplied = (result == 0);
    if (!PCSandboxProfileApplied) {
        NSLog(@"[551UKOBSBridge] libSandy profile application failed: %d", result);
    }
    return PCSandboxProfileApplied;
}

static void PCWriteStatus(NSString *message, NSDictionary *extra) {
    CFTimeInterval now = CFAbsoluteTimeGetCurrent();
    if (now - PCLastStatusWrite < 1.0) return;
    PCLastStatusWrite = now;
    NSMutableDictionary *status = [@{
        @"message": message ?: @"551UK OBS Bridge",
        @"updatedAt": @(NSDate.date.timeIntervalSince1970)
    } mutableCopy];
    if (extra) [status addEntriesFromDictionary:extra];
    [status writeToFile:PCStatusPath atomically:YES];
}

static BOOL PCGetCurrentOBSImage(CIImage * __strong *imageOut) {
    if (!PCStateLock) PCStateLock = [NSLock new];

    [PCStateLock lock];
    CFTimeInterval now = CFAbsoluteTimeGetCurrent();

    if (!PCConfiguration || now - PCLastConfigurationRead >= 0.5) {
        PCConfiguration = [NSDictionary dictionaryWithContentsOfFile:PCConfigPath];
        PCLastConfigurationRead = now;
    }

    BOOL masterEnabled = [PCConfiguration[@"masterEnabled"] boolValue];
    BOOL virtualEnabled = [PCConfiguration[@"enabled"] boolValue];
    BOOL videoMode = [PCConfiguration[@"mediaType"] isEqualToString:@"video"];
    // The phone's 551UK overlay owns source selection. Media mode must never
    // be overwritten by incoming OBS frames, even while the PC relay is live.
    BOOL obsSourceSelected = [PCConfiguration[@"obsBridgeMode"] isEqualToString:@"obs"];
    if (!masterEnabled || !virtualEnabled || !videoMode || !obsSourceSelected) {
        PCOBSImage = nil;
        PCOBSImageDate = nil;
        [PCStateLock unlock];
        return NO;
    }

    if (now - PCLastFrameStat >= 0.03) {
        PCLastFrameStat = now;
        NSDictionary *attributes = [[NSFileManager defaultManager] attributesOfItemAtPath:PCFramePath error:nil];
        NSDate *modified = attributes[NSFileModificationDate];

        if (modified && ![modified isEqualToDate:PCOBSImageDate]) {
            NSData *data = [NSData dataWithContentsOfFile:PCFramePath
                                                  options:NSDataReadingMappedIfSafe
                                                    error:nil];
            CIImage *decoded = data.length ? [CIImage imageWithData:data] : nil;
            if (decoded && !CGRectIsEmpty(decoded.extent)) {
                PCOBSImage = decoded;
                PCOBSImageDate = modified;
            }
        }
    }

    NSDate *frameDate = PCOBSImageDate;
    CIImage *currentImage = PCOBSImage;
    BOOL fresh = frameDate && ([NSDate.date timeIntervalSinceDate:frameDate] <= 2.5);
    if (fresh && currentImage) {
        *imageOut = currentImage;
        [PCStateLock unlock];
        return YES;
    }

    [PCStateLock unlock];
    return NO;
}

static CIImage *PCAspectFillImage(CIImage *source, CGRect target) {
    CGRect sourceRect = source.extent;
    if (CGRectIsEmpty(sourceRect) || CGRectIsInfinite(sourceRect)) return nil;

    CGFloat scale = MAX(CGRectGetWidth(target) / CGRectGetWidth(sourceRect),
                        CGRectGetHeight(target) / CGRectGetHeight(sourceRect));
    CIImage *scaled = [source imageByApplyingTransform:CGAffineTransformMakeScale(scale, scale)];
    CGRect scaledRect = scaled.extent;

    CGFloat dx = CGRectGetMidX(target) - CGRectGetMidX(scaledRect);
    CGFloat dy = CGRectGetMidY(target) - CGRectGetMidY(scaledRect);
    CIImage *centered = [scaled imageByApplyingTransform:CGAffineTransformMakeTranslation(dx, dy)];
    return [centered imageByCroppingToRect:target];
}

static void PCReplace551UKDecodedFrame(CMSampleBufferRef sampleBuffer) {
    if (!sampleBuffer) return;

    CIImage *obsImage = nil;
    if (!PCGetCurrentOBSImage(&obsImage)) return;

    CVPixelBufferRef pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer);
    if (!pixelBuffer) return;

    size_t width = CVPixelBufferGetWidth(pixelBuffer);
    size_t height = CVPixelBufferGetHeight(pixelBuffer);
    if (!width || !height) return;

    @try {
        CGRect target = CGRectMake(0, 0, width, height);
        CIImage *output = PCAspectFillImage(obsImage, target);
        if (!output) return;

        static CIContext *context;
        static dispatch_once_t onceToken;
        dispatch_once(&onceToken, ^{
            context = [CIContext contextWithOptions:@{
                kCIContextUseSoftwareRenderer: @NO,
                kCIContextCacheIntermediates: @NO
            }];
        });

        // The observed 551UK decoder supplies 420f (bi-planar NV12).
        // Core Image renders directly into this CVPixelBuffer format.
        [context render:output toCVPixelBuffer:pixelBuffer];

        PCWriteStatus(@"OBS frames are being supplied to the 551UK decoder", @{
            @"active": @YES,
            @"width": @(width),
            @"height": @(height),
            @"pixelFormat": @(CVPixelBufferGetPixelFormatType(pixelBuffer)),
            @"frameAt": @(NSDate.date.timeIntervalSince1970)
        });
    } @catch (NSException *exception) {
        PCWriteStatus(@"Frame conversion exception; original 551UK sample retained", @{
            @"active": @NO,
            @"exception": exception.reason ?: @"unknown"
        });
    }
}

static BOOL PCCallerIs551UKCore(void *returnAddress) {
    Dl_info information = {0};
    if (!returnAddress || !dladdr(returnAddress, &information) || !information.dli_fname) {
        return NO;
    }

    const char *fileName = strrchr(information.dli_fname, '/');
    fileName = fileName ? fileName + 1 : information.dli_fname;
    return strcmp(fileName, "VCamCore.dylib") == 0;
}

static CMSampleBufferRef PCBridgeCopyNextSampleBuffer(id self, SEL selector) {
    void *caller = __builtin_return_address(0);

    if (!PCOriginalCopyNextSampleBuffer) return NULL;
    CMSampleBufferRef sample = PCOriginalCopyNextSampleBuffer(self, selector);
    if (!sample) return sample;

    // Strictly scope the adapter to 551UK's own decoder callsite.
    // All other AVAssetReader clients receive their original sample untouched.
    if (PCCallerIs551UKCore(caller)) {
        @autoreleasepool {
            PCReplace551UKDecodedFrame(sample);
        }
    }
    return sample;
}

static void PCInstallHook(unsigned attempt) {
    // Obtain this add-on's narrow file permission inside mediaserverd first.
    if (!PCApplySandboxProfile()) {
        if (attempt < 20) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC),
                           dispatch_get_main_queue(), ^{ PCInstallHook(attempt + 1); });
        }
        return;
    }

    // Do not install any AVFoundation hook unless 551UK itself is master-enabled.
    // 551UK's Apply/Respring restarts mediaserverd when this setting changes.
    NSDictionary *startupConfig = [NSDictionary dictionaryWithContentsOfFile:PCConfigPath];
    if (![startupConfig[@"masterEnabled"] boolValue]) {
        PCWriteStatus(@"No decoder hook installed: enable 551UK Master Enable and Apply/Respring", @{
            @"hookInstalled": @NO,
            @"waitingFor551UKMasterEnable": @YES
        });
        return;
    }

    Class outputClass = objc_getClass("AVAssetReaderTrackOutput");
    SEL selector = sel_registerName("copyNextSampleBuffer");

    if (!outputClass) {
        if (attempt < 20) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC),
                           dispatch_get_main_queue(), ^{
                PCInstallHook(attempt + 1);
            });
        }
        return;
    }

    Method method = class_getInstanceMethod(outputClass, selector);
    if (!method || method_getNumberOfArguments(method) != 2) {
        if (attempt < 20) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC),
                           dispatch_get_main_queue(), ^{ PCInstallHook(attempt + 1); });
        }
        return;
    }

    char returnType[96] = {0};
    method_getReturnType(method, returnType, sizeof(returnType));
    if (returnType[0] != '^') {
        if (attempt < 20) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC),
                           dispatch_get_main_queue(), ^{ PCInstallHook(attempt + 1); });
        }
        return;
    }

    MSHookMessageEx(outputClass,
                    selector,
                    (IMP)PCBridgeCopyNextSampleBuffer,
                    (IMP *)&PCOriginalCopyNextSampleBuffer);
    PCHookInstalled = (PCOriginalCopyNextSampleBuffer != NULL);

    // Keep 551UK's own frames in their decoded source colour space. This hook
    // is scoped to VCamCore.dylib call sites; all other CIContext users are
    // passed through with their original requested colour space.
    Class contextClass = objc_getClass("CIContext");
    SEL renderSelector = sel_registerName("render:toCVPixelBuffer:bounds:colorSpace:");
    Method renderMethod = contextClass ? class_getInstanceMethod(contextClass, renderSelector) : NULL;
    if (renderMethod && method_getNumberOfArguments(renderMethod) == 6) {
        MSHookMessageEx(contextClass, renderSelector,
                        (IMP)PCBridgeRenderPreservingSourceColorSpace,
                        (IMP *)&PCOriginalRenderWithColorSpace);
    }

    PCWriteStatus(PCHookInstalled
        ? @"551UK decoder adapter loaded; waiting for OBS and 551UK video mode"
        : @"Could not install the 551UK decoder adapter",
        @{@"hookInstalled": @(PCHookInstalled)});
}

%ctor {
    @autoreleasepool {
        PCStateLock = [NSLock new];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC),
                       dispatch_get_main_queue(), ^{
            PCInstallHook(0);
        });
    }
}
