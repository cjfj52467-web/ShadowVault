#import "SVShared.h"
#import <CommonCrypto/CommonDigest.h>
#import <Security/Security.h>
#import <notify.h>
#import <sys/stat.h>

NSString *SVPrefsPlistPath(void) {
    return ROOT_PATH_NS(@"/var/mobile/Library/Preferences/com.shadowvault.prefs.plist");
}

NSString *SVPasscodeStagingPath(void) {
    return ROOT_PATH_NS(@"/var/mobile/Library/Preferences/.com.shadowvault.stage");
}

NSMutableDictionary *SVLoadPrefs(void) {
    NSString *path = SVPrefsPlistPath();
    NSDictionary *dict = [NSDictionary dictionaryWithContentsOfFile:path];
    if ([dict isKindOfClass:[NSDictionary class]]) {
        return [dict mutableCopy];
    }
    return [NSMutableDictionary dictionary];
}

BOOL SVSavePrefs(NSDictionary *prefs) {
    if (!prefs) return NO;
    NSString *path = SVPrefsPlistPath();
    NSString *dir = [path stringByDeletingLastPathComponent];
    NSFileManager *fm = [NSFileManager defaultManager];
    if (![fm fileExistsAtPath:dir]) {
        [fm createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    }
    BOOL ok = [prefs writeToFile:path atomically:YES];
    if (ok) {
        SVPostPrefsChanged();
    }
    return ok;
}

void SVPostPrefsChanged(void) {
    notify_post(kSVPrefsChangedNotif);
}

void SVPostRespringRequest(void) {
    notify_post(kSVRespringNotif);
}

NSString *SVGenerateSalt(void) {
    uint8_t bytes[16];
    int status = SecRandomCopyBytes(kSecRandomDefault, sizeof(bytes), bytes);
    if (status != errSecSuccess) {
        arc4random_buf(bytes, sizeof(bytes));
    }
    NSMutableString *hex = [NSMutableString stringWithCapacity:sizeof(bytes) * 2];
    for (size_t i = 0; i < sizeof(bytes); i++) {
        [hex appendFormat:@"%02x", bytes[i]];
    }
    return [hex copy];
}

NSString *SVHashPasscode(NSString *passcode, NSString *salt) {
    if (!passcode || !salt) return @"";
    NSString *combined = [NSString stringWithFormat:@"%@:%@", salt, passcode];
    NSData *data = [combined dataUsingEncoding:NSUTF8StringEncoding];
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(data.bytes, (CC_LONG)data.length, digest);

    NSMutableString *hex = [NSMutableString stringWithCapacity:CC_SHA256_DIGEST_LENGTH * 2];
    for (int i = 0; i < CC_SHA256_DIGEST_LENGTH; i++) {
        [hex appendFormat:@"%02x", digest[i]];
    }
    return [hex copy];
}

BOOL SVConstantTimeEqual(NSString *a, NSString *b) {
    if (!a || !b) return NO;
    NSData *da = [a dataUsingEncoding:NSUTF8StringEncoding];
    NSData *db = [b dataUsingEncoding:NSUTF8StringEncoding];
    if (da.length != db.length || da.length == 0) return NO;
    const uint8_t *ba = (const uint8_t *)da.bytes;
    const uint8_t *bb = (const uint8_t *)db.bytes;
    uint8_t diff = 0;
    for (NSUInteger i = 0; i < da.length; i++) {
        diff |= (ba[i] ^ bb[i]);
    }
    return (diff == 0);
}

BOOL SVSetSecretPasscode(NSString *passcode) {
    if (passcode.length == 0) return NO;
    NSString *salt = SVGenerateSalt();
    NSString *hash = SVHashPasscode(passcode, salt);
    NSMutableDictionary *prefs = SVLoadPrefs();
    prefs[kSVKeySecretSalt] = salt;
    prefs[kSVKeySecretHash] = hash;
    return SVSavePrefs(prefs);
}

BOOL SVClearSecretPasscode(void) {
    NSMutableDictionary *prefs = SVLoadPrefs();
    [prefs removeObjectForKey:kSVKeySecretSalt];
    [prefs removeObjectForKey:kSVKeySecretHash];
    return SVSavePrefs(prefs);
}

BOOL SVHasSecretPasscode(void) {
    NSDictionary *prefs = SVLoadPrefs();
    NSString *salt = prefs[kSVKeySecretSalt];
    NSString *hash = prefs[kSVKeySecretHash];
    return (salt.length > 0 && hash.length > 0);
}

BOOL SVVerifySecretPasscode(NSString *candidate) {
    if (candidate.length == 0) return NO;
    NSDictionary *prefs = SVLoadPrefs();
    NSString *salt = prefs[kSVKeySecretSalt];
    NSString *storedHash = prefs[kSVKeySecretHash];
    if (salt.length == 0 || storedHash.length == 0) return NO;
    NSString *candidateHash = SVHashPasscode(candidate, salt);
    return SVConstantTimeEqual(candidateHash, storedHash);
}

static NSMutableDictionary *SVBaseKeychainQuery(void) {
    return [@{
        (__bridge id)kSecClass: (__bridge id)kSecClassGenericPassword,
        (__bridge id)kSecAttrService: kSVKeychainService,
        (__bridge id)kSecAttrAccount: kSVKeychainAccountPass,
    } mutableCopy];
}

static void SVSecureWipeFile(NSString *path) {
    NSFileManager *fm = [NSFileManager defaultManager];
    if (![fm fileExistsAtPath:path]) return;
    NSDictionary *attrs = [fm attributesOfItemAtPath:path error:nil];
    NSUInteger size = (NSUInteger)[attrs[NSFileSize] unsignedLongLongValue];
    if (size > 0) {
        NSMutableData *zeros = [NSMutableData dataWithLength:size];
        [zeros writeToFile:path atomically:NO];
    }
    [fm removeItemAtPath:path error:nil];
}

static BOOL SVStoreDevicePasscodeInKeychain(NSString *passcode) {
    if (passcode.length == 0) return NO;
    NSData *data = [passcode dataUsingEncoding:NSUTF8StringEncoding];
    if (!data) return NO;

    NSMutableDictionary *query = SVBaseKeychainQuery();
    SecItemDelete((__bridge CFDictionaryRef)query);

    query[(__bridge id)kSecValueData] = data;
    query[(__bridge id)kSecAttrAccessible] = (__bridge id)kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly;

    OSStatus status = SecItemAdd((__bridge CFDictionaryRef)query, NULL);
    return (status == errSecSuccess);
}

BOOL SVStageDevicePasscodeForKeychain(NSString *passcode) {
    if (passcode.length == 0) return NO;
    NSString *path = SVPasscodeStagingPath();
    NSData *data = [passcode dataUsingEncoding:NSUTF8StringEncoding];
    if (!data) return NO;

    NSDictionary *attrs = @{
        NSFilePosixPermissions: @(0600),
        NSFileProtectionKey: NSFileProtectionCompleteUntilFirstUserAuthentication,
    };
    BOOL ok = [[NSFileManager defaultManager] createFileAtPath:path contents:data attributes:attrs];
    if (!ok) {
        ok = [data writeToFile:path atomically:YES];
        if (ok) {
            chmod(path.fileSystemRepresentation, 0600);
        }
    }
    if (ok) {
        // Optimistically update UI flag; SpringBoard confirms on ingest.
        NSMutableDictionary *prefs = SVLoadPrefs();
        prefs[kSVKeyHasDevicePasscode] = @YES;
        SVSavePrefs(prefs);
        notify_post(kSVPasscodeStageNotif);
    }
    return ok;
}

void SVRequestClearDevicePasscode(void) {
    SVSecureWipeFile(SVPasscodeStagingPath());
    NSMutableDictionary *prefs = SVLoadPrefs();
    prefs[kSVKeyHasDevicePasscode] = @NO;
    SVSavePrefs(prefs);
    notify_post(kSVPasscodeClearNotif);
}

BOOL SVIngestStagedDevicePasscode(void) {
    NSString *path = SVPasscodeStagingPath();
    NSData *data = [NSData dataWithContentsOfFile:path];
    if (!data || data.length == 0) {
        return NO;
    }
    NSString *passcode = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    BOOL stored = (passcode.length > 0) ? SVStoreDevicePasscodeInKeychain(passcode) : NO;
    SVSecureWipeFile(path);

    NSMutableDictionary *prefs = SVLoadPrefs();
    prefs[kSVKeyHasDevicePasscode] = @(stored);
    [prefs writeToFile:SVPrefsPlistPath() atomically:YES];
    notify_post(kSVStatusChangedNotif);
    return stored;
}

NSString * _Nullable SVGetDevicePasscode(void) {
    NSMutableDictionary *query = SVBaseKeychainQuery();
    query[(__bridge id)kSecReturnData] = @YES;
    query[(__bridge id)kSecMatchLimit] = (__bridge id)kSecMatchLimitOne;

    CFTypeRef result = NULL;
    OSStatus status = SecItemCopyMatching((__bridge CFDictionaryRef)query, &result);
    if (status != errSecSuccess || !result) {
        return nil;
    }
    NSData *data = (__bridge_transfer NSData *)result;
    return [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
}

BOOL SVClearDevicePasscode(void) {
    SVSecureWipeFile(SVPasscodeStagingPath());
    NSMutableDictionary *query = SVBaseKeychainQuery();
    OSStatus status = SecItemDelete((__bridge CFDictionaryRef)query);
    NSMutableDictionary *prefs = SVLoadPrefs();
    prefs[kSVKeyHasDevicePasscode] = @NO;
    [prefs writeToFile:SVPrefsPlistPath() atomically:YES];
    notify_post(kSVStatusChangedNotif);
    return (status == errSecSuccess || status == errSecItemNotFound);
}

BOOL SVHasDevicePasscodeFlag(void) {
    NSDictionary *prefs = SVLoadPrefs();
    return [prefs[kSVKeyHasDevicePasscode] boolValue];
}
