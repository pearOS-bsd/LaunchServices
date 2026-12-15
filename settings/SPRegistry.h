/* The panes of System Settings: which extensions are installed, what they declare, and which pane an
 * x-apple.systempreferences: URL means.  No UI.  Evidence: docs/development/SYSTEM-SETTINGS.md.
 * Our own code (BSD-2-Clause). */
#import <Foundation/Foundation.h>

extern NSString * const SPExtensionPointSettingsUI;     /* com.apple.Settings.extension.ui */

@interface SPPane : NSObject
@property (nonatomic, copy) NSString *identifier;       /* CFBundleIdentifier of the .appex */
@property (nonatomic, copy) NSString *path;
@property (nonatomic, copy) NSString *name;             /* localized display name */
@property (nonatomic, copy) NSString *legacyIdentifier; /* legacyBundleIdentifier (the old .prefPane), or nil */
@property (nonatomic, copy) NSDictionary *attributes;   /* SettingsExtensionAttributes, as declared */
@property (nonatomic) BOOL allowsURLScheme;             /* allowsXAppleSystemPreferencesURLScheme */
@end

/* The directories that are searched below "root" ("" = this system): ExtensionKit's own, then the
 * Contents/Extensions and Contents/PlugIns of the applications. */
NSArray<NSString *> *SPExtensionDirectories(NSString *root);

/* The panes found in these directories, sorted by identifier; the first of two with one identifier wins. */
NSArray<SPPane *> *SPPanesInDirectories(NSArray<NSString *> *dirs);

/* x-apple.systempreferences:<identifier or legacy identifier>[?<anchor>] to a pane; nil if it is not
 * such a URL or no pane answers.  *anchor is nil when the URL has none. */
SPPane *SPPaneForURL(NSArray<SPPane *> *panes, NSString *url, NSString **anchor);
