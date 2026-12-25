#import "SVShared.h"
#import <AudioToolbox/AudioToolbox.h>
#import <UIKit/UIKit.h>
#import <notify.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <spawn.h>
#import <unistd.h>

extern char **environ;

// ---------------------------------------------------------------------------
// Minimal Private Class Forward Declarations (iOS 15–18)
// ---------------------------------------------------------------------------

@interface SBFAuthenticationRequest : NSObject
@property (nonatomic, readonly) NSUInteger type;
@property (nonatomic, readonly) NSInteger source;
@property (nonatomic, readonly, copy, nullable) NSString *passcode;
- (instancetype)initForPasscode:(NSString *)passcode source:(NSInteger)source;
- (instancetype)initForPasscode:(NSString *)passcode source:(NSInteger)source handler:(void (^ _Nullable)(id))handler;
@end

@interface SBFUserAuthenticationController : NSObject
- (void)processAuthenticationRequest:(id)request responder:(id)responder;
@end

@interface SBLockScreenManager : NSObject
+ (instancetype)sharedInstance;
- (BOOL)isUILocked;
- (void)attemptUnlockWithPasscode:(NSString *)passcode finishUIUnlock:(BOOL)finish completion:(void (^ _Nullable)(BOOL succeeded, NSError * _Nullable error))completion;
@end

@interface SBIcon : NSObject
- (NSString *)leafIdentifier;
- (NSString *)applicationBundleID;
- (BOOL)isApplicationIcon;
@end

@interface SBHIconModel : NSObject
- (void)reloadIcons;
- (void)layout;
@end

@interface SBIconController : NSObject
+ (instancetype)sharedInstance;
- (SBHIconModel *)model;
@end

@interface SBApplication : NSObject
- (NSString *)bundleIdentifier;
@end

@interface SBApplicationController : NSObject
+ (instancetype)sharedInstance;
- (SBApplication *)applicationWithBundleIdentifier:(NSString *)bundleID;
@end

@interface SBDisplayItem : NSObject
- (NSString *)bundleIdentifier;
@end

@interface SBAppLayout : NSObject
- (NSArray<SBDisplayItem *> *)allItems;
- (BOOL)containsItemWithBundleIdentifier:(NSString *)bundleID;
@end

@interface NCNotificationRequest : NSObject
- (NSString *)sectionIdentifier;
@end

// ---------------------------------------------------------------------------
// Runtime State
// ---------------------------------------------------------------------------

static BOOL gEnabled = YES;
static BOOL gAutoUnlock = YES;
static BOOL gHideFromAppSwitcher = YES;
static BOOL gBlockAppLaunch = YES;
static BOOL gHideNotifications = YES;
static BOOL gLockRelocksSecretMode = YES;
static NSSet<NSString *> *gHiddenBundleIDs = nil;

// YES while the device is currently unlocked in Secret Mode.
static BOOL gSecretModeActive = NO;
// YES when the user entered the secret passcode without Auto-Unlock enabled;
// the very next real unlock (passcode/Face ID/Touch ID) will enter Secret Mode.
static BOOL gPendingSecretUnlock = NO;
// Re-entrancy guard when submitting the auto-unlock request.
static BOOL gSubmittingAutoUnlock = NO;

// ---------------------------------------------------------------------------
// Helpers
// ---------------------------------------------------------------------------

static BOOL SVShouldHideBundleID(NSString *bundleID) {
    if (!gEnabled) return NO;
    if (gSecretModeActive) return NO;
    if (bundleID.length == 0) return NO;
    // Never allow locking out Settings, SpringBoard, or Preferences itself.
    if ([bundleID isEqualToString:@"com.apple.Preferences"] ||
        [bundleID isEqualToString:@"com.apple.springboard"]) {
        return NO;
    }
    return [gHiddenBundleIDs containsObject:bundleID];
}

static NSString *SVBundleIDFromIcon(id icon) {
    if (!icon) return nil;
    if ([icon respondsToSelector:@selector(applicationBundleID)]) {
        NSString *bid = [(SBIcon *)icon applicationBundleID];
        if (bid.length > 0) return bid;
    }
    if ([icon respondsToSelector:@selector(leafIdentifier)]) {
        NSString *leaf = [(SBIcon *)icon leafIdentifier];
        if (leaf.length > 0) return leaf;
    }
    return nil;
}

