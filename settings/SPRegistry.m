/* See SPRegistry.h.  Our own code (BSD-2-Clause). */
#import "SPRegistry.h"

NSString * const SPExtensionPointSettingsUI = @"com.apple.Settings.extension.ui";

@implementation SPPane
@end

static NSDictionary *Dict(id o) { return [o isKindOfClass: [NSDictionary class]] ? o : nil; }
static NSString *Str(id o) { return [o isKindOfClass: [NSString class]] && [o length] ? o : nil; }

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

NSArray<NSArray<SPPane *> *> *SPSidebarSections(NSArray<SPPane *> *panes, NSString *sidebarPlist)
{
	NSArray *sections = [NSArray arrayWithContentsOfFile: sidebarPlist];
	if (!sections) return nil;
	NSMutableDictionary<NSString *, SPPane *> *byID = [NSMutableDictionary dictionary];
	NSMutableSet *taken = [NSMutableSet set];
	for (SPPane *p in panes) { byID[p.identifier] = p; CollectStrings(p.attributes[@"hosted_bundles"], taken); }
	for (id s in sections) CollectStrings(Array(Dict(s)[@"content"]), taken);
	NSMutableArray *out = [NSMutableArray array];
	for (id s in sections) {
		NSMutableArray *a = [NSMutableArray array];
		for (id identifier in Array(Dict(s)[@"content"])) if (Str(identifier) && byID[identifier]) [a addObject: byID[identifier]];
		if ([Dict(s)[@"catch_all"] respondsToSelector: @selector(boolValue)] && [Dict(s)[@"catch_all"] boolValue])
			for (SPPane *p in panes) if (![taken containsObject: p.identifier]) [a addObject: p];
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
