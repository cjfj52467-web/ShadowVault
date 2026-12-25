#import "SVRootListController.h"
#import "SVAppPickerController.h"
#import "../SVShared.h"
#import <Preferences/PSSpecifier.h>
#import <notify.h>

@interface SVRootListController ()
@property (nonatomic, strong) UILabel *headerSubtitleLabel;
@property (nonatomic, assign) int statusNotifyToken;
@end

@implementation SVRootListController

- (NSArray *)specifiers {
    if (!_specifiers) {
        _specifiers = [self loadSpecifiersFromPlistName:@"Root" target:self];
    }
    return _specifiers;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    [self setupHeaderView];

    __weak typeof(self) weakSelf = self;
    notify_register_dispatch(kSVStatusChangedNotif, &_statusNotifyToken, dispatch_get_main_queue(), ^(int token) {
        [weakSelf updateHeaderSubtitle];
    });
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self updateHeaderSubtitle];
    [self reloadSpecifierID:@"SV_APP_PICKER_CELL" animated:NO];
}

- (void)dealloc {
    if (_statusNotifyToken > 0) {
        notify_cancel(_statusNotifyToken);
    }
}

- (void)setupHeaderView {
    UIView *header = [[UIView alloc] initWithFrame:CGRectMake(0, 0, self.table.bounds.size.width, 130)];
    header.backgroundColor = [UIColor clearColor];

    UIView *card = [[UIView alloc] init];
    card.translatesAutoresizingMaskIntoConstraints = NO;
    card.layer.cornerRadius = 16;
    card.layer.masksToBounds = YES;
    card.backgroundColor = [UIColor colorWithRed:0.10 green:0.12 blue:0.20 alpha:1.0];
    [header addSubview:card];

    UIImageView *iconView = [[UIImageView alloc] init];
    iconView.translatesAutoresizingMaskIntoConstraints = NO;
    if (@available(iOS 13.0, *)) {
        UIImageSymbolConfiguration *cfg = [UIImageSymbolConfiguration configurationWithPointSize:36 weight:UIImageSymbolWeightSemibold];
        iconView.image = [UIImage systemImageNamed:@"lock.shield.fill" withConfiguration:cfg];
    }
    iconView.tintColor = [UIColor colorWithRed:0.38 green:0.65 blue:1.0 alpha:1.0];
    [card addSubview:iconView];

    UILabel *titleLabel = [[UILabel alloc] init];
    titleLabel.translatesAutoresizingMaskIntoConstraints = NO;
    titleLabel.text = @"ShadowVault";
    titleLabel.textColor = [UIColor whiteColor];
    titleLabel.font = [UIFont systemFontOfSize:24 weight:UIFontWeightBold];
    [card addSubview:titleLabel];

    self.headerSubtitleLabel = [[UILabel alloc] init];
    self.headerSubtitleLabel.translatesAutoresizingMaskIntoConstraints = NO;
    self.headerSubtitleLabel.textColor = [UIColor colorWithWhite:1.0 alpha:0.78];
    self.headerSubtitleLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightMedium];
    self.headerSubtitleLabel.numberOfLines = 2;
    [card addSubview:self.headerSubtitleLabel];

    [NSLayoutConstraint activateConstraints:@[
        [card.leadingAnchor constraintEqualToAnchor:header.leadingAnchor constant:16],
        [card.trailingAnchor constraintEqualToAnchor:header.trailingAnchor constant:-16],
        [card.topAnchor constraintEqualToAnchor:header.topAnchor constant:14],
        [card.bottomAnchor constraintEqualToAnchor:header.bottomAnchor constant:-10],

        [iconView.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:18],
        [iconView.centerYAnchor constraintEqualToAnchor:card.centerYAnchor],
        [iconView.widthAnchor constraintEqualToConstant:44],
        [iconView.heightAnchor constraintEqualToConstant:44],

        [titleLabel.leadingAnchor constraintEqualToAnchor:iconView.trailingAnchor constant:14],
        [titleLabel.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-16],
        [titleLabel.topAnchor constraintEqualToAnchor:card.topAnchor constant:26],

        [self.headerSubtitleLabel.leadingAnchor constraintEqualToAnchor:titleLabel.leadingAnchor],
        [self.headerSubtitleLabel.trailingAnchor constraintEqualToAnchor:titleLabel.trailingAnchor],
        [self.headerSubtitleLabel.topAnchor constraintEqualToAnchor:titleLabel.bottomAnchor constant:4],
    ]];

    self.table.tableHeaderView = header;
    [self updateHeaderSubtitle];
}

