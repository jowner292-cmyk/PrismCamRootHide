#import <Foundation/Foundation.h>
#import <CoreMedia/CoreMedia.h>
#import <CoreVideo/CoreVideo.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <os/log.h>
#import <substrate.h>

static void (*PCOriginalEmitSampleBuffer)(id, SEL, CMSampleBufferRef);
static NSMutableSet<NSValue *> *PCLoggedOutputs;
static NSUInteger PCInstallAttempts = 0;

static id PCObjectResult(id object, SEL selector) {
    if (!object || ![object respondsToSelector:selector]) return nil;
    return ((id (*)(id, SEL))objc_msgSend)(object, selector);
}

static BOOL PCBecameKnownOutput(id output, id node, Class sourceClass, NSString **roleOut) {
    if (!output || !node || ![node isKindOfClass:sourceClass]) return NO;

    id preview = PCObjectResult(node, sel_registerName("previewOutput"));
    id video = PCObjectResult(node, sel_registerName("videoCaptureOutput"));
    id still = PCObjectResult(node, sel_registerName("stillImageOutput"));

    if (output == preview) {
        if (roleOut) *roleOut = @"preview";
        return YES;
    }
    if (output == video) {
        if (roleOut) *roleOut = @"videoCapture";
        return YES;
    }
    if (output == still) {
        if (roleOut) *roleOut = @"stillImage";
        return YES;
    }
    return NO;
}

static void PCLogFirstSampleForOutput(id output, id node, NSString *role,
                                      CMSampleBufferRef sampleBuffer) {
    NSValue *key = [NSValue valueWithPointer:(__bridge const void *)output];
    @synchronized (PCLoggedOutputs) {
        if ([PCLoggedOutputs containsObject:key]) return;
        [PCLoggedOutputs addObject:key];
    }

    NSString *outputName = PCObjectResult(output, sel_registerName("name")) ?: @"<unnamed>";
    NSString *portType = PCObjectResult(node, sel_registerName("portType")) ?: @"<unknown>";
    unsigned int mediaType = 0;
    BOOL isVideo = NO;

    if ([output respondsToSelector:sel_registerName("mediaType")]) {
        mediaType = ((unsigned int (*)(id, SEL))objc_msgSend)(
            output, sel_registerName("mediaType"));
    }
    if ([output respondsToSelector:sel_registerName("mediaTypeIsVideo")]) {
        isVideo = ((BOOL (*)(id, SEL))objc_msgSend)(
            output, sel_registerName("mediaTypeIsVideo"));
    }

    CVPixelBufferRef pixelBuffer = sampleBuffer ? CMSampleBufferGetImageBuffer(sampleBuffer) : NULL;
    size_t width = pixelBuffer ? CVPixelBufferGetWidth(pixelBuffer) : 0;
    size_t height = pixelBuffer ? CVPixelBufferGetHeight(pixelBuffer) : 0;
    OSType pixelFormat = pixelBuffer ? CVPixelBufferGetPixelFormatType(pixelBuffer) : 0;

    os_log_info(OS_LOG_DEFAULT,
        "[PrismCamProbe] role=%{public}@ name=%{public}@ port=%{public}@ mediaType=%u isVideo=%{public}d width=%{public}zu height=%{public}zu pixelFormat=0x%{public}08x output=%{public}p node=%{public}p",
        role, outputName, portType, mediaType, isVideo, width, height,
        (unsigned int)pixelFormat, (__bridge void *)output, (__bridge void *)node);
}

static void PCProbeEmitSampleBuffer(id self, SEL selector, CMSampleBufferRef sampleBuffer) {
    @autoreleasepool {
        Class sourceClass = objc_getClass("BWMultiStreamCameraSourceNode");
        id node = PCObjectResult(self, sel_registerName("node"));
        NSString *role = nil;

        if (sourceClass && PCBecameKnownOutput(self, node, sourceClass, &role)) {
            PCLogFirstSampleForOutput(self, node, role, sampleBuffer);
        }
    }

    if (PCOriginalEmitSampleBuffer) {
        PCOriginalEmitSampleBuffer(self, selector, sampleBuffer);
    }
}

static BOOL PCArgumentIsPointer(const char *type) {
    if (!type) return NO;
    while (*type == 'r' || *type == 'n' || *type == 'N' ||
           *type == 'o' || *type == 'O' || *type == 'R' || *type == 'V') {
        type++;
    }
    return *type == '^';
}

static void PCInstallProbeHook(void) {
    if (PCOriginalEmitSampleBuffer) return;

    Class outputClass = objc_getClass("BWNodeOutput");
    Class sourceClass = objc_getClass("BWMultiStreamCameraSourceNode");
    SEL selector = sel_registerName("emitSampleBuffer:");
    Method method = outputClass ? class_getInstanceMethod(outputClass, selector) : NULL;

    BOOL compatible = (outputClass != Nil &&
                       sourceClass != Nil &&
                       method != NULL &&
                       method_getNumberOfArguments(method) == 3);

    if (compatible) {
        char returnType[16] = {0};
        char sampleType[32] = {0};
        method_getReturnType(method, returnType, sizeof(returnType));
        method_getArgumentType(method, 2, sampleType, sizeof(sampleType));
        compatible = (returnType[0] == 'v' && PCArgumentIsPointer(sampleType));
    }

    if (compatible) {
        MSHookMessageEx(outputClass, selector,
                        (IMP)PCProbeEmitSampleBuffer,
                        (IMP *)&PCOriginalEmitSampleBuffer);
    }

    if (PCOriginalEmitSampleBuffer) {
        os_log_info(OS_LOG_DEFAULT,
            "[PrismCamProbe] installed in mediaserverd; source-output-only observer; buffers pass through unchanged");
        return;
    }

    PCInstallAttempts++;
    if (PCInstallAttempts <= 30) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC),
                       dispatch_get_main_queue(), ^{
            PCInstallProbeHook();
        });
    } else {
        os_log_error(OS_LOG_DEFAULT,
            "[PrismCamProbe] not installed: expected iOS 16 BWNodeOutput/BWMultiStreamCameraSourceNode methods unavailable");
    }
}

%ctor {
    @autoreleasepool {
        PCLoggedOutputs = [NSMutableSet new];
        os_log_info(OS_LOG_DEFAULT, "[PrismCamProbe] loaded; waiting for CMCapture source outputs");
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC),
                       dispatch_get_main_queue(), ^{
            PCInstallProbeHook();
        });
    }
}
