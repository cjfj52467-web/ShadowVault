#ifndef SV_SHARED_H
#define SV_SHARED_H

#import <Foundation/Foundation.h>

#if __has_include(<rootless.h>)
#import <rootless.h>
#else
#ifndef ROOT_PATH_NS
#define ROOT_PATH_NS(path) (@"/var/jb" path)
#endif
#ifndef ROOT_PATH
#define ROOT_PATH(path) ("/var/jb" path)
#endif
#endif

// Preferences & Darwin notifications
#define kSVPrefsDomain           @"com.shadowvault.prefs"
#define kSVPrefsChangedNotif     "com.shadowvault.prefs.changed"
#define kSVPasscodeStageNotif    "com.shadowvault.passcode.stage"
#define kSVPasscodeClearNotif    "com.shadowvault.passcode.clear"
#define kSVRespringNotif         "com.shadowvault.respring"
#define kSVStatusChangedNotif    "com.shadowvault.status.changed"

// Keys inside preferences plist
#define kSVKeyEnabled            @"enabled"
#define kSVKeyAutoUnlock         @"autoUnlock"
#define kSVKeyHideSwitcher       @"hideFromAppSwitcher"
#define kSVKeyBlockLaunch        @"blockAppLaunch"
#define kSVKeyHideNotifications  @"hideNotifications"
#define kSVKeyLockRelocks        @"lockRelocksSecretMode"
#define kSVKeyHiddenApps         @"hiddenApps"
#define kSVKeySecretHash         @"secretPasscodeHash"
#define kSVKeySecretSalt         @"secretPasscodeSalt"
#define kSVKeyHasDevicePasscode  @"hasDevicePasscode"
#define kSVKeySecretActiveFlag   @"secretModeActive"

// Keychain constants (owned by SpringBoard process)
#define kSVKeychainService       @"com.shadowvault.tweak"
#define kSVKeychainAccountPass   @"devicePasscode"

NS_ASSUME_NONNULL_BEGIN

#ifdef __cplusplus
extern "C" {
#endif

/// Rootless-aware path to the preferences plist.
NSString *SVPrefsPlistPath(void);

/// Rootless-aware path to the ephemeral staging file used only to hand a new
/// device passcode from Preferences -> SpringBoard's Keychain (wiped immediately).
NSString *SVPasscodeStagingPath(void);

/// Reads the current preferences dictionary from disk.
NSMutableDictionary *SVLoadPrefs(void);

/// Persists preferences dictionary atomically to disk and posts Darwin reload notification.
BOOL SVSavePrefs(NSDictionary *prefs);

/// Posts the Darwin notification telling SpringBoard to reload preferences.
void SVPostPrefsChanged(void);

/// Posts the Darwin notification telling SpringBoard to respring.
void SVPostRespringRequest(void);

/// Returns a random hex salt string (16 random bytes = 32 hex chars).
NSString *SVGenerateSalt(void);

/// Computes SHA-256 hex digest of "<salt>:<passcode>".
NSString *SVHashPasscode(NSString *passcode, NSString *salt);

/// Constant-time string comparison to avoid timing leaks on passcode checks.
BOOL SVConstantTimeEqual(NSString *a, NSString *b);

/// Saves the salted SHA-256 hash of the secret passcode (never stores plaintext).
BOOL SVSetSecretPasscode(NSString *passcode);

/// Removes the stored secret passcode hash and salt.
BOOL SVClearSecretPasscode(void);

/// Returns YES if a secret passcode has been configured.
BOOL SVHasSecretPasscode(void);

/// Verifies an entered passcode against the stored salted SHA-256 hash.
BOOL SVVerifySecretPasscode(NSString *candidate);

/// Called from Preferences: writes the passcode to the ephemeral 0600 staging file
/// and notifies SpringBoard to ingest it into SpringBoard's Keychain and wipe the file.
BOOL SVStageDevicePasscodeForKeychain(NSString *passcode);

/// Called from Preferences: asks SpringBoard to remove the Keychain passcode entry.
void SVRequestClearDevicePasscode(void);

/// Called by SpringBoard: reads and securely wipes the staging file, storing the
/// passcode inside SpringBoard's Keychain.
BOOL SVIngestStagedDevicePasscode(void);

/// SpringBoard-only: reads the saved real device passcode from Keychain.
NSString * _Nullable SVGetDevicePasscode(void);

/// SpringBoard-only: deletes the saved real device passcode from Keychain.
BOOL SVClearDevicePasscode(void);

/// Safe for both Preferences and SpringBoard: checks whether a device passcode is stored.
BOOL SVHasDevicePasscodeFlag(void);

#ifdef __cplusplus
}
#endif

NS_ASSUME_NONNULL_END

#endif /* SV_SHARED_H */
