#import "SVAppPickerController.h"
#import "../SVShared.h"
#import <objc/message.h>

@interface UIImage (SVPrivateIcon)
+ (UIImage *)_applicationIconImageForBundleIdentifier:(NSString *)bundleIdentifier format:(int)format scale:(CGFloat)scale;
@end

@interface SVAppEntry : NSObject
@property (nonatomic, copy) NSString *bundleID;
@property (nonatomic, copy) NSString *displayName;
@property (nonatomic, assign) BOOL isSystemApp;
@end

@implementation SVAppEntry
@end

@interface SVAppPickerController () <UISearchResultsUpdating>
@property (nonatomic, strong) NSArray<SVAppEntry *> *allApps;
@property (nonatomic, strong) NSArray<SVAppEntry *> *filteredApps;
@property (nonatomic, strong) NSMutableSet<NSString *> *selectedBundleIDs;
@property (nonatomic, strong) UISearchController *searchController;
@end

@implementation SVAppPickerController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemAdd
                                                                                           target:self
                                                                                           action:@selector(addManualBundleID)];

    self.searchController = [[UISearchController alloc] initWithSearchResultsController:nil];
    self.searchController.searchResultsUpdater = self;
    self.searchController.obscuresBackgroundDuringPresentation = NO;
    self.searchController.searchBar.placeholder = @"App oder Bundle-ID suchen";
    self.navigationItem.searchController = self.searchController;
    self.navigationItem.hidesSearchBarWhenScrolling = NO;
    self.definesPresentationContext = YES;

    [self loadSelections];
    [self loadInstalledApps];
    [self updateTitle];
}

- (void)loadSelections {
    NSDictionary *prefs = SVLoadPrefs();
    NSArray *apps = prefs[kSVKeyHiddenApps];
    self.selectedBundleIDs = [NSMutableSet set];
    if ([apps isKindOfClass:[NSArray class]]) {
        for (id item in apps) {
            if ([item isKindOfClass:[NSString class]] && ((NSString *)item).length > 0) {
                [self.selectedBundleIDs addObject:item];
            }
        }
    }
}

- (void)saveSelections {
    NSMutableDictionary *prefs = SVLoadPrefs();
    NSArray *sorted = [[self.selectedBundleIDs allObjects] sortedArrayUsingSelector:@selector(localizedCaseInsensitiveCompare:)];
    prefs[kSVKeyHiddenApps] = sorted;
    SVSavePrefs(prefs);
    [self updateTitle];
}

- (void)updateTitle {
    self.title = [NSString stringWithFormat:@"Apps (%lu)", (unsigned long)self.selectedBundleIDs.count];
}

- (void)loadInstalledApps {
    NSMutableDictionary<NSString *, SVAppEntry *> *byID = [NSMutableDictionary dictionary];

    @try {
        Class wsClass = NSClassFromString(@"LSApplicationWorkspace");
        SEL defaultSel = NSSelectorFromString(@"defaultWorkspace");
        if (wsClass && [wsClass respondsToSelector:defaultSel]) {
            id ws = ((id (*)(id, SEL))objc_msgSend)(wsClass, defaultSel);
            NSArray *proxies = nil;
            SEL allInstalledSel = NSSelectorFromString(@"allInstalledApplications");
            SEL allAppsSel = NSSelectorFromString(@"allApplications");
            if (ws && [ws respondsToSelector:allInstalledSel]) {
                proxies = ((id (*)(id, SEL))objc_msgSend)(ws, allInstalledSel);
            } else if (ws && [ws respondsToSelector:allAppsSel]) {
                proxies = ((id (*)(id, SEL))objc_msgSend)(ws, allAppsSel);
            }

            SEL bidSel = NSSelectorFromString(@"applicationIdentifier");
            SEL nameSel = NSSelectorFromString(@"localizedName");
            SEL typeSel = NSSelectorFromString(@"applicationType");
            SEL tagsSel = NSSelectorFromString(@"appTags");

            for (id proxy in proxies) {
                if (![proxy respondsToSelector:bidSel]) continue;
                NSString *bid = ((id (*)(id, SEL))objc_msgSend)(proxy, bidSel);
                if (![bid isKindOfClass:[NSString class]] || bid.length == 0) continue;

                // Protect critical apps from being hidden.
                if ([bid isEqualToString:@"com.apple.Preferences"] ||
                    [bid isEqualToString:@"com.apple.springboard"]) {
                    continue;
                }

                // Skip internal hidden system apps (unless already selected).
                if (![self.selectedBundleIDs containsObject:bid] && [proxy respondsToSelector:tagsSel]) {
                    id tags = ((id (*)(id, SEL))objc_msgSend)(proxy, tagsSel);
                    if ([tags isKindOfClass:[NSArray class]] && [(NSArray *)tags containsObject:@"hidden"]) {
                        continue;
                    }
                }

                NSString *name = nil;
                if ([proxy respondsToSelector:nameSel]) {
                    name = ((id (*)(id, SEL))objc_msgSend)(proxy, nameSel);
                }
                if (name.length == 0) name = bid;

                NSString *type = nil;
                if ([proxy respondsToSelector:typeSel]) {
                    type = ((id (*)(id, SEL))objc_msgSend)(proxy, typeSel);
                }

                SVAppEntry *entry = [[SVAppEntry alloc] init];
                entry.bundleID = bid;
                entry.displayName = name;
                entry.isSystemApp = [type isKindOfClass:[NSString class]] && [type isEqualToString:@"System"];
                byID[bid] = entry;
            }
        }
    } @catch (NSException *ignored) {}

    // Ensure manually added bundle IDs also show up in the list.
    for (NSString *bid in self.selectedBundleIDs) {
        if (!byID[bid]) {
            SVAppEntry *entry = [[SVAppEntry alloc] init];
            entry.bundleID = bid;
            entry.displayName = bid;
            entry.isSystemApp = NO;
            byID[bid] = entry;
        }
    }

    NSArray *sorted = [[byID allValues] sortedArrayUsingComparator:^NSComparisonResult(SVAppEntry *a, SVAppEntry *b) {
        BOOL aSel = [self.selectedBundleIDs containsObject:a.bundleID];
        BOOL bSel = [self.selectedBundleIDs containsObject:b.bundleID];
        if (aSel != bSel) return aSel ? NSOrderedAscending : NSOrderedDescending;
        return [a.displayName localizedCaseInsensitiveCompare:b.displayName];
    }];

    self.allApps = sorted;
    self.filteredApps = sorted;
    [self.tableView reloadData];
}