static void SVPersistSecretModeStatus(void) {
    // Store non-sensitive runtime flag so Settings can display current mode.
    NSMutableDictionary *prefs = SVLoadPrefs();
    prefs[kSVKeySecretActiveFlag] = @(gSecretModeActive);
    [prefs writeToFile:SVPrefsPlistPath() atomically:YES];
    notify_post(kSVStatusChangedNotif);
}

static void SVReloadIconVisibility(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        @try {
            Class iconControllerClass = objc_getClass("SBIconController");
            if (!iconControllerClass || ![iconControllerClass respondsToSelector:@selector(sharedInstance)]) {
                return;
            }
            id controller = [iconControllerClass sharedInstance];
            if (!controller) return;

            id model = nil;
            if ([controller respondsToSelector:@selector(model)]) {
                model = [controller model];
            } else {
                @try {
                    model = [controller valueForKey:@"_model"];
                } @catch (NSException *ignored) {}
            }

            if (model && [model respondsToSelector:@selector(reloadIcons)]) {
                [(SBHIconModel *)model reloadIcons];
            } else if (model && [model respondsToSelector:@selector(layout)]) {
                [(SBHIconModel *)model layout];
            }
        } @catch (NSException *ignored) {}
    });
}

static void SVTerminateHiddenAppsIfRunning(void) {
    if (gHiddenBundleIDs.count == 0) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        @try {
            Class appCtrlClass = objc_getClass("SBApplicationController");
            if (!appCtrlClass || ![appCtrlClass respondsToSelector:@selector(sharedInstance)]) {
                return;
            }
            id appCtrl = [appCtrlClass sharedInstance];
            if (![appCtrl respondsToSelector:@selector(applicationWithBundleIdentifier:)]) return;

            SEL terminateSel = NSSelectorFromString(@"kill");
            SEL processStateSel = NSSelectorFromString(@"processState");

            for (NSString *bundleID in gHiddenBundleIDs) {
                id app = [appCtrl applicationWithBundleIdentifier:bundleID];
                if (!app) continue;
                if ([app respondsToSelector:processStateSel]) {
                    id state = ((id (*)(id, SEL))objc_msgSend)(app, processStateSel);
                    if (!state) continue;
                }
                if ([app respondsToSelector:@selector(valueForKey:)]) {
                    @try {
                        id process = [app valueForKey:@"_process"];
                        if (process && [process respondsToSelector:terminateSel]) {
                            ((void (*)(id, SEL))objc_msgSend)(process, terminateSel);
                        }
                    } @catch (NSException *ignored) {}
                }
            }
        } @catch (NSException *ignored) {}
    });
}

static void SVLoadPreferences(void) {
    NSDictionary *prefs = SVLoadPrefs();
    gEnabled = prefs[kSVKeyEnabled] ? [prefs[kSVKeyEnabled] boolValue] : YES;
    gAutoUnlock = prefs[kSVKeyAutoUnlock] ? [prefs[kSVKeyAutoUnlock] boolValue] : YES;
    gHideFromAppSwitcher = prefs[kSVKeyHideSwitcher] ? [prefs[kSVKeyHideSwitcher] boolValue] : YES;
    gBlockAppLaunch = prefs[kSVKeyBlockLaunch] ? [prefs[kSVKeyBlockLaunch] boolValue] : YES;
    gHideNotifications = prefs[kSVKeyHideNotifications] ? [prefs[kSVKeyHideNotifications] boolValue] : YES;
    gLockRelocksSecretMode = prefs[kSVKeyLockRelocks] ? [prefs[kSVKeyLockRelocks] boolValue] : YES;

    NSArray *apps = prefs[kSVKeyHiddenApps];
    if ([apps isKindOfClass:[NSArray class]]) {
        NSMutableSet *filtered = [NSMutableSet set];
        for (id item in apps) {
            if ([item isKindOfClass:[NSString class]] && ((NSString *)item).length > 0) {
                [filtered addObject:item];
            }
        }
        gHiddenBundleIDs = [filtered copy];
    } else {
        gHiddenBundleIDs = [NSSet set];
    }

    // Ingest any staged device passcode waiting from Settings.
    if ([[NSFileManager defaultManager] fileExistsAtPath:SVPasscodeStagingPath()]) {
        SVIngestStagedDevicePasscode();
    }

    SVReloadIconVisibility();
}

