#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import <substrate.h>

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

static void PCHookSelector(Class targetClass, const char *selectorName, IMP replacement, IMP *original) {
    if (!targetClass || !selectorName || !replacement || !original) return;

    SEL selector = sel_registerName(selectorName);
    Method method = class_getInstanceMethod(targetClass, selector);
    if (!method) {
        NSLog(@"[QuietActivationAlert] selector not found: %s", selectorName);
        return;
    }

    MSHookMessageEx(targetClass, selector, replacement, original);
}

%ctor {
    @autoreleasepool {
        NSString *bundleID = [[NSBundle mainBundle] bundleIdentifier];
        if (![bundleID isEqualToString:@"com.apple.springboard"]) return;

        Class alertController = objc_getClass("SBAlertItemsController");
        if (!alertController) {
            NSLog(@"[QuietActivationAlert] SBAlertItemsController not found");
            return;
        }

        PCHookSelector(alertController, "activateAlertItem:animated:", (IMP)PCHookedActivateAlertAnimated, (IMP *)&PCOrigActivateAlertAnimated);
        PCHookSelector(alertController, "activateAlertItem:", (IMP)PCHookedActivateAlert, (IMP *)&PCOrigActivateAlert);
        PCHookSelector(alertController, "_presentAlertItem:withPresenter:animated:", (IMP)PCHookedPresentAlert, (IMP *)&PCOrigPresentAlert);

        NSLog(@"[QuietActivationAlert] loaded; only SBActivationFailedAlertItem is filtered");
    }
}
