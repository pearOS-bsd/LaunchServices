/* See SPRegistry.h.  Our own code (BSD-2-Clause). */
#import "SPRegistry.h"

NSString * const SPExtensionPointSettingsUI = @"com.apple.Settings.extension.ui";

static NSDictionary *Dict(id o) { return [o isKindOfClass: [NSDictionary class]] ? o : nil; }
static NSString *Str(id o) { return [o isKindOfClass: [NSString class]] && [o length] ? o : nil; }

BOOL SPHasBattery = NO;

@implementation SPPane
- (NSArray<NSString *> *)searchTermStrings
{
	NSString *file = [self.attributes[@"searchTermsFileName"] isKindOfClass: [NSString class]] ? self.attributes[@"searchTermsFileName"] : nil;
	if (!file) return @[];
	NSBundle *b = [NSBundle bundleWithPath: self.path];
	NSString *p = [b pathForResource: file ofType: @"searchTerms"];
	NSDictionary *d = p ? [NSDictionary dictionaryWithContentsOfFile: p] : nil;
	NSMutableArray *out = [NSMutableArray array];
	for (id key in d) {
		NSDictionary *e = Dict(d[key]);
		for (id s in [e[@"localizableStrings"] isKindOfClass: [NSArray class]] ? e[@"localizableStrings"] : @[]) {
			NSDictionary *t = Dict(s);
			if (!SPHasBattery && [t[@"portableOnly"] respondsToSelector: @selector(boolValue)] && [t[@"portableOnly"] boolValue]) continue;
			if (SPHasBattery && [t[@"desktopOnly"] respondsToSelector: @selector(boolValue)] && [t[@"desktopOnly"] boolValue]) continue;
			for (NSString *k in @[ @"title", @"index" ]) if (Str(t[k])) [out addObject: [Str(t[k]) lowercaseString]];
		}
	}
	return out;
}
@end


static NSArray<NSString *> *Entries(NSString *dir, NSString *extension)
{
	NSMutableArray *a = [NSMutableArray array];
	for (NSString *name in [[[NSFileManager defaultManager] contentsOfDirectoryAtPath: dir error: NULL] sortedArrayUsingSelector: @selector(compare:)])
		if ([name.pathExtension isEqualToString: extension]) [a addObject: [dir stringByAppendingPathComponent: name]];
	return a;
}

NSArray<NSString *> *SPExtensionDirectories(NSString *root)
{
	NSMutableArray *dirs = [NSMutableArray arrayWithObject: [root stringByAppendingString: @"/System/Library/ExtensionKit/Extensions"]];
	for (NSString *apps in @[ @"/System/Applications", @"/Applications" ])
		for (NSString *app in Entries([root stringByAppendingString: apps], @"app"))
			for (NSString *sub in @[ @"Contents/Extensions", @"Contents/PlugIns" ]) [dirs addObject: [app stringByAppendingPathComponent: sub]];
	return dirs;
}

/* InfoPlist.strings / InfoPlist.loctable win over Info.plist (NSBundle does that) */
static NSString *PaneName(NSString *path, NSDictionary *info)
{
	NSBundle *b = [NSBundle bundleWithPath: path];
	for (NSString *key in @[ @"CFBundleDisplayName", @"CFBundleName" ]) {
		NSString *s = Str([b objectForInfoDictionaryKey: key]) ?: Str(info[key]);
		if (s) return s;
	}
	return path.lastPathComponent.stringByDeletingPathExtension;
}

/* "representations": predicates over preferences ("values_from_preferences": domain + key) and powersource.battery pick
 * how the pane shows in the sidebar: sidebar-name (a key of the pane's Localizable table) or hidden (not available here).
 * The first representation whose predicate holds wins.  Read from the real panes (macOS 26.7.3 runner): PowerPreferences
 * (Battery / Energy), ClassKitSettings (hidden unless the preference is set). */