static void SVPerformRespring(void) {
    pid_t pid = 0;
    const char *sbreload = ROOT_PATH("/usr/bin/sbreload");
    if (access(sbreload, X_OK) == 0) {
        const char *args[] = {sbreload, NULL};
        posix_spawn(&pid, sbreload, NULL, NULL, (char *const *)args, environ);
    } else {
        const char *killall = ROOT_PATH("/usr/bin/killall");
        const char *args[] = {killall, "-9", "SpringBoard", NULL};
        posix_spawn(&pid, killall, NULL, NULL, (char *const *)args, environ);
    }
}

static void SVEnterSecretMode(void) {
    gPendingSecretUnlock = NO;
    gSecretModeActive = YES;
    SVPersistSecretModeStatus();
    SVReloadIconVisibility();
}

static void SVExitSecretMode(void) {
    BOOL changed = (gSecretModeActive || gPendingSecretUnlock);
    gPendingSecretUnlock = NO;
    gSecretModeActive = NO;
    if (changed) {
        SVTerminateHiddenAppsIfRunning();
        SVPersistSecretModeStatus();
        SVReloadIconVisibility();
    }
}

// ---------------------------------------------------------------------------
// Darwin Notification Callbacks
// ---------------------------------------------------------------------------

static void SVPrefsChangedCallback(CFNotificationCenterRef center, void *observer,
                                   CFStringRef name, const void *object, CFDictionaryRef userInfo) {
    SVLoadPreferences();
}

static void SVPasscodeStageCallback(CFNotificationCenterRef center, void *observer,
                                    CFStringRef name, const void *object, CFDictionaryRef userInfo) {
    SVIngestStagedDevicePasscode();
}

static void SVPasscodeClearCallback(CFNotificationCenterRef center, void *observer,
                                    CFStringRef name, const void *object, CFDictionaryRef userInfo) {
    SVClearDevicePasscode();
}

static void SVRespringCallback(CFNotificationCenterRef center, void *observer,
                               CFStringRef name, const void *object, CFDictionaryRef userInfo) {
    SVPerformRespring();
}

// ---------------------------------------------------------------------------
// Group 1: Passcode Interception & Lock State
// ---------------------------------------------------------------------------

%group SVAuthHooks

%hook SBFUserAuthenticationController

