#import <Foundation/Foundation.h>
#import <CoreMedia/CoreMedia.h>
#import <CoreVideo/CoreVideo.h>
#import <objc/runtime.h>
#import <mach-o/dyld.h>
#import <mach-o/loader.h>
#import <mach/machine.h>
#import <ptrauth.h>
#import <substrate.h>
#import <dispatch/dispatch.h>
#import <syslog.h>
#import <stdint.h>
#import <string.h>

#if !defined(__arm64__)
#error VCamSystemWide requires arm64/arm64e
#endif

/*
 * VCam 1.1.0 arm64e fingerprint:
 * UUID: 16 f1 ed a8 37 a7 36 09 88 b0 3e 49 27 d3 9b f9
 * SHA-256 of universal VCam.dylib:
 * 3eea133efabddc67e9eac2155d29c999cb462539f2f12115e5ed87cd61cb72fa
 *
 * In this exact arm64e image, 0x6c90 is VCam's shared frame renderer.
 * Existing VCam video/still wrappers pass a CVPixelBufferRef in x0.
 * Refuse all binary UUIDs other than this validated build.
 */
static const uint8_t kExpectedVCamUUID[16] = {
    0x16, 0xf1, 0xed, 0xa8, 0x37, 0xa7, 0x36, 0x09,
    0x88, 0xb0, 0x3e, 0x49, 0x27, 0xd3, 0x9b, 0xf9
};
static const uintptr_t kVCamRenderOffset = 0x6c90;
static const uintptr_t kVCamActiveFlagOffset = 0xc3fc;

typedef void (*VCamRenderer)(CVPixelBufferRef);
static VCamRenderer gRenderer = NULL;
static volatile uint32_t *gVCamActiveFlag = NULL;
static void (*gOriginalEmitSampleBuffer)(id, SEL, CMSampleBufferRef) = NULL;
static volatile int gInstalled = 0;
static volatile int gFirstFrameLogged = 0;
static unsigned int gInstallAttempts = 0;

static void VCamLog(const char *message) {
    syslog(LOG_NOTICE, "[VCamSystemWide] %s", message ? message : "(null)");
}

static BOOL VCamResolveImage(void) {
    const uint32_t imageCount = _dyld_image_count();
    for (uint32_t i = 0; i < imageCount; i++) {
        const char *imageName = _dyld_get_image_name(i);
        if (!imageName || !strstr(imageName, "VCam.dylib")) continue;

        const struct mach_header *header = _dyld_get_image_header(i);
        if (!header || header->magic != MH_MAGIC_64) continue;

        const struct mach_header_64 *header64 = (const struct mach_header_64 *)header;
        const cpu_subtype_t subtype = (cpu_subtype_t)(header64->cpusubtype & ~CPU_SUBTYPE_MASK);
        if (subtype != CPU_SUBTYPE_ARM64E) {
            VCamLog("Found VCam.dylib, but it is not the expected arm64e slice");
            return NO;
        }

        const struct load_command *command =
            (const struct load_command *)((const uint8_t *)header64 + sizeof(struct mach_header_64));
        const uint8_t *uuid = NULL;
        for (uint32_t c = 0; c < header64->ncmds; c++) {
            if (command->cmd == LC_UUID && command->cmdsize >= sizeof(struct uuid_command)) {
                uuid = ((const struct uuid_command *)command)->uuid;
                break;
            }
            command = (const struct load_command *)((const uint8_t *)command + command->cmdsize);
        }

        if (!uuid || memcmp(uuid, kExpectedVCamUUID, sizeof(kExpectedVCamUUID)) != 0) {
            VCamLog("VCam.dylib UUID mismatch; refusing to use unvalidated offsets");
            return NO;
        }

        const intptr_t slide = _dyld_get_image_vmaddr_slide(i);
        const uintptr_t rendererAddress = (uintptr_t)(slide + (intptr_t)kVCamRenderOffset);
        const uintptr_t activeAddress = (uintptr_t)(slide + (intptr_t)kVCamActiveFlagOffset);

        void *signedAddress = ptrauth_sign_unauthenticated(
            (void *)rendererAddress, ptrauth_key_function_pointer, 0
        );
        gRenderer = (VCamRenderer)signedAddress;
        gVCamActiveFlag = (volatile uint32_t *)activeAddress;
        VCamLog("Matched VCam 1.1.0 arm64e image and resolved shared renderer");
        return YES;
    }
    return NO;
}