- (void)updateHeaderSubtitle {
    NSDictionary *prefs = SVLoadPrefs();
    BOOL hasSecret = SVHasSecretPasscode();
    NSArray *apps = prefs[kSVKeyHiddenApps];
    NSUInteger count = [apps isKindOfClass:[NSArray class]] ? apps.count : 0;
    BOOL hasDevicePass = [prefs[kSVKeyHasDevicePasscode] boolValue];

    NSString *secretText = hasSecret ? @"Zweitpasswort aktiv" : @"Kein Zweitpasswort gesetzt";
    NSString *unlockText = hasDevicePass ? @"Auto-Unlock bereit" : @"Scharfschalt-Modus";
    self.headerSubtitleLabel.text = [NSString stringWithFormat:@"%@ • %@\n%lu versteckte %@",
                                     secretText, unlockText,
                                     (unsigned long)count,
                                     (count == 1 ? @"App" : @"Apps")];
}

#pragma mark - Custom Preferences Storage (Rootless-safe)

- (id)readPreferenceValue:(PSSpecifier *)specifier {
    NSDictionary *prefs = SVLoadPrefs();
    NSString *key = [specifier propertyForKey:@"key"];
    if (!key) return [specifier propertyForKey:@"default"];
    id value = prefs[key];
    return value ?: [specifier propertyForKey:@"default"];
}

- (void)setPreferenceValue:(id)value specifier:(PSSpecifier *)specifier {
    NSString *key = [specifier propertyForKey:@"key"];
    if (!key) return;
    NSMutableDictionary *prefs = SVLoadPrefs();
    if (value) {
        prefs[key] = value;
    } else {
        [prefs removeObjectForKey:key];
    }
    SVSavePrefs(prefs);
    [self updateHeaderSubtitle];
}

#pragma mark - Passcode Actions

- (void)setSecretPasscode {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Zweitpasswort festlegen"
                                                                   message:@"Gib ein geheimes Zweitpasswort ein, das die versteckten Apps freischaltet. Es wird ausschließlich als gesalzener SHA-256-Hash gespeichert."
                                                            preferredStyle:UIAlertControllerStyleAlert];

    [alert addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.placeholder = @"Neues Zweitpasswort";
        tf.secureTextEntry = YES;
        tf.keyboardType = UIKeyboardTypeNumberPad;
    }];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.placeholder = @"Zweitpasswort wiederholen";
        tf.secureTextEntry = YES;
        tf.keyboardType = UIKeyboardTypeNumberPad;
    }];

    [alert addAction:[UIAlertAction actionWithTitle:@"Abbrechen" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"Speichern" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        NSString *p1 = alert.textFields[0].text ?: @"";
        NSString *p2 = alert.textFields[1].text ?: @"";

        if (p1.length == 0) {
            [self showAlertWithTitle:@"Ungültig" message:@"Das Zweitpasswort darf nicht leer sein."];
            return;
        }
        if (![p1 isEqualToString:p2]) {
            [self showAlertWithTitle:@"Stimmt nicht überein" message:@"Die beiden Eingaben sind unterschiedlich."];
            return;
        }
        if (SVSetSecretPasscode(p1)) {
            [self updateHeaderSubtitle];
            [self showAlertWithTitle:@"Gespeichert" message:@"Dein geheimes Zweitpasswort wurde sicher gehasht und gespeichert."];
        } else {
            [self showAlertWithTitle:@"Fehler" message:@"Das Zweitpasswort konnte nicht gespeichert werden."];
        }
    }]];

    [self presentViewController:alert animated:YES completion:nil];
}