- (void)addManualBundleID {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Bundle-ID hinzufügen"
                                                                   message:@"z. B. com.example.app"
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.placeholder = @"com.beispiel.app";
        tf.autocapitalizationType = UITextAutocapitalizationTypeNone;
        tf.autocorrectionType = UITextAutocorrectionTypeNo;
    }];
    [alert addAction:[UIAlertAction actionWithTitle:@"Abbrechen" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"Hinzufügen" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        NSString *bid = [alert.textFields[0].text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (bid.length == 0) return;
        if ([bid isEqualToString:@"com.apple.Preferences"] || [bid isEqualToString:@"com.apple.springboard"]) {
            return;
        }
        [self.selectedBundleIDs addObject:bid];
        [self saveSelections];
        [self loadInstalledApps];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

#pragma mark - Search

- (void)updateSearchResultsForSearchController:(UISearchController *)searchController {
    NSString *query = [searchController.searchBar.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (query.length == 0) {
        self.filteredApps = self.allApps;
    } else {
        NSPredicate *pred = [NSPredicate predicateWithBlock:^BOOL(SVAppEntry *entry, NSDictionary *bindings) {
            return ([entry.displayName rangeOfString:query options:NSCaseInsensitiveSearch].location != NSNotFound ||
                    [entry.bundleID rangeOfString:query options:NSCaseInsensitiveSearch].location != NSNotFound);
        }];
        self.filteredApps = [self.allApps filteredArrayUsingPredicate:pred];
    }
    [self.tableView reloadData];
}

#pragma mark - Table View

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return self.filteredApps.count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    static NSString *reuseID = @"SVAppCell";
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:reuseID];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:reuseID];
    }

    SVAppEntry *entry = self.filteredApps[indexPath.row];
    cell.textLabel.text = entry.displayName;
    cell.detailTextLabel.text = entry.bundleID;
    cell.detailTextLabel.textColor = [UIColor secondaryLabelColor];

    BOOL selected = [self.selectedBundleIDs containsObject:entry.bundleID];
    cell.accessoryType = selected ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;

    UIImage *icon = nil;
    if ([UIImage respondsToSelector:@selector(_applicationIconImageForBundleIdentifier:format:scale:)]) {
        @try {
            icon = [UIImage _applicationIconImageForBundleIdentifier:entry.bundleID format:0 scale:[UIScreen mainScreen].scale];
        } @catch (NSException *ignored) {}
    }
    if (!icon) {
        icon = [UIImage systemImageNamed:@"app.fill"];
        cell.imageView.tintColor = [UIColor systemBlueColor];
    }
    cell.imageView.image = icon;
    cell.imageView.layer.cornerRadius = 7;
    cell.imageView.layer.masksToBounds = YES;

    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    SVAppEntry *entry = self.filteredApps[indexPath.row];
    if ([self.selectedBundleIDs containsObject:entry.bundleID]) {
        [self.selectedBundleIDs removeObject:entry.bundleID];
    } else {
        [self.selectedBundleIDs addObject:entry.bundleID];
    }
    [self saveSelections];
    [tableView reloadRowsAtIndexPaths:@[indexPath] withRowAnimation:UITableViewRowAnimationNone];
}

@end