static void VCamSystemWideEmitSampleBuffer(id self, SEL selector, CMSampleBufferRef sampleBuffer) {
    if (sampleBuffer && gRenderer && gVCamActiveFlag &&
        __atomic_load_n(gVCamActiveFlag, __ATOMIC_RELAXED) != 0) {

        CMFormatDescriptionRef format = CMSampleBufferGetFormatDescription(sampleBuffer);
        if (format && CMFormatDescriptionGetMediaType(format) == kCMMediaType_Video) {
            CVPixelBufferRef pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer);
            if (pixelBuffer &&
                CVPixelBufferGetWidth(pixelBuffer) > 0 &&
                CVPixelBufferGetHeight(pixelBuffer) > 0) {
                gRenderer(pixelBuffer);
                if (__atomic_exchange_n(&gFirstFrameLogged, 1, __ATOMIC_RELAXED) == 0) {
                    VCamLog("BWNodeOutput forwarded a frame through VCam's shared renderer");
                }
            }
        }
    }

    if (gOriginalEmitSampleBuffer) {
        gOriginalEmitSampleBuffer(self, selector, sampleBuffer);
    }
}

static BOOL VCamInstallOutputHook(void) {
    Class outputClass = objc_getClass("BWNodeOutput");
    if (!outputClass) return NO;

    SEL selector = sel_registerName("emitSampleBuffer:");
    Method method = class_getInstanceMethod(outputClass, selector);
    if (!method || method_getNumberOfArguments(method) != 3) return NO;

    char returnType[8] = {0};
    method_getReturnType(method, returnType, sizeof(returnType));
    if (returnType[0] != 'v') {
        VCamLog("BWNodeOutput selector has unexpected return type; refusing to hook");
        return NO;
    }

    MSHookMessageEx(outputClass, selector,
                    (IMP)VCamSystemWideEmitSampleBuffer,
                    (IMP *)&gOriginalEmitSampleBuffer);

    if (!gOriginalEmitSampleBuffer) {
        VCamLog("MSHookMessageEx did not return original BWNodeOutput implementation");
        return NO;
    }
    VCamLog("Installed BWNodeOutput camera-output hook in mediaserverd");
    return YES;
}

static void VCamTryInstall(void) {
    if (__atomic_load_n(&gInstalled, __ATOMIC_ACQUIRE)) return;

    gInstallAttempts++;
    if (!gRenderer && !VCamResolveImage()) {
        if (gInstallAttempts < 180) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)NSEC_PER_SEC),
                           dispatch_get_global_queue(QOS_CLASS_UTILITY, 0),
                           ^{ VCamTryInstall(); });
        } else {
            VCamLog("VCam 1.1.0 arm64e image not found after 180 seconds; extension inactive");
        }
        return;
    }

    if (!VCamInstallOutputHook()) {
        if (gInstallAttempts < 180) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)NSEC_PER_SEC),
                           dispatch_get_global_queue(QOS_CLASS_UTILITY, 0),
                           ^{ VCamTryInstall(); });
        } else {
            VCamLog("BWNodeOutput unavailable after 180 seconds; extension inactive");
        }
        return;
    }

    __atomic_store_n(&gInstalled, 1, __ATOMIC_RELEASE);
}

%ctor {
    @autoreleasepool {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2 * NSEC_PER_SEC)),
                       dispatch_get_global_queue(QOS_CLASS_UTILITY, 0),
                       ^{ VCamTryInstall(); });
    }
}