- (void)clearSecretPasscode {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Zweitpasswort löschen?"
                                                                   message:@"Ohne Zweitpasswort können versteckte Apps nur durch Deaktivieren des Tweaks wieder eingeblendet werden."
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"Abbrechen" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"Löschen" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
        SVClearSecretPasscode();
        [self updateHeaderSubtitle];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)setDevicePasscode {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Geräte-Code für Auto-Unlock"
                                                                   message:@"Optional: Wenn du deinen echten Geräte-Code speicherst, entsperrt dein Zweitpasswort das iPhone direkt in den Geheim-Modus. Der Code wird in SpringBoards iOS-Keychain gespeichert (nicht in der Einstellungsdatei)."
                                                            preferredStyle:UIAlertControllerStyleAlert];

    [alert addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.placeholder = @"Echter Geräte-Code";
        tf.secureTextEntry = YES;
        tf.keyboardType = UIKeyboardTypeNumberPad;
    }];

    [alert addAction:[UIAlertAction actionWithTitle:@"Abbrechen" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"Speichern" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        NSString *code = alert.textFields[0].text ?: @"";
        if (code.length == 0) {
            [self showAlertWithTitle:@"Ungültig" message:@"Bitte gib deinen echten Geräte-Code ein."];
            return;
        }
        if (SVStageDevicePasscodeForKeychain(code)) {
            [self updateHeaderSubtitle];
            [self showAlertWithTitle:@"Hinterlegt" message:@"Der Geräte-Code wurde an die SpringBoard-Keychain übergeben."];
        } else {
            [self showAlertWithTitle:@"Fehler" message:@"Der Geräte-Code konnte nicht gespeichert werden."];
        }
    }]];

    [self presentViewController:alert animated:YES completion:nil];
}

- (void)clearDevicePasscode {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Geräte-Code löschen?"
                                                                   message:@"Nach dem Löschen nutzt ShadowVault den Scharfschalt-Modus (Zweitpasswort eingeben, danach normal entsperren)."
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"Abbrechen" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"Löschen" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
        SVRequestClearDevicePasscode();
        [self updateHeaderSubtitle];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

#pragma mark - App Picker & Status

- (void)openAppPicker {
    SVAppPickerController *picker = [[SVAppPickerController alloc] initWithStyle:UITableViewStyleInsetGrouped];
    [self.navigationController pushViewController:picker animated:YES];
}

- (void)showStatus {
    NSDictionary *prefs = SVLoadPrefs();
    BOOL enabled = prefs[kSVKeyEnabled] ? [prefs[kSVKeyEnabled] boolValue] : YES;
    BOOL secretSet = SVHasSecretPasscode();
    BOOL autoUnlock = prefs[kSVKeyAutoUnlock] ? [prefs[kSVKeyAutoUnlock] boolValue] : YES;
    BOOL hasDevicePass = [prefs[kSVKeyHasDevicePasscode] boolValue];
    BOOL activeNow = [prefs[kSVKeySecretActiveFlag] boolValue];
    NSArray *apps = prefs[kSVKeyHiddenApps];
    NSUInteger count = [apps isKindOfClass:[NSArray class]] ? apps.count : 0;

    NSString *modeLine = (autoUnlock && hasDevicePass)
        ? @"Auto-Unlock (direkt entsperren)"
        : @"Scharfschalt-Modus (danach normal entsperren)";

    NSString *msg = [NSString stringWithFormat:
                     @"Tweak: %@\n"
                     @"Zweitpasswort: %@\n"
                     @"Geräte-Code (Keychain): %@\n"
                     @"Entsperr-Modus: %@\n"
                     @"Versteckte Apps: %lu\n"
                     @"Aktueller Zustand: %@",
                     enabled ? @"Aktiv" : @"Deaktiviert",
                     secretSet ? @"Gesetzt (SHA-256)" : @"Nicht gesetzt",
                     hasDevicePass ? @"Gespeichert" : @"Nicht gespeichert",
                     modeLine,
                     (unsigned long)count,
                     activeNow ? @"Geheim-Modus" : @"Normal-Modus"];

    [self showAlertWithTitle:@"ShadowVault Status" message:msg];
}

- (void)respring {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Respring durchführen?"
                                                                   message:@"SpringBoard wird neu gestartet, um alle Änderungen sauber zu übernehmen."
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"Abbrechen" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"Respring" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
        SVPostRespringRequest();
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)showAlertWithTitle:(NSString *)title message:(NSString *)message {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:title
                                                                   message:message
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

@end