- (void)processAuthenticationRequest:(id)request responder:(id)responder {
    if (!gEnabled || gSubmittingAutoUnlock || !request) {
        %orig;
        return;
    }

    // Extract passcode if this is a passcode authentication request.
    NSString *entered = nil;
    if ([request respondsToSelector:@selector(passcode)]) {
        @try {
            id val = [request passcode];
            if ([val isKindOfClass:[NSString class]]) {
                entered = val;
            }
        } @catch (NSException *ignored) {}
    }

    if (entered.length > 0 && SVHasSecretPasscode() && SVVerifySecretPasscode(entered)) {
        // Matched the secret second passcode!
        NSInteger source = 0;
        if ([request respondsToSelector:@selector(source)]) {
            @try {
                source = [(SBFAuthenticationRequest *)request source];
            } @catch (NSException *ignored) {}
        }

        NSString *realPasscode = gAutoUnlock ? SVGetDevicePasscode() : nil;
        if (realPasscode.length > 0) {
            // Auto-Unlock mode: activate Secret Mode and transparently authenticate
            // with the device's real passcode stored in SpringBoard's Keychain.
            SVEnterSecretMode();

            id realRequest = nil;
            Class reqClass = objc_getClass("SBFAuthenticationRequest");
            if (reqClass) {
                if ([reqClass instancesRespondToSelector:@selector(initForPasscode:source:)]) {
                    realRequest = [(SBFAuthenticationRequest *)[reqClass alloc] initForPasscode:realPasscode source:source];
                } else if ([reqClass instancesRespondToSelector:@selector(initForPasscode:source:handler:)]) {
                    realRequest = [(SBFAuthenticationRequest *)[reqClass alloc] initForPasscode:realPasscode source:source handler:nil];
                }
            }

            if (realRequest) {
                gSubmittingAutoUnlock = YES;
                %orig(realRequest, responder);
                gSubmittingAutoUnlock = NO;
                return;
            }

            // Fallback via SBLockScreenManager if SBFAuthenticationRequest initializer changed.
            Class lsmClass = objc_getClass("SBLockScreenManager");
            if (lsmClass && [lsmClass respondsToSelector:@selector(sharedInstance)]) {
                id lsm = [lsmClass sharedInstance];
                if ([lsm respondsToSelector:@selector(attemptUnlockWithPasscode:finishUIUnlock:completion:)]) {
                    gSubmittingAutoUnlock = YES;
                    [lsm attemptUnlockWithPasscode:realPasscode finishUIUnlock:YES completion:nil];
                    gSubmittingAutoUnlock = NO;
                    return;
                }
            }
        }

        // Armed mode (no real passcode saved or Auto-Unlock turned off):
        // Do NOT forward the secret passcode to SEP (avoids failed-attempt lockout!).
        // Arm Secret Mode so the very next normal unlock (passcode/Face ID/Touch ID) reveals hidden apps.
        gPendingSecretUnlock = YES;
        AudioServicesPlaySystemSound(1519); // subtle light haptic tick

        SEL invalidSel = NSSelectorFromString(@"handleInvalidAuthenticationRequest:");
        if (responder && [responder respondsToSelector:invalidSel]) {
            ((void (*)(id, SEL, id))objc_msgSend)(responder, invalidSel, request);
            return;
        }
        SEL failedSel = NSSelectorFromString(@"handleFailedAuthenticationRequest:error:");
        if (responder && [responder respondsToSelector:failedSel]) {
            NSError *err = [NSError errorWithDomain:@"com.shadowvault.tweak" code:0 userInfo:nil];
            ((void (*)(id, SEL, id, id))objc_msgSend)(responder, failedSel, request, err);
            return;
        }
        return;
    }

    // Normal authentication request (real passcode or Face ID / Touch ID).
    %orig;
}

%end

%hook SBLockScreenManager

- (void)_setUILocked:(BOOL)locked {
    BOOL wasLocked = [self respondsToSelector:@selector(isUILocked)] ? [self isUILocked] : NO;
    %orig;

    if (locked) {
        if (gLockRelocksSecretMode) {
            SVExitSecretMode();
        }
    } else if (wasLocked) {
        // Just transitioned from locked -> unlocked.
        if (gPendingSecretUnlock) {
            SVEnterSecretMode();
        } else if (!gSecretModeActive) {
            // Ensure hidden apps stay hidden after a normal unlock.
            SVReloadIconVisibility();
        }
    }
}

%end

%end // SVAuthHooks

// ---------------------------------------------------------------------------
// Group 2: Home Screen & App Library Hiding (SBHIconModel is superclass of SBIconModel)
// ---------------------------------------------------------------------------

%group SVIconHidingHooks

%hook SBHIconModel

- (BOOL)isIconVisible:(id)icon {
    if (gEnabled && !gSecretModeActive) {
        NSString *bundleID = SVBundleIDFromIcon(icon);
        if (SVShouldHideBundleID(bundleID)) {
            return NO;
        }
    }
    return %orig;
}

%end

%end // SVIconHidingHooks

// ---------------------------------------------------------------------------
// Group 3: App Switcher Hiding
// ---------------------------------------------------------------------------

%group SVSwitcherHooks

%hook SBRecentAppLayouts

