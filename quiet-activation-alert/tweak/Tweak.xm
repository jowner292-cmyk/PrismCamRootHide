#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import <substrate.h>
#import <dispatch/dispatch.h>

typedef void (*PCActivateAlertAnimated)(id, SEL, id, BOOL);
typedef void (*PCActivateAlert)(id, SEL, id);
typedef void (*PCPresentAlert)(id, SEL, id, id, BOOL);

static PCActivateAlertAnimated PCOrigActivateAlertAnimated = NULL;
static PCActivateAlert PCOrigActivateAlert = NULL;
static PCPresentAlert PCOrigPresentAlert = NULL;

static BOOL PCIsActivationFailedAlert(id alertItem) {
    if (!alertItem) return NO;

    Class activationFailedClass = objc_getClass("SBActivationFailedAlertItem");
    if (!activationFailedClass) return NO;

    return [alertItem isKindOfClass:activationFailedClass];
}

static void PCHookedActivateAlertAnimated(id self, SEL _cmd, id alertItem, BOOL animated) {
    if (PCIsActivationFailedAlert(alertItem)) {
        NSLog(@"[QuietActivationAlert] suppressed SBActivationFailedAlertItem at activation");
        return;
    }

    if (PCOrigActivateAlertAnimated) {
        PCOrigActivateAlertAnimated(self, _cmd, alertItem, animated);
    }
}

static void PCHookedActivateAlert(id self, SEL _cmd, id alertItem) {
    if (PCIsActivationFailedAlert(alertItem)) {
        NSLog(@"[QuietActivationAlert] suppressed SBActivationFailedAlertItem at activation");
        return;
    }

    if (PCOrigActivateAlert) {
        PCOrigActivateAlert(self, _cmd, alertItem);
    }
}

static void PCHookedPresentAlert(id self, SEL _cmd, id alertItem, id presenter, BOOL animated) {
    if (PCIsActivationFailedAlert(alertItem)) {
        NSLog(@"[QuietActivationAlert] blocked SBActivationFailedAlertItem presentation");
        return;
    }

    if (PCOrigPresentAlert) {
        PCOrigPresentAlert(self, _cmd, alertItem, presenter, animated);
    }
}


static BOOL PCHookSelector(Class targetClass,
                           const char *selectorName,
                           IMP replacement,
                           IMP *original) {
    if (!targetClass || !selectorName || !replacement || !original) return NO;

    SEL selector = sel_registerName(selectorName);
    Method method = class_getInstanceMethod(targetClass, selector);
    if (!method) {
        NSLog(@"[QuietActivationAlert] selector not ready: %s", selectorName);
        return NO;
    }

    MSHookMessageEx(targetClass, selector, replacement, original);
    return (*original != NULL);
}

static BOOL PCHooksInstalled = NO;

static void PCInstallHooks(unsigned attempt) {
    if (PCHooksInstalled) return;

    Class alertController = objc_getClass("SBAlertItemsController");
    Class activationFailedClass = objc_getClass("SBActivationFailedAlertItem");

    if (!alertController || !activationFailedClass) {
        if (attempt < 30) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{
                PCInstallHooks(attempt + 1);
            });
        } else {
            NSLog(@"[QuietActivationAlert] SpringBoard alert classes never became available");
        }
        return;
    }

    BOOL animated = PCHookSelector(alertController,
                                   "activateAlertItem:animated:",
                                   (IMP)PCHookedActivateAlertAnimated,
                                   (IMP *)&PCOrigActivateAlertAnimated);

    BOOL activate = PCHookSelector(alertController,
                                   "activateAlertItem:",
                                   (IMP)PCHookedActivateAlert,
                                   (IMP *)&PCOrigActivateAlert);

    BOOL present = PCHookSelector(alertController,
                                  "_presentAlertItem:withPresenter:animated:",
                                  (IMP)PCHookedPresentAlert,
                                  (IMP *)&PCOrigPresentAlert);

    PCHooksInstalled = animated || activate || present;

    if (PCHooksInstalled) {
        NSLog(@"[QuietActivationAlert] installed: only SBActivationFailedAlertItem is filtered (activateAnimated=%d activate=%d present=%d)",
              animated, activate, present);
    } else if (attempt < 30) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            PCInstallHooks(attempt + 1);
        });
    } else {
        NSLog(@"[QuietActivationAlert] no compatible alert-controller hooks found");
    }
}

%ctor {
    @autoreleasepool {
        NSString *bundleID = [[NSBundle mainBundle] bundleIdentifier];
        if (![bundleID isEqualToString:@"com.apple.springboard"]) return;

        // SpringBoard's alert controller can be registered after injected tweak constructors run.
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(NSEC_PER_SEC / 2)),
                       dispatch_get_main_queue(), ^{
            PCInstallHooks(0);
        });
    }
}
