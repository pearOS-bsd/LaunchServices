/* The user's default handlers ("Open with ... Change All", the default browser).  The file and the records are what the Mac's Launch Services keeps
 * (decompiled from LaunchServices 26.7.2: LSHandlerPref::Load, Save, Add, SetRoleHandler; research LAUNCHSERVICES-WIRE.md "HandlerPref"):
 *   ~/Library/Preferences/com.apple.LaunchServices/com.apple.launchservices.secure.plist, array LSHandlers of dictionaries
 *     LSHandlerContentType | LSHandlerURLScheme | LSHandlerContentTag + LSHandlerContentTagClass
 *     LSHandlerRole{None,Viewer,Editor,Shell,Importer,All} = bundle identifier (lower case), LSHandlerPreferredVersions {role: version or "-"},
 *     LSHandlerModificationDate (integer, CFAbsoluteTime)
 *   HandlerPref record, 0xec bytes: key, 1, tag string, tag class string, 6 role strings, 6 versions of 32 bytes, date; the unit | 1 is bound to the tag.
 * Our own code (BSD-2-Clause). */
#import "handlers.h"
#import "apps.h"
#import <string.h>

#define NROLES 6
#define ALL 5
static NSString *const kRoleKeys[NROLES] = { @"LSHandlerRoleNone", @"LSHandlerRoleViewer", @"LSHandlerRoleEditor", @"LSHandlerRoleShell", @"LSHandlerRoleImporter", @"LSHandlerRoleAll" };

static void p32(uint8_t *b, size_t o, uint32_t v) { memcpy(b + o, &v, 4); }

NSString *LSDHandlersPath(void)
{
	if (getenv("LSD_PREFS")) return @(getenv("LSD_PREFS"));                             /* tests */
	return [NSHomeDirectory() stringByAppendingPathComponent: @"Library/Preferences/com.apple.LaunchServices/com.apple.launchservices.secure.plist"];
}

static NSString *Str(id v) { return [v isKindOfClass: [NSString class]] && [v length] ? v : nil; }

/* The XML entitlements of a running program: csops(CS_OPS_ENTITLEMENTS_BLOB), answered by XNU and by darwinator from the code signature (an 8 byte
 * blob header, then the property list). */
extern int csops(pid_t pid, unsigned int ops, void *useraddr, size_t usersize);
static NSDictionary *Entitlements(pid_t pid)
{
	static const size_t size = 1 << 17;
	NSMutableData *d = [NSMutableData dataWithLength: size];
	if (pid <= 0 || csops(pid, 7, d.mutableBytes, size) != 0) return nil;
	const uint8_t *p = d.bytes;
	size_t length = (size_t)p[4] << 24 | (size_t)p[5] << 16 | (size_t)p[6] << 8 | p[7];
	if (length <= 8 || length > size) return nil;
	id plist = [NSPropertyListSerialization propertyListWithData: [d subdataWithRange: NSMakeRange(8, length - 8)] options: 0 format: NULL error: NULL];
	return [plist isKindOfClass: [NSDictionary class]] ? plist : nil;
}

int LSDCanModifyDefaultHandler(int pid, NSString *contentType, NSString *scheme)
{
	if (scheme && [scheme caseInsensitiveCompare: @"file"] == NSOrderedSame) return -50;
	/* other schemes (mailto and the like) are open to every program */
	if (scheme && [scheme caseInsensitiveCompare: @"http"] != NSOrderedSame && [scheme caseInsensitiveCompare: @"https"] != NSOrderedSame) return 0;
	id value = Entitlements(pid)[@"com.apple.private.launchservices.changedefaulthandlers"];
	if ([value isKindOfClass: [NSNumber class]] && [value boolValue]) return 0;
	if ([value isKindOfClass: [NSArray class]])
		for (id name in value) if ([name isKindOfClass: [NSString class]] && ([name isEqualToString: @"*"] || [name caseInsensitiveCompare: scheme ?: contentType] == NSOrderedSame)) return 0;
	return -54;
}