- (id)recents {
    id orig = %orig;
    if (!gEnabled || gSecretModeActive || !gHideFromAppSwitcher || gHiddenBundleIDs.count == 0) {
        return orig;
    }
    if (![orig isKindOfClass:[NSArray class]]) {
        return orig;
    }

    NSMutableArray *filtered = [NSMutableArray arrayWithCapacity:[(NSArray *)orig count]];
    for (id layout in (NSArray *)orig) {
        BOOL hideLayout = NO;
        if ([layout respondsToSelector:@selector(allItems)]) {
            NSArray *items = [(SBAppLayout *)layout allItems];
            for (id item in items) {
                if ([item respondsToSelector:@selector(bundleIdentifier)]) {
                    NSString *bid = [(SBDisplayItem *)item bundleIdentifier];
                    if (SVShouldHideBundleID(bid)) {
                        hideLayout = YES;
                        break;
                    }
                }
            }
        }
        if (!hideLayout) {
            [filtered addObject:layout];
        }
    }
    return [filtered copy];
}

%end

%end // SVSwitcherHooks

// ---------------------------------------------------------------------------
// Group 4: Block Launching Hidden Apps (Spotlight / Siri / URL Schemes)
// ---------------------------------------------------------------------------

%group SVLaunchBlockHooks

%hook SBUIController

- (void)activateApplication:(id)app fromIcon:(id)icon location:(long long)location activationSettings:(id)settings actions:(id)actions {
    if (gEnabled && !gSecretModeActive && gBlockAppLaunch && app) {
        if ([app respondsToSelector:@selector(bundleIdentifier)]) {
            NSString *bid = [(SBApplication *)app bundleIdentifier];
            if (SVShouldHideBundleID(bid)) {
                return;
            }
        }
    }
    %orig;
}

%end

%end // SVLaunchBlockHooks

// ---------------------------------------------------------------------------
// Group 5: Suppress Notifications for Hidden Apps
// ---------------------------------------------------------------------------

%group SVNotificationHooks

%hook NCNotificationDispatcher

- (void)postNotificationWithRequest:(id)request {
    if (gEnabled && !gSecretModeActive && gHideNotifications && request) {
        if ([request respondsToSelector:@selector(sectionIdentifier)]) {
            NSString *bid = [(NCNotificationRequest *)request sectionIdentifier];
            if (SVShouldHideBundleID(bid)) {
                return;
            }
        }
    }
    %orig;
}

%end

%end // SVNotificationHooks

// ---------------------------------------------------------------------------
// Constructor
// ---------------------------------------------------------------------------

%ctor {
    @autoreleasepool {
        // Initialize prefs and reset runtime secret state on SpringBoard launch/respring.
        gSecretModeActive = NO;
        gPendingSecretUnlock = NO;
        SVLoadPreferences();
        SVPersistSecretModeStatus();

        // Register Darwin notifications.
        CFNotificationCenterRef darwin = CFNotificationCenterGetDarwinNotifyCenter();
        CFNotificationCenterAddObserver(darwin, NULL, SVPrefsChangedCallback,
                                        CFSTR(kSVPrefsChangedNotif), NULL,
                                        CFNotificationSuspensionBehaviorDeliverImmediately);
        CFNotificationCenterAddObserver(darwin, NULL, SVPasscodeStageCallback,
                                        CFSTR(kSVPasscodeStageNotif), NULL,
                                        CFNotificationSuspensionBehaviorDeliverImmediately);
        CFNotificationCenterAddObserver(darwin, NULL, SVPasscodeClearCallback,
                                        CFSTR(kSVPasscodeClearNotif), NULL,
                                        CFNotificationSuspensionBehaviorDeliverImmediately);
        CFNotificationCenterAddObserver(darwin, NULL, SVRespringCallback,
                                        CFSTR(kSVRespringNotif), NULL,
                                        CFNotificationSuspensionBehaviorDeliverImmediately);

        // Initialize hook groups only if the target classes exist on this iOS version.
        if (objc_getClass("SBFUserAuthenticationController") && objc_getClass("SBLockScreenManager")) {
            %init(SVAuthHooks);
        }
        if (objc_getClass("SBHIconModel")) {
            %init(SVIconHidingHooks);
        }
        if (objc_getClass("SBRecentAppLayouts")) {
            %init(SVSwitcherHooks);
        }
        if (objc_getClass("SBUIController")) {
            %init(SVLaunchBlockHooks);
        }
        if (objc_getClass("NCNotificationDispatcher")) {
            %init(SVNotificationHooks);
        }
    }
}