static void ApplyRepresentation(SPPane *p)
{
	NSArray *reps = [p.attributes[@"representations"] isKindOfClass: [NSArray class]] ? p.attributes[@"representations"] : nil;
	for (id r in reps) {
		NSDictionary *rep = Dict(r);
		NSMutableDictionary *ctx = [NSMutableDictionary dictionaryWithObject: @{ @"battery": @(SPHasBattery) } forKey: @"powersource"];
		for (id v in [rep[@"values_from_preferences"] isKindOfClass: [NSArray class]] ? rep[@"values_from_preferences"] : @[]) {
			NSString *domain = Str(Dict(v)[@"domain"]), *key = Str(Dict(v)[@"key"]);
			if (!domain || !key) continue;
			CFPropertyListRef val = CFPreferencesCopyAppValue((__bridge CFStringRef)key, (__bridge CFStringRef)domain);
			if (val) ctx[key] = CFBridgingRelease(val);
		}
		BOOL holds = YES;
		if (Str(rep[@"predicate"])) {
			@try { holds = [[NSPredicate predicateWithFormat: rep[@"predicate"]] evaluateWithObject: ctx]; }
			@catch (id e) { holds = NO; }
		}
		if (!holds) continue;
		if ([rep[@"hidden"] respondsToSelector: @selector(boolValue)] && [rep[@"hidden"] boolValue]) p.hidden = YES;
		NSString *name = Str(rep[@"sidebar-name"]);
		if (name) {
			NSString *s = [[NSBundle bundleWithPath: p.path] localizedStringForKey: name value: name table: nil];
			if (s.length && ![s isEqualToString: name]) p.name = s;
		}
		return;
	}
}

static SPPane *PaneAtPath(NSString *path)
{
	NSDictionary *info = [NSDictionary dictionaryWithContentsOfFile: [path stringByAppendingPathComponent: @"Contents/Info.plist"]];
	NSDictionary *ex = Dict(info[@"EXAppExtensionAttributes"]);
	NSString *identifier = Str(info[@"CFBundleIdentifier"]);
	if (!identifier || ![Str(ex[@"EXExtensionPointIdentifier"]) isEqualToString: SPExtensionPointSettingsUI]) return nil;
	SPPane *p = [SPPane new];
	p.identifier = identifier;
	p.path = path;
	p.name = PaneName(path, info);
	p.attributes = Dict(ex[@"SettingsExtensionAttributes"]) ?: @{};
	p.legacyIdentifier = Str(p.attributes[@"legacyBundleIdentifier"]);
	id allows = p.attributes[@"allowsXAppleSystemPreferencesURLScheme"];
	p.allowsURLScheme = [allows respondsToSelector: @selector(boolValue)] && [allows boolValue];
	ApplyRepresentation(p);
	return p;
}

NSArray<SPPane *> *SPPanesInDirectories(NSArray<NSString *> *dirs)
{
	NSMutableDictionary<NSString *, SPPane *> *found = [NSMutableDictionary dictionary];
	for (NSString *dir in dirs)
		for (NSString *appex in Entries(dir, @"appex")) {
			SPPane *p = PaneAtPath(appex);
			if (p && !found[p.identifier]) found[p.identifier] = p;
		}
	NSMutableArray *a = [NSMutableArray array];
	for (NSString *identifier in [found.allKeys sortedArrayUsingSelector: @selector(compare:)]) [a addObject: found[identifier]];
	return a;
}

static void CollectStrings(id o, NSMutableSet *into)
{
	if ([o isKindOfClass: [NSString class]]) [into addObject: o];
	else if ([o isKindOfClass: [NSArray class]]) for (id v in o) CollectStrings(v, into);
	else if (Dict(o)) for (id k in [(NSDictionary *)o allKeys]) { CollectStrings(k, into); CollectStrings([(NSDictionary *)o objectForKey: k], into); }
}

static NSArray *Array(id o) { return [o isKindOfClass: [NSArray class]] ? o : @[]; }