int LSDCanRemoveHandlers(int pid)
{
	return LSDCanModifyDefaultHandler(pid, @"*", nil);
}

extern int proc_pidpath(int pid, void *buffer, uint32_t size);

NSURL *LSDApplicationOfProcess(int pid)
{
	char buf[4096];
	if (pid <= 0 || proc_pidpath(pid, buf, sizeof buf) <= 0) return nil;
	for (NSString *p = @(buf); p.length > 1; p = p.stringByDeletingLastPathComponent)
		if ([p.pathExtension isEqualToString: @"app"]) return [NSURL fileURLWithPath: p isDirectory: YES];
	return nil;
}

int LSDSetPreference(int pid, NSURL *application, NSString *key, id value)
{
	if (!application.isFileURL || !key.length) return -50;
	NSDictionary *ent = Entitlements(pid);
	if ([ent[@"com.apple.security.app-sandbox"] boolValue] && ![ent[@"com.apple.private.launchservices.canmodifypreferences"] boolValue]) return -54;
	NSString *bundle = [NSDictionary dictionaryWithContentsOfFile: [application.path stringByAppendingPathComponent: @"Contents/Info.plist"]][@"CFBundleIdentifier"];
	if (![bundle isKindOfClass: [NSString class]] || !bundle.length) return -50;
	NSData *bookmark = [application bookmarkDataWithOptions: 0 includingResourceValuesForKeys: nil relativeToURL: nil error: NULL];
	if (!bookmark) return -50;
	NSString *path = [LSDHandlersPath().stringByDeletingLastPathComponent stringByAppendingPathComponent: @"com.apple.LaunchServices.plist"];
	NSMutableDictionary *file = [NSMutableDictionary dictionaryWithContentsOfFile: path] ?: [NSMutableDictionary dictionary];
	NSMutableDictionary *apps = [file[key] isKindOfClass: [NSDictionary class]] ? [file[key] mutableCopy] : [NSMutableDictionary dictionary];
	apps[bundle] = value ? @[ bookmark, value ] : nil;
	file[key] = apps.count ? apps : nil;
	[[NSFileManager defaultManager] createDirectoryAtPath: path.stringByDeletingLastPathComponent withIntermediateDirectories: YES attributes: nil error: NULL];
	NSData *data = [NSPropertyListSerialization dataWithPropertyList: file format: (NSPropertyListFormat)200 options: 0 error: NULL];
	return [data writeToFile: path options: NSDataWritingAtomic error: NULL] ? 0 : -10813;
}

static BOOL ParseVersion(NSString *s, uint64_t v[4])
{
	memset(v, 0, 32);
	if (!s || [s isEqualToString: @"-"]) return NO;
	NSArray<NSString *> *p = [s componentsSeparatedByString: @"."];
	for (NSUInteger i = 0; i < p.count && i < 3; i++) v[i] = strtoull(p[i].UTF8String, NULL, 10);
	return YES;
}

static NSString *VersionString(const uint64_t v[4])
{
	if (!v || (!v[0] && !v[1] && !v[2])) return @"-";
	NSString *s = [NSString stringWithFormat: @"%llu.%llu", v[0], v[1]];
	return v[2] ? [s stringByAppendingFormat: @".%llu", v[2]] : s;
}

