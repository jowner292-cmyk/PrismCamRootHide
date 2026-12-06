#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <CoreFoundation/CoreFoundation.h>
#import <objc/runtime.h>
#import <substrate.h>

static NSString * const PCOverlayConfigPath = @"/var/mobile/Media/DCIM/vcam.plist";
static void (*PCOriginalPresentViewController)(UIViewController *, SEL, UIViewController *, BOOL, void (^)(void));

static NSString *PCCurrentBridgeMode(void) {
    NSDictionary *configuration = [NSDictionary dictionaryWithContentsOfFile:PCOverlayConfigPath];
    return [configuration[@"obsBridgeMode"] isEqualToString:@"obs"] ? @"obs" : @"media";
}

static BOOL PCSetBridgeMode(NSString *mode) {
    NSMutableDictionary *configuration = [[NSDictionary dictionaryWithContentsOfFile:PCOverlayConfigPath] mutableCopy];
    if (!configuration) configuration = [NSMutableDictionary dictionary];
    configuration[@"obsBridgeMode"] = mode;
    BOOL saved = [configuration writeToFile:PCOverlayConfigPath atomically:YES];
    if (saved) {
        CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
            CFSTR("com.gtgt.551ukobsbridge.modechanged"), NULL, NULL, YES);
    }
    return saved;
}

static BOOL PCAlertAlreadyHasBridgeAction(UIAlertController *alert) {
    for (UIAlertAction *action in alert.actions) {
        if ([action.title isEqualToString:@"Use OBS Video"] ||
            [action.title isEqualToString:@"Use 551UK Media"]) return YES;
    }
    return NO;
}

static void PCBridgePresentViewController(UIViewController *self, SEL selector,
                                           UIViewController *viewController,
                                           BOOL animated, void (^completion)(void)) {
    if ([viewController isKindOfClass:[UIAlertController class]]) {
        UIAlertController *alert = (UIAlertController *)viewController;
        if ([alert.title isEqualToString:@"Virtual Cam"] &&
            !PCAlertAlreadyHasBridgeAction(alert)) {
            BOOL obsSelected = [PCCurrentBridgeMode() isEqualToString:@"obs"];
            NSString *title = obsSelected ? @"Use 551UK Media" : @"Use OBS Video";
            UIAlertAction *sourceAction = [UIAlertAction actionWithTitle:title
                style:UIAlertActionStyleDefault
                handler:^(__unused UIAlertAction *action) {
                    NSString *nextMode = obsSelected ? @"media" : @"obs";
                    if (!PCSetBridgeMode(nextMode)) {
                        UIAlertController *error = [UIAlertController
                            alertControllerWithTitle:@"551UK OBS Bridge"
                            message:@"Could not save the source selection."
                            preferredStyle:UIAlertControllerStyleAlert];
                        [error addAction:[UIAlertAction actionWithTitle:@"OK"
                            style:UIAlertActionStyleDefault handler:nil]];
                        UIViewController *presenter = UIApplication.sharedApplication.keyWindow.rootViewController;
                        while (presenter.presentedViewController) presenter = presenter.presentedViewController;
                        [presenter presentViewController:error animated:YES completion:nil];
                    }
                }];
            [alert addAction:sourceAction];
        }
    }

    if (PCOriginalPresentViewController) {
        PCOriginalPresentViewController(self, selector, viewController, animated, completion);
    }
}

%ctor {
    @autoreleasepool {
        Class controllerClass = objc_getClass("UIViewController");
        SEL selector = sel_registerName("presentViewController:animated:completion:");
        Method method = controllerClass ? class_getInstanceMethod(controllerClass, selector) : NULL;
        if (method && method_getNumberOfArguments(method) == 5) {
            MSHookMessageEx(controllerClass, selector,
                (IMP)PCBridgePresentViewController,
                (IMP *)&PCOriginalPresentViewController);
        }
    }
}