/* the identifiers a section lists: "content", or "ordered_content" followed by "sortable_content" */
static NSArray *SectionContent(NSDictionary *s)
{
	if (Dict(s)[@"content"]) return Array(s[@"content"]);
	return [Array(s[@"ordered_content"]) arrayByAddingObjectsFromArray: Array(s[@"sortable_content"])];
}

static SPPane *ApplicationPane(NSString *root, NSString *identifier)
{
	for (NSString *apps in @[ @"/System/Applications", @"/Applications" ])
		for (NSString *app in Entries([root stringByAppendingString: apps], @"app")) {
			NSDictionary *info = [NSDictionary dictionaryWithContentsOfFile: [app stringByAppendingPathComponent: @"Contents/Info.plist"]];
			if (![Str(info[@"CFBundleIdentifier"]) isEqualToString: identifier]) continue;
			SPPane *p = [SPPane new];
			p.identifier = identifier; p.path = app; p.isApplication = YES; p.attributes = @{};
			p.name = PaneName(app, info);
			return p;
		}
	return nil;
}

NSArray<NSArray<SPPane *> *> *SPSidebarSections(NSArray<SPPane *> *panes, NSString *sidebarPlist)
{
	return SPSidebarSectionsInRoot(panes, sidebarPlist, nil);
}

NSArray<NSArray<SPPane *> *> *SPSidebarSectionsInRoot(NSArray<SPPane *> *panes, NSString *sidebarPlist, NSString *root)
{
	NSArray *sections = [NSArray arrayWithContentsOfFile: sidebarPlist];
	if (!sections) return nil;
	NSMutableDictionary<NSString *, SPPane *> *byID = [NSMutableDictionary dictionary];
	NSMutableSet *taken = [NSMutableSet set];
	for (SPPane *p in panes) { byID[p.identifier] = p; CollectStrings(p.attributes[@"hosted_bundles"], taken); }
	for (id s in sections) CollectStrings(SectionContent(Dict(s)), taken);
	NSMutableArray *out = [NSMutableArray array];
	for (id s in sections) {
		NSMutableArray *a = [NSMutableArray array];
		for (id identifier in SectionContent(Dict(s))) {
			if (!Str(identifier)) continue;
			SPPane *p = byID[identifier] ?: (root ? ApplicationPane(root, identifier) : nil);
			if (p && !p.hidden) [a addObject: p];
		}
		if ([Dict(s)[@"catch_all"] respondsToSelector: @selector(boolValue)] && [Dict(s)[@"catch_all"] boolValue])
			for (SPPane *p in panes) if (![taken containsObject: p.identifier] && !p.hidden) [a addObject: p];
		if (a.count) [out addObject: a];
	}
	return out;
}

SPPane *SPPaneForURL(NSArray<SPPane *> *panes, NSString *url, NSString **anchor)
{
	NSString *scheme = @"x-apple.systempreferences:";
	if (anchor) *anchor = nil;
	if (url.length <= scheme.length || [[url substringToIndex: scheme.length] caseInsensitiveCompare: scheme] != NSOrderedSame) return nil;
	NSString *rest = [url substringFromIndex: scheme.length];
	NSRange q = [rest rangeOfString: @"?"];
	NSString *identifier = q.length ? [rest substringToIndex: q.location] : rest;
	SPPane *hit = nil;
	for (SPPane *p in panes) if ([p.identifier isEqualToString: identifier]) { hit = p; break; }
	if (!hit) for (SPPane *p in panes) if ([p.legacyIdentifier isEqualToString: identifier]) { hit = p; break; }
	if (hit && anchor && q.length && NSMaxRange(q) < rest.length) *anchor = [rest substringFromIndex: NSMaxRange(q)];
	return hit;
}

BOOL SPPaneMatches(SPPane *pane, NSString *text)
{
	if (!text.length || [pane.name rangeOfString: text options: NSCaseInsensitiveSearch].length) return YES;
	NSString *t = text.lowercaseString;
	for (NSString *s in [pane searchTermStrings]) if ([s rangeOfString: t].length) return YES;
	return NO;
}