void LSDLoadHandlers(ls_db *db)
{
	id all = [NSDictionary dictionaryWithContentsOfFile: LSDHandlersPath()][@"LSHandlers"];
	if (![all isKindOfClass: [NSArray class]]) return;
	for (NSDictionary *d in all) {
		if (![d isKindOfClass: [NSDictionary class]]) continue;
		NSString *type = Str(d[@"LSHandlerContentType"]), *scheme = Str(d[@"LSHandlerURLScheme"]), *tag = Str(d[@"LSHandlerContentTag"]), *cls = Str(d[@"LSHandlerContentTagClass"]);
		uint32_t table;
		if (type) { table = LS_T_UTIBINDING; cls = @"com.apple.uniform-type-identifier"; tag = type; }
		else if (scheme) { table = LS_T_URLSCHEMEBINDING; cls = @"public.url-scheme"; tag = scheme; }
		else if (tag && [cls isEqualToString: @"public.filename-extension"]) table = LS_T_EXTENSIONBINDING;
		else if (tag && [cls isEqualToString: @"com.apple.ostype"]) table = LS_T_OSTYPEBINDING;
		else if (tag && [cls isEqualToString: @"public.mime-type"]) table = LS_T_MIMEBINDING;
		else continue;
		uint8_t r[0xec] = { 0 };
		uint32_t t = ls_string(db, tag.lowercaseString.UTF8String);
		p32(r, 0, LSDNextKey()); p32(r, 4, 1); p32(r, 8, t); p32(r, 12, ls_string(db, cls.UTF8String));
		NSDictionary *versions = [d[@"LSHandlerPreferredVersions"] isKindOfClass: [NSDictionary class]] ? d[@"LSHandlerPreferredVersions"] : nil;
		BOOL any = NO;
		for (int i = 0; i < NROLES; i++) {
			NSString *app = Str(d[kRoleKeys[i]]);
			if (!app || (scheme && i != ALL)) continue;                             /* the Mac loads only LSHandlerRoleAll of a URL scheme */
			p32(r, 16 + 4 * i, ls_string(db, app.lowercaseString.UTF8String));
			uint64_t v[4];
			ParseVersion(Str(versions[kRoleKeys[i]]), v);
			memcpy(r + 40 + 32 * i, v, 32);
			any = YES;
		}
		if (!any) continue;
		p32(r, 0xe8, (uint32_t)[d[@"LSHandlerModificationDate"] longLongValue]);
		uint32_t unit = ls_unit(db, LS_T_HANDLERPREF, r, sizeof r);
		if (unit) ls_bind(db, table, t, unit | 1);
	}
}

/* reads the file, lets `change` edit the list, writes it back; entries without any role are dropped */
static BOOL Edit(void (^change)(NSMutableArray<NSMutableDictionary *> *list))
{
	NSString *path = LSDHandlersPath();
	NSMutableDictionary *file = [NSMutableDictionary dictionaryWithContentsOfFile: path] ?: [NSMutableDictionary dictionary];
	NSMutableArray<NSMutableDictionary *> *list = [NSMutableArray array];
	if ([file[@"LSHandlers"] isKindOfClass: [NSArray class]]) for (id d in file[@"LSHandlers"]) if ([d isKindOfClass: [NSDictionary class]]) [list addObject: [d mutableCopy]];
	change(list);
	for (NSInteger i = (NSInteger)list.count - 1; i >= 0; i--) {
		BOOL any = NO;
		for (int k = 0; k < NROLES; k++) if (Str(list[i][kRoleKeys[k]])) any = YES;
		if (!any) [list removeObjectAtIndex: i];
	}
	file[@"LSHandlers"] = list;
	[[NSFileManager defaultManager] createDirectoryAtPath: path.stringByDeletingLastPathComponent withIntermediateDirectories: YES attributes: nil error: NULL];
	NSError *e = nil;
	NSData *data = [NSPropertyListSerialization dataWithPropertyList: file format: (NSPropertyListFormat)200 /* binary; the open headers number the formats differently */ options: 0 error: &e];
	BOOL ok = [data writeToFile: path options: NSDataWritingAtomic error: &e];
	if (!ok) fprintf(stderr, "lsd: cannot write %s: %s (%lu bytes, errno %d, %lu entries)\n", path.fileSystemRepresentation, e.description.UTF8String, (unsigned long)data.length, errno, (unsigned long)list.count);
	return ok;
}

static NSMutableDictionary *Entry(NSArray<NSMutableDictionary *> *list, NSString *type, NSString *scheme)
{
	NSString *key = type ? @"LSHandlerContentType" : @"LSHandlerURLScheme", *value = type ?: scheme;
	for (NSMutableDictionary *d in list) if (Str(d[key]) && [d[key] caseInsensitiveCompare: value] == NSOrderedSame) return d;
	return nil;
}

static void SetRole(NSMutableDictionary *d, int i, NSString *app, NSString *version)
{
	NSMutableDictionary *v = [d[@"LSHandlerPreferredVersions"] isKindOfClass: [NSDictionary class]] ? [d[@"LSHandlerPreferredVersions"] mutableCopy] : [NSMutableDictionary dictionary];
	d[kRoleKeys[i]] = app;
	v[kRoleKeys[i]] = app ? version : nil;
	d[@"LSHandlerPreferredVersions"] = v;
}

BOOL LSDSetHandler(NSString *bundle, const void *version, uint32_t roles, NSString *type, NSString *scheme)
{
	if (!(Str(type) || Str(scheme))) return NO;
	__block NSString *app = Str(bundle.lowercaseString);
	NSString *ver = VersionString(version);
	return Edit(^(NSMutableArray<NSMutableDictionary *> *list) {
		NSMutableDictionary *d = Entry(list, type, scheme);
		if (!d) {
			d = [NSMutableDictionary dictionary];
			d[type ? @"LSHandlerContentType" : @"LSHandlerURLScheme"] = (type ?: scheme).lowercaseString;
			[list addObject: d];
		}
		BOOL (^same)(int) = ^BOOL(int i) {
			NSDictionary *v = d[@"LSHandlerPreferredVersions"];
			return app && [app isEqualToString: Str(d[kRoleKeys[i]])] && [ver isEqualToString: Str(v[kRoleKeys[i]]) ?: @"-"];
		};
		if (roles == 0xffffffffu) {                                             /* kLSRolesAll: the specific roles go away */
			for (int i = 0; i < ALL; i++) SetRole(d, i, nil, nil);
			if (same(ALL)) return;
			SetRole(d, ALL, app, ver);
		} else {
			for (int i = 4; i >= 0; i--) {
				if (!(roles & (1u << i))) continue;
				if (!app) SetRole(d, i, nil, nil);
				else if (!Str(d[kRoleKeys[i]])) { if (!same(ALL)) SetRole(d, i, app, ver); }
				else if (!same(i)) {
					if ([app isEqualToString: Str(d[kRoleKeys[ALL]])]) app = nil;   /* the handler of all roles: the role is just cleared */
					SetRole(d, i, app, ver);
				}
			}
		}
		d[@"LSHandlerModificationDate"] = @((long long)CFAbsoluteTimeGetCurrent());
	});
}

BOOL LSDRemoveHandlers(NSString *type, NSString *scheme, uint32_t roles)
{
	if (!(Str(type) || Str(scheme))) return NO;
	return Edit(^(NSMutableArray<NSMutableDictionary *> *list) {
		NSMutableDictionary *d = Entry(list, type, scheme);
		if (!d) return;
		for (int i = 0; i < NROLES; i++) if (scheme || roles == 0xffffffffu || (i != ALL && (roles & (1u << i)))) SetRole(d, i, nil, nil);
	});
}

BOOL LSDRemoveHandlersForBundle(NSString *bundle)
{
	return Edit(^(NSMutableArray<NSMutableDictionary *> *list) {
		for (NSMutableDictionary *d in list) for (int i = 0; i < NROLES; i++)
			if (!bundle || (Str(d[kRoleKeys[i]]) && [d[kRoleKeys[i]] caseInsensitiveCompare: bundle] == NSOrderedSame)) SetRole(d, i, nil, nil);
	});
}
