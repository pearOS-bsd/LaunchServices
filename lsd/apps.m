/* Registration of an application in the Launch Services database: the Bundle record (588 bytes), its Alias (CFURL bookmark data), its strings, property lists and
 * bindings, shaped like what the Mac's lsd writes.  Layout and evidence: research/docs/LAUNCHSERVICES-WIRE.md 5.6, 5.10-5.13 (and tools/launchservices/lsapp.py,
 * the research writer this follows field by field).  Claims, the types of application bundles and the Services menu records (claims.m) are written.  Plug-ins: research 13.  Our own code (BSD-2-Clause). */
#import <Foundation/Foundation.h>
#import <sys/stat.h>
#import <mach-o/loader.h>
#import <mach-o/fat.h>
#import <libkern/OSByteOrder.h>

extern unsigned char *CC_SHA1(const void *data, uint32_t len, unsigned char *md);	/* libcommonCrypto (in libSystem) */
#import "../store/lsdb.h"
#import "apps.h"

NSArray<NSString *> *LSDCommonStrings(void);

#define CF_EPOCH 978307200
#define REVISION 0xb                       /* Bundle.revision lsd writes (544): bundleRecordWithURL: ignores a record with another revision */
#define FLAG_TMP (1ull << 47)              /* _bundleFlags: the bundle is below a temporary directory: identifier look-ups skip it */
#define CLASS_APPLICATION 2

static void p32(uint8_t *b, size_t o, uint32_t v) { memcpy(b + o, &v, 4); }
static void p64(uint8_t *b, size_t o, uint64_t v) { memcpy(b + o, &v, 8); }

/* _LSPlistCompactString: a string of the common list becomes its short form (base-64 digits of its index, least significant first); a string that already looks like a
 * short form, or starts with U+0008, gets U+0008 in front; anything else stays */
static NSString *Abbreviation(NSUInteger n)
{
	static const char alpha[] = "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ~!@#$%^&*()_";
	NSMutableString *s = [NSMutableString string];
	for (;;) { [s appendFormat: @"%c", alpha[n & 63]]; if (n < 64) return s; n >>= 6; }
}
static NSString *Compact(NSString *x)
{
	static NSDictionary<NSString *, NSNumber *> *index;
	static NSSet *shorts;
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		NSMutableDictionary *m = [NSMutableDictionary dictionary]; NSMutableSet *sh = [NSMutableSet set];
		NSArray *common = LSDCommonStrings();
		[common enumerateObjectsUsingBlock: ^(NSString *s, NSUInteger i, BOOL *stop) { if (!m[s]) m[s] = @(i); }];
		for (NSUInteger i = 0; i < 256; i++) [sh addObject: Abbreviation(i)];
		index = m; shorts = sh;
	});
	if (x.length && ([x characterAtIndex: 0] == 8 || [shorts containsObject: x])) return [@"\b" stringByAppendingString: x];
	NSNumber *i = index[x];
	return i ? Abbreviation(i.unsignedIntegerValue) : x;
}
static id CompactPlist(id o)
{
	if ([o isKindOfClass: [NSDictionary class]]) { NSMutableDictionary *m = [NSMutableDictionary dictionary]; [o enumerateKeysAndObjectsUsingBlock: ^(id k, id v, BOOL *stop) { m[[k isKindOfClass: [NSString class]] ? Compact(k) : k] = CompactPlist(v); }]; return m; }
	if ([o isKindOfClass: [NSArray class]]) { NSMutableArray *a = [NSMutableArray array]; for (id v in o) [a addObject: CompactPlist(v)]; return a; }
	if ([o isKindOfClass: [NSString class]]) return Compact(o);
	return o;
}
uint32_t LSDPlistUnit(ls_db *db, id obj)
{
	if (!obj) return 0;
	NSData *d = [NSPropertyListSerialization dataWithPropertyList: CompactPlist(obj) format: (NSPropertyListFormat)200 /* NSPropertyListBinaryFormat_v1_0 of Apple's headers (the open headers of the FreeBSD build have another value) */ options: 0 error: NULL];
	if (!d) return 0;
	NSMutableData *u = [NSMutableData dataWithBytes: "lnch" length: 4];
	[u appendData: d];
	return ls_unit(db, LS_T_PROPERTYLIST, u.bytes, u.length);
}
static uint32_t S(ls_db *db, NSString *s) { return s.length ? ls_string(db, s.UTF8String) : 0; }
static uint32_t StringArray(ls_db *db, NSArray<NSString *> *a)
{
	uint32_t ids[64]; size_t n = 0;
	for (NSString *s in a) if (n < 64) ids[n++] = S(db, s);
	return ls_array(db, ids, n);
}
/* A LocalizedString unit (12 bytes: the array of language codes, the array of the strings in the same order, 0; decoded in research/docs/LAUNCHSERVICES-WIRE.md 5.14)
 * of one Info.plist key of a bundle, from its localizations: Contents/Resources/<lang>.lproj/InfoPlist.strings, or InfoPlist.loctable (a property list of
 * language -> table, as the bundles of macOS 14 and later have).  keys are tried in order (CFBundleDisplayName, then CFBundleName).  0 when there is none. */
static uint32_t LocalizedNames(ls_db *db, NSString *bundle, NSArray<NSString *> *keys)
{
	NSString *res = [bundle stringByAppendingPathComponent: @"Contents/Resources"];
	NSMutableDictionary<NSString *, NSString *> *by = [NSMutableDictionary dictionary];
	NSDictionary *loc = [NSDictionary dictionaryWithContentsOfFile: [res stringByAppendingPathComponent: @"InfoPlist.loctable"]];
	for (NSString *lang in loc) if ([loc[lang] isKindOfClass: [NSDictionary class]]) for (NSString *k in keys) { id v = loc[lang][k]; if ([v isKindOfClass: [NSString class]] && [v length]) { by[lang] = v; break; } }
	for (NSString *d in [[NSFileManager defaultManager] contentsOfDirectoryAtPath: res error: NULL]) {
		if (![d.pathExtension isEqualToString: @"lproj"]) continue;
		NSString *lang = d.stringByDeletingPathExtension;
		if ([lang isEqualToString: @"Base"] || by[lang]) continue;
		NSDictionary *t = [NSDictionary dictionaryWithContentsOfFile: [[res stringByAppendingPathComponent: d] stringByAppendingPathComponent: @"InfoPlist.strings"]];
		for (NSString *k in keys) { id v = t[k]; if ([v isKindOfClass: [NSString class]] && [v length]) { by[lang] = v; break; } }
	}
	if (!by.count) return 0;
	NSArray *langs = [[by allKeys] sortedArrayUsingSelector: @selector(compare:)];
	if (langs.count > 64) langs = [langs subarrayWithRange: NSMakeRange(0, 64)];
	NSMutableArray *vals = [NSMutableArray array];
	for (NSString *l in langs) [vals addObject: by[l]];
	uint8_t u[12] = { 0 };
	p32(u, 0, StringArray(db, langs)); p32(u, 4, StringArray(db, vals));
	return ls_unit(db, LS_T_LOCALIZEDSTRING, u, sizeof u);
}

static void Version(uint8_t *b, size_t o, NSString *s)
{
	NSArray *parts = [s componentsSeparatedByString: @"."];
	for (NSUInteger i = 0; i < 3; i++) p64(b, o + 8 * i, i < parts.count ? (uint64_t)[parts[i] longLongValue] : 0);
	p64(b, o + 24, 0);
}

/* The Container record of the volume holding the system applications (LaunchServices _LSContainerDataNeedsUpdate / _LSContainerAddWithNode, decompiled):
 *   u16 flags      0x13 = 0x02 root volume node | 0x10 not translocated/preboot | 0x01 local volume
 *   i8  state      +2: 1 mounted, 0 unknown (the client asks lsd to update it), -1 unmounted
 *   i32 checked    +4: CFAbsoluteTime of the last state check (only read when flags & 0x28)
 *   u64 volumeID   +8: first 8 bytes of NSURLVolumeIdentifierKey (NSData) of the volume's root
 *   u32 alias      +16: Alias unit of the volume (0: the client uses the flags to find the node), u32 +20: second alias
 * With state != 0 the client takes the record as it is and never calls updateContainerUnit. */
void LSDContainerRecord(uint8_t rec[24])
{
	memset(rec, 0, 24);
	NSData *vid = nil;
	[[NSURL fileURLWithPath: @"/"] getResourceValue: &vid forKey: NSURLVolumeIdentifierKey error: NULL];
	uint64_t id64 = 0;
	if ([vid isKindOfClass: [NSData class]]) memcpy(&id64, vid.bytes, MIN(vid.length, (NSUInteger)8));
	rec[0] = 0x13; rec[2] = 1;
	p32(rec, 4, (uint32_t)(CFAbsoluteTimeGetCurrent()));
	p64(rec, 8, id64);
}

uint32_t LSDVolumeContainer(ls_db *db)
{
	uint8_t rec[24];
	LSDContainerRecord(rec);                /* call once per database */
	return ls_unit(db, LS_T_CONTAINER, rec, sizeof rec);
}

/* The LC_UUIDs of the slices of a Mach-O file (thin or fat), as upper-case UUID strings */
static NSArray<NSString *> *MachOUUIDs(NSString *file)
{
	NSData *d = [NSData dataWithContentsOfFile: file options: NSDataReadingMappedIfSafe error: NULL];
	NSMutableArray *out = [NSMutableArray array];
	const uint8_t *b = d.bytes; size_t n = d.length;
	void (^thin)(size_t, size_t) = ^(size_t off, size_t len) {
		if (off + sizeof(struct mach_header_64) > n || off + len > n) return;
		const struct mach_header_64 *h = (const void *)(b + off);
		if (h->magic != MH_MAGIC_64 && h->magic != MH_MAGIC) return;
		size_t lc = off + (h->magic == MH_MAGIC_64 ? sizeof(struct mach_header_64) : sizeof(struct mach_header));
		for (uint32_t i = 0; i < h->ncmds && lc + 8 <= off + len; i++) {
			const struct load_command *c = (const void *)(b + lc);
			if (c->cmd == LC_UUID && lc + sizeof(struct uuid_command) <= n) {
				NSUUID *u = [[NSUUID alloc] initWithUUIDBytes: ((const struct uuid_command *)c)->uuid];
				[out addObject: u.UUIDString];
			}
			if (c->cmdsize == 0) break;
			lc += c->cmdsize;
		}
	};
	if (n >= 8 && OSSwapBigToHostInt32(*(const uint32_t *)b) == FAT_MAGIC) {
		uint32_t k = OSSwapBigToHostInt32(((const struct fat_header *)b)->nfat_arch);
		for (uint32_t i = 0; i < k && 8 + (i + 1) * sizeof(struct fat_arch) <= n; i++) {
			const struct fat_arch *a = (const void *)(b + 8 + i * sizeof(struct fat_arch));
			thin(OSSwapBigToHostInt32(a->offset), OSSwapBigToHostInt32(a->size));
		}
	} else thin(0, n);
	return out;
}

/*
 * What the Mac's record says about the executable: the mask of its architectures (_sliceMask, seen in the Mac's store with lsregister -dump: x86_64 0x8, x86_64h 0x10, arm64 0x80, arm64e 0x100)
 * and the minimum system and SDK versions of its x86_64 slice (LC_BUILD_VERSION or LC_VERSION_MIN_MACOSX, nibbles xxxx.yy.zz).  Without the mask Launch Services finds "no compatible
 * executable" (-10661) and opens nothing.
 */
static void MachInfo(NSString *file, uint16_t *mask, uint32_t *minos, uint32_t *sdk)
{
	NSData *d = [NSData dataWithContentsOfFile: file options: NSDataReadingMappedIfSafe error: NULL];
	const uint8_t *b = d.bytes; size_t n = d.length;
	__block uint16_t m = 0; __block uint32_t lo = 0, hi = 0; __block BOOL native = NO;
	void (^thin)(size_t, size_t) = ^(size_t off, size_t len) {
		if (off + sizeof(struct mach_header_64) > n || off + len > n) return;
		const struct mach_header_64 *h = (const void *)(b + off);
		if (h->magic != MH_MAGIC_64) return;
		uint32_t sub = (uint32_t)h->cpusubtype & 0xff;
		BOOL x86 = h->cputype == 0x01000007;
		if (x86) m |= sub == 8 ? 0x10 : 0x8;
		else if (h->cputype == 0x0100000c) m |= sub == 2 ? 0x100 : 0x80;
		if (!x86 && native) return;
		size_t lc = off + sizeof(struct mach_header_64);
		for (uint32_t i = 0; i < h->ncmds && lc + 8 <= off + len; i++) {
			const uint32_t *w = (const void *)(b + lc);
			if (w[0] == 0x32 /* LC_BUILD_VERSION */ && lc + 20 <= n) { lo = w[3]; hi = w[4]; }
			else if (w[0] == 0x24 /* LC_VERSION_MIN_MACOSX */ && lc + 16 <= n) { lo = w[2]; hi = w[3]; }
			if (w[1] == 0) break;
			lc += w[1];
		}
		if (x86) native = YES;
	};
	if (n >= 8 && OSSwapBigToHostInt32(*(const uint32_t *)b) == FAT_MAGIC) {
		uint32_t k = OSSwapBigToHostInt32(((const struct fat_header *)b)->nfat_arch);
		for (uint32_t i = 0; i < k && 8 + (i + 1) * sizeof(struct fat_arch) <= n; i++) {
			const struct fat_arch *a = (const void *)(b + 8 + i * sizeof(struct fat_arch));
			thin(OSSwapBigToHostInt32(a->offset), OSSwapBigToHostInt32(a->size));
		}
	} else thin(0, n);
	*mask = m; *minos = lo; *sdk = hi;
}

/* a version of the record (4 x u64: major, minor, patch, build) from the nibbles of a load command */
static void MachVersion(uint8_t *b, size_t o, uint32_t v)
{
	p64(b, o, v >> 16); p64(b, o + 8, (v >> 8) & 0xff); p64(b, o + 16, v & 0xff); p64(b, o + 24, 0);
}

/* +[NSUUID _LS_UUIDWithData:digestType:] with digest 1: SHA-1, the first 16 bytes, version 5, RFC 4122 variant */
static NSString *SHA1UUID(NSData *d)
{
	unsigned char h[20];
	CC_SHA1(d.bytes, (uint32_t)d.length, h);
	h[6] = (h[6] & 0x0f) | 0x50; h[8] = (h[8] & 0x3f) | 0x80;
	return [[NSUUID alloc] initWithUUIDBytes: h].UUIDString;
}

/* Extension points (ExtensionPoint records, 76 bytes; _LSRegisterExtensionPoint of LaunchServices 26.7.2, decompiled; research 13):
 *   0 i32 registration time (CFAbsoluteTime)   4 S identifier   8 version[32] NSExtension.NSExtensionAttributes.NSExtensionPointVersion
 *  40 S NSExtensionPointName (else the identifier)   44 u32 platform (1 macOS, 6 Mac Catalyst: the frameworks of /System/iOSSupport)
 *  48 P the SDK dictionary   52 B Alias of the declaring framework   56 u32 parent Bundle (0 for a framework)   60 u32 type (1 if EXExtensionPointIsPublic)
 *  64 u32 TCC policy (EXRequiresLegacyInfrastructure: 1; else EXTCCPolicy prompt-container-personality 1, prompt-host-personality 2, other 0)
 *  68 u64 EXDiscoverFromHiddenApps.   Binding: ExtensionPointID[identifier].
 * The SDK dictionary as the Mac stores it (all 325 records of the Mac VM): an ExtensionKit point (EXExtensionPointConfiguration) gets the keys of its
 * configuration at the top level, an empty configuration and EXRequiresLegacyInfrastructure NO, as a plain bplist; an older point gets
 * EXRequiresLegacyInfrastructure YES and is compacted like the other property lists. */
static NSMutableDictionary<NSString *, NSArray<NSNumber *> *> *gPoints;          /* "identifier platform" -> (unit, name string), for the database being built (a point exists once per platform: native and Catalyst) */
static NSString *PointKey(NSString *ident, uint32_t platform) { return [NSString stringWithFormat: @"%@ %u", ident, platform]; }

static NSSet<NSString *> *gDroppedPoints;          /* "identifier platform" of the points a client unregistered */

static uint32_t RegisterExtensionPoint(ls_db *db, NSString *ident, NSDictionary *sdk, NSString *framework, uint32_t platform)
{
	if (!ident.length || ![sdk isKindOfClass: [NSDictionary class]] || gPoints[PointKey(ident, platform)] || [gDroppedPoints containsObject: PointKey(ident, platform)]) return 0;
	NSMutableDictionary *d = [sdk mutableCopy];
	NSDictionary *cfg = [d[@"EXExtensionPointConfiguration"] isKindOfClass: [NSDictionary class]] ? d[@"EXExtensionPointConfiguration"] : nil;
	uint32_t plist;
	if (cfg) {
		[d addEntriesFromDictionary: cfg]; d[@"EXExtensionPointConfiguration"] = @{}; d[@"EXRequiresLegacyInfrastructure"] = @NO;
		NSData *raw = [NSPropertyListSerialization dataWithPropertyList: d format: (NSPropertyListFormat)200 options: 0 error: NULL];
		plist = raw ? ls_unit(db, LS_T_PROPERTYLIST, raw.bytes, raw.length) : 0;
	} else {
		d[@"EXRequiresLegacyInfrastructure"] = @YES;
		plist = LSDPlistUnit(db, d);
	}
	NSDictionary *attrs = [d[@"NSExtension"][@"NSExtensionAttributes"] isKindOfClass: [NSDictionary class]] ? d[@"NSExtension"][@"NSExtensionAttributes"] : nil;
	NSString *name = [attrs[@"NSExtensionPointName"] isKindOfClass: [NSString class]] ? attrs[@"NSExtensionPointName"] : ident;
	uint8_t b[76] = { 0 };
	p32(b, 0, (uint32_t)(int32_t)CFAbsoluteTimeGetCurrent());
	p32(b, 4, S(db, ident));
	if ([attrs[@"NSExtensionPointVersion"] description].length) Version(b, 8, [attrs[@"NSExtensionPointVersion"] description]);
	p32(b, 40, S(db, name)); p32(b, 44, platform); p32(b, 48, plist);
	if (framework) {
		NSData *bm = [[NSURL fileURLWithPath: framework isDirectory: YES] bookmarkDataWithOptions: 0 includingResourceValuesForKeys: nil relativeToURL: nil error: NULL];
		if (bm) p32(b, 52, ls_unit(db, LS_T_ALIAS, bm.bytes, bm.length));
	}
	p32(b, 60, [d[@"EXExtensionPointIsPublic"] boolValue] ? 1 : 0);
	NSString *tcc = [d[@"EXTCCPolicy"] isKindOfClass: [NSString class]] ? d[@"EXTCCPolicy"] : nil;
	p32(b, 64, [d[@"EXRequiresLegacyInfrastructure"] boolValue] ? 1 : [tcc isEqualToString: @"prompt-container-personality"] ? 1 : [tcc isEqualToString: @"prompt-host-personality"] ? 2 : 0);
	p64(b, 68, [d[@"EXDiscoverFromHiddenApps"] boolValue] ? 1 : 0);
	uint32_t unit = ls_unit(db, LS_T_EXTENSIONPOINT, b, sizeof b);
	if (!unit) return 0;
	ls_bind(db, LS_T_EXTENSIONPOINTIDBINDING, S(db, ident), unit);
	gPoints[PointKey(ident, platform)] = @[ @(unit), @(S(db, name)) ];
	return unit;
}

/* the points registered and unregistered through com.apple.lsd.modifydb: the first ones are written again in every build, the second stay out */
void LSDDropExtensionPoints(NSSet<NSString *> *dropped) { gDroppedPoints = [dropped copy]; }

void LSDRegisterClientExtensionPoints(ls_db *db, NSArray<NSDictionary *> *points)
{
	for (NSDictionary *p in points)
		RegisterExtensionPoint(db, p[@"name"], p[@"info"], p[@"path"], [p[@"platform"] unsignedIntValue]);
}

/* the extension points the frameworks declare (Info.plist NSExtensionSDK), registered before any plug-in (the Mac registers them with the libraries) */
NSUInteger LSDRegisterFrameworkExtensionPoints(ls_db *db)
{
	gPoints = [NSMutableDictionary dictionary];
	NSUInteger n = 0;
	NSArray *dirs = @[ @"/System/Library/Frameworks", @"/System/Library/PrivateFrameworks", @"/System/iOSSupport/System/Library/Frameworks", @"/System/iOSSupport/System/Library/PrivateFrameworks" ];
	for (NSString *dir in dirs)
		for (NSString *name in [[[NSFileManager defaultManager] contentsOfDirectoryAtPath: dir error: NULL] sortedArrayUsingSelector: @selector(compare:)]) {
			if (![name.pathExtension isEqualToString: @"framework"]) continue;
			NSString *fw = [dir stringByAppendingPathComponent: name];
			NSDictionary *info = [NSDictionary dictionaryWithContentsOfFile: [fw stringByAppendingPathComponent: @"Resources/Info.plist"]] ?: [NSDictionary dictionaryWithContentsOfFile: [fw stringByAppendingPathComponent: @"Versions/A/Resources/Info.plist"]];
			NSDictionary *sdk = [info[@"NSExtensionSDK"] isKindOfClass: [NSDictionary class]] ? info[@"NSExtensionSDK"] : nil;
			for (NSString *ident in [sdk.allKeys sortedArrayUsingSelector: @selector(compare:)])
				if (RegisterExtensionPoint(db, ident, sdk[ident], fw, [dir hasPrefix: @"/System/iOSSupport"] ? 6 : 1)) n++;
		}
	return n;
}

/* A plug-in (an .appex), the Plugin record (212 bytes) of _LSRegisterPlugin (LaunchServices 26.7.2, decompiled; research/docs/LAUNCHSERVICES-WIRE.md 13):
 * the base fields of a bundle (0..148, as in Bundle), then
 *   148 u32 flags (0 for the plug-ins of an application or of ExtensionKit, 2 for those of a framework)   152 S pluginIdentifier (CFBundleIdentifier)
 *   156 S a second identifier (0)   160 S extension point identifier   164 S the name of its ExtensionPoint record (0 when the point is not registered)
 *   168 version[32] NSExtensionPointVersion   200 S the plug-in's UUID string   204 u32 the parent Bundle unit (0 if none)   208 A type declarations (0)
 * The UUID: for redactable (secured system) content SHA1UUID(bookmark data + the slices' Mach-O UUID strings, sorted), checked on all 552 such records of
 * the Mac; else a random one (CFUUIDCreate), kept across rebuilds (LSDLoadKeptPluginUUIDs).  Bindings: PluginBundleID[152], PluginProtocol[160], PluginUUID[200]. */
/* The random UUID of a plug-in outside the secured system content lives in the Mac's database, which survives restarts: lsd of pearOS builds the database again
 * at each start, so it keeps the UUIDs it gave in a file next to the store (the plug-in's path, identifier and Mach-O UUIDs -> its UUID) and gives a plug-in
 * the UUID it had before.  pluginkit clients and LSPlugInKitProxy lookups that cached a UUID keep finding the plug-in. */
static NSDictionary *gKeptUUIDs;
static NSMutableDictionary *gGivenUUIDs;
void LSDLoadKeptPluginUUIDs(NSString *store)
{
	gKeptUUIDs = [NSDictionary dictionaryWithContentsOfFile: [store stringByAppendingString: @".pluginuuids"]] ?: @{};
	gGivenUUIDs = [NSMutableDictionary dictionary];
}
void LSDSaveKeptPluginUUIDs(NSString *store)
{
	if (gGivenUUIDs) [gGivenUUIDs writeToFile: [store stringByAppendingString: @".pluginuuids"] atomically: YES];
}

static uint32_t RegisterPlugin(ls_db *db, NSString *path, uint32_t parent, uint32_t container, uint32_t flags)
{
	NSString *real = [path stringByResolvingSymlinksInPath];
	NSDictionary *info = [NSDictionary dictionaryWithContentsOfFile: [real stringByAppendingPathComponent: @"Contents/Info.plist"]];
	NSString *bid = info[@"CFBundleIdentifier"], *exe = info[@"CFBundleExecutable"] ?: @"";
	NSDictionary *ext = [info[@"NSExtension"] isKindOfClass: [NSDictionary class]] ? info[@"NSExtension"] : nil;
	NSDictionary *exa = [info[@"EXAppExtensionAttributes"] isKindOfClass: [NSDictionary class]] ? info[@"EXAppExtensionAttributes"] : nil;
	NSString *ep = ext[@"NSExtensionPointIdentifier"] ?: exa[@"EXExtensionPointIdentifier"];
	struct stat st;
	if (!bid.length || !ep.length || stat(real.fileSystemRepresentation, &st) != 0) return 0;
	BOOL system = [real hasPrefix: @"/System/"];
	NSString *exefile = [real stringByAppendingPathComponent: [@"Contents/MacOS" stringByAppendingPathComponent: exe]];
	NSArray *uuids = MachOUUIDs(exefile);
	NSData *bm = [[NSURL fileURLWithPath: path isDirectory: YES] bookmarkDataWithOptions: 0 includingResourceValuesForKeys: nil relativeToURL: nil error: NULL];
	uint8_t b[212] = { 0 };
	if (bm) p32(b, 0, ls_unit(db, LS_T_ALIAS, bm.bytes, bm.length));
	p32(b, 4, container);
	p32(b, 8, S(db, exe)); p32(b, 12, S(db, bid));
	p32(b, 24, 1); p32(b, 28, (uint32_t)(int32_t)CFAbsoluteTimeGetCurrent());
	NSDictionary *attrs = [ext[@"NSExtensionAttributes"] isKindOfClass: [NSDictionary class]] ? ext[@"NSExtensionAttributes"] : nil;
	Version(b, 32, [attrs[@"NSExtensionVersion"] description] ?: [info[@"CFBundleShortVersionString"] description] ?: [info[@"CFBundleVersion"] description]);
	if (uuids.count) p32(b, 96, StringArray(db, uuids));
	p32(b, 104, S(db, info[@"CFBundleName"])); p32(b, 112, S(db, info[@"CFBundleDisplayName"] ?: info[@"CFBundleName"]));
	p32(b, 116, LocalizedNames(db, real, @[ @"CFBundleDisplayName", @"CFBundleName" ])); p32(b, 108, LocalizedNames(db, real, @[ @"CFBundleName" ]));	/* localizedDisplayName, localizedShortDisplayName */
	p32(b, 124, LSDPlistUnit(db, info));
	b[136] = system ? 1 : 0;
	b[146] = system ? 0x31 : 0;                                       /* base flags: apple-internal, secured-system-content, redactable (as the Mac's system plug-ins) */
	p32(b, 148, flags);
	p32(b, 152, S(db, bid));
	p32(b, 160, S(db, ep));
	NSArray *pt = gPoints[PointKey(ep, 1)];					/* the point of the plug-in's platform (macOS; _LSPluginGetSDKDictionaryDataUnit: platform 2 looks for 6) */
	if (pt) p32(b, 164, [pt[1] unsignedIntValue]);
	if ([attrs[@"NSExtensionPointVersion"] description].length) Version(b, 168, [attrs[@"NSExtensionPointVersion"] description]);
	NSString *uuid;
	if (b[146] & 0x20) {
		NSMutableData *d = [NSMutableData dataWithData: bm ?: [NSData data]];
		for (NSString *u in [uuids sortedArrayUsingSelector: @selector(compare:)]) [d appendData: [u dataUsingEncoding: NSUTF8StringEncoding]];
		uuid = SHA1UUID(d);
	} else {
		NSString *key = [NSString stringWithFormat: @"%@|%@|%@", real, bid, [[uuids sortedArrayUsingSelector: @selector(compare:)] componentsJoinedByString: @","]];
		uuid = [gKeptUUIDs[key] isKindOfClass: [NSString class]] ? gKeptUUIDs[key] : [NSUUID UUID].UUIDString;
		if (gGivenUUIDs) gGivenUUIDs[key] = uuid;
	}
	p32(b, 200, S(db, uuid));
	p32(b, 204, parent);
	uint32_t unit = ls_unit(db, LS_T_PLUGIN, b, sizeof b);
	if (!unit) return 0;
	ls_bind(db, LS_T_PLUGINBUNDLEIDBINDING, S(db, bid), unit);
	ls_bind(db, LS_T_PLUGINPROTOCOLBINDING, S(db, ep), unit);
	ls_bind(db, LS_T_PLUGINUUIDBINDING, S(db, uuid), unit);
	return unit;
}

/* the plug-ins inside a bundle: Contents/PlugIns and Contents/Extensions (*.appex) */
static uint32_t RegisterPluginsOf(ls_db *db, NSString *bundle, uint32_t parent, uint32_t container, uint32_t flags)
{
	uint32_t ids[256]; size_t n = 0;
	for (NSString *sub in @[ @"Contents/PlugIns", @"Contents/Extensions" ]) {
		NSString *dir = [bundle stringByAppendingPathComponent: sub];
		for (NSString *name in [[[NSFileManager defaultManager] contentsOfDirectoryAtPath: dir error: NULL] sortedArrayUsingSelector: @selector(compare:)])
			if ([name.pathExtension isEqualToString: @"appex"] && n < 256) { uint32_t u = RegisterPlugin(db, [dir stringByAppendingPathComponent: name], parent, container, flags); if (u) ids[n++] = u; }
	}
	return n ? ls_array(db, ids, n) : 0;
}

/* the extensions of /System/Library/ExtensionKit/Extensions (EXEnumerator's list, registered first when the Mac seeds: research 12): no parent */
NSUInteger LSDRegisterSystemExtensions(ls_db *db, uint32_t container)
{
	NSUInteger n = 0;
	NSString *dir = @"/System/Library/ExtensionKit/Extensions";
	for (NSString *name in [[[NSFileManager defaultManager] contentsOfDirectoryAtPath: dir error: NULL] sortedArrayUsingSelector: @selector(compare:)])
		if ([name.pathExtension isEqualToString: @"appex"] && RegisterPlugin(db, [dir stringByAppendingPathComponent: name], 0, container, 0)) n++;
	return n;
}

/*
 * A bundle whose executable is not there, and another bundle with the same identifier that has one.  The Mac's registration (_LSCreateRegistrationDataForDirectoryNode,
 * LaunchServices 26.7.2: "Failed to register bundle %@ because no satisfactory executable could be found.") does not register a bundle without an executable (a placeholder
 * is the exception), and a launch of one answers kLSNoExecutableErr (-10827, "LAUNCH: Returning kLSNoExecutableErr because app node failed to register").  On pearOS the
 * system volume holds only the resources of some of the Mac's applications (Info.plist, icons: macdeps/app-resources.sh) next to ours of the same identifier (Preview in
 * /Applications): looking the identifier up must find the bundle that can run.  A bundle without an executable and without such a twin is still registered (the Dock
 * needs its icon record; opening it answers -10827 as on the Mac).
 */
static NSMutableSet<NSString *> *gIdsWithExecutable;

static BOOL BundleHasExecutable(NSString *real, NSDictionary *info)
{
	NSString *exe = info[@"CFBundleExecutable"];
	struct stat s;
	if (![exe isKindOfClass: [NSString class]] || !exe.length) return NO;
	return stat([real stringByAppendingPathComponent: [@"Contents/MacOS" stringByAppendingPathComponent: exe]].fileSystemRepresentation, &s) == 0 && S_ISREG(s.st_mode) && (s.st_mode & 0111);
}

void LSDResetExecutableNotes(void) { [gIdsWithExecutable removeAllObjects]; }

void LSDNoteExecutable(NSString *path)
{
	NSString *real = [path stringByResolvingSymlinksInPath];
	NSDictionary *info = [NSDictionary dictionaryWithContentsOfFile: [real stringByAppendingPathComponent: @"Contents/Info.plist"]];
	NSString *bid = info[@"CFBundleIdentifier"];
	if (![bid isKindOfClass: [NSString class]] || !bid.length || !BundleHasExecutable(real, info)) return;
	if (!gIdsWithExecutable) gIdsWithExecutable = [NSMutableSet set];
	[gIdsWithExecutable addObject: bid.lowercaseString];
}

/* the Bundle units of the database being built, and the paths a client unregistered (they stay out until they are registered again) */
static NSMutableDictionary<NSNumber *, NSString *> *gUnitPaths;
static NSSet<NSString *> *gUnregistered;

void LSDResetUnits(NSSet<NSString *> *unregistered)
{
	gUnitPaths = [NSMutableDictionary dictionary];
	NSMutableSet *s = [NSMutableSet set];	/* standardized as the candidates are: on a Mac that takes /private away */
	for (NSString *p in unregistered) [s addObject: p.stringByStandardizingPath];
	gUnregistered = s;
}

NSString *LSDBundlePathOfUnit(uint32_t unit) { return gUnitPaths[@(unit)]; }

uint32_t LSDRegisterApplication(ls_db *db, NSString *path, uint32_t container)
{
	if ([gUnregistered containsObject: path.stringByStandardizingPath]) return 0;
	NSString *real = [path stringByResolvingSymlinksInPath];
	NSDictionary *info = [NSDictionary dictionaryWithContentsOfFile: [real stringByAppendingPathComponent: @"Contents/Info.plist"]];
	NSString *bid = info[@"CFBundleIdentifier"], *exe = info[@"CFBundleExecutable"] ?: @"";
	struct stat st, est;
	if (!bid.length || stat(real.fileSystemRepresentation, &st) != 0) return 0;
	if (!BundleHasExecutable(real, info) && [gIdsWithExecutable containsObject: bid.lowercaseString]) {
		if (getenv("LSD_LOG")) fprintf(stderr, "lsd: skipped %s (%s): no executable, another bundle with that identifier has one\n", real.UTF8String, bid.UTF8String);
		return 0;
	}
	NSString *exepath = [real stringByAppendingPathComponent: [@"Contents/MacOS" stringByAppendingPathComponent: exe]];
	if (stat(exepath.fileSystemRepresentation, &est) != 0) est = st;
	BOOL tmp = [real hasPrefix: @"/private/tmp"] || [real hasPrefix: @"/private/var/tmp"] || [real hasPrefix: @"/private/var/folders"] || [real hasPrefix: @"/tmp/"];
	int32_t now = (int32_t)(time(NULL) - CF_EPOCH);
	uint64_t seq = ls_sequence(db) + 4;

	/* the Alias: CFURL bookmark data of the bundle (made by CoreFoundation itself, like the Mac's lsd) */
	NSData *bm = [[NSURL fileURLWithPath: path isDirectory: YES] bookmarkDataWithOptions: 0 includingResourceValuesForKeys: nil relativeToURL: nil error: NULL];
	uint8_t b[588] = { 0 };
	if (bm) p32(b, 0, ls_unit(db, LS_T_ALIAS, bm.bytes, bm.length));
	p32(b, 4, container);
	p32(b, 8, S(db, [@"Contents/MacOS/" stringByAppendingString: exe])); p32(b, 12, S(db, bid));
	p32(b, 24, 1); p32(b, 28, (uint32_t)now);                                          /* platform (1 = macOS), registration time */
	Version(b, 32, info[@"CFBundleVersion"]);
	{	/* execSDKVersion 64, _sliceMask 144, minSystemVersionPlatform 212, _minSystemVersion 216, _execMinOSVersion 288 */
		uint16_t mask; uint32_t minos, sdk;
		MachInfo(exepath, &mask, &minos, &sdk);
		b[144] = mask & 0xff; b[145] = mask >> 8;
		MachVersion(b, 64, sdk);
		MachVersion(b, 288, minos);
		if ([info[@"LSMinimumSystemVersion"] isKindOfClass: [NSString class]]) Version(b, 216, info[@"LSMinimumSystemVersion"]);
		else MachVersion(b, 216, minos);
		p32(b, 212, 1);
	}
	p32(b, 104, S(db, info[@"CFBundleName"])); p32(b, 112, S(db, info[@"CFBundleDisplayName"] ?: info[@"CFBundleName"]));
	p32(b, 116, LocalizedNames(db, real, @[ @"CFBundleDisplayName", @"CFBundleName" ])); p32(b, 108, LocalizedNames(db, real, @[ @"CFBundleName" ]));	/* localizedDisplayName, localizedShortDisplayName */
	p32(b, 124, LSDPlistUnit(db, info));
	b[136] = tmp ? 0xff : ([real hasPrefix: @"/System/"] ? 1 : 0);                      /* containingDirectoryClass */
	p32(b, 148, CLASS_APPLICATION);
	p64(b, 152, 2 | (tmp ? FLAG_TMP : 0));
	p32(b, 160, 0x10000); p32(b, 164, 0x10008a);                                       /* itemFlags: lsd writes 0x10008e; with bit 0x4 an identifier look-up failed (research 5.12, U9) */
	p32(b, 168, 0x05010005); p32(b, 172, 0x05010101); p32(b, 176, 5);
	const char *ptype = [[info[@"CFBundlePackageType"] description] UTF8String] ?: "APPL", *sig = [[info[@"CFBundleSignature"] description] UTF8String] ?: "????";
	for (int i = 0; i < 4; i++) {                                                        /* four-char codes, big-endian in a little-endian u32 */
		b[184 + 3 - i] = i < (int)strlen(ptype) ? (uint8_t)ptype[i] : '?';
		b[188 + 3 - i] = i < (int)strlen(sig) ? (uint8_t)sig[i] : '?';
	}
	p64(b, 192, (uint64_t)st.st_ino); p64(b, 200, (uint64_t)est.st_ino);
	p32(b, 208, (uint32_t)(int32_t)(st.st_mtime - CF_EPOCH));                          /* must equal the bundle's mtime: bundleRecordWithURL: compares it */
	p32(b, 212, 1);
	p32(b, 280, (uint32_t)st.st_uid); p32(b, 284, (uint32_t)(int32_t)(est.st_mtime - CF_EPOCH));
	p64(b, 320, seq);
	p32(b, 340, S(db, bid.lowercaseString));                                            /* identifier: lower case (exactIdentifier at 12 keeps the case) */
	p32(b, 360, S(db, real.lastPathComponent.lowercaseString)); p32(b, 364, S(db, [info[@"CFBundleVersion"] description])); p32(b, 368, S(db, [info[@"CFBundleShortVersionString"] description]));
	NSString *icon = info[@"CFBundleIconFile"], *iname = info[@"CFBundleIconName"];
	if (icon.length || iname.length) {
		p32(b, 480, S(db, iname.length ? iname : icon));
		NSMutableDictionary *prim = [NSMutableDictionary dictionary];
		if (icon.length) prim[@"CFBundleIconFile"] = icon;
		if (iname.length) prim[@"CFBundleIconName"] = iname;
		p32(b, 484, LSDPlistUnit(db, @{ @"CFBundlePrimaryIcon": prim }));          /* NOT the flat form: ISBundleIcon reads CFBundlePrimaryIcon */
		if (icon.length) {
			NSString *rel = [@"Contents/Resources" stringByAppendingPathComponent: [icon.pathExtension isEqualToString: @"icns"] ? icon : [icon stringByAppendingPathExtension: @"icns"]];
			if ([[NSFileManager defaultManager] fileExistsAtPath: [real stringByAppendingPathComponent: rel]]) p32(b, 488, StringArray(db, @[ rel ]));
		}
	}
	NSMutableArray *acts = [NSMutableArray arrayWithObject: [@"NOTIFICATION#:" stringByAppendingString: bid]];
	for (id a in info[@"NSUserActivityTypes"]) if ([a isKindOfClass: [NSString class]]) [acts addObject: a];
	p32(b, 532, StringArray(db, acts));
	for (size_t i = 0, o[] = { 344, 348, 500, 520, 536 }; i < 5; i++) p32(b, o[i], ls_array(db, NULL, 0));
	b[544] = REVISION; p32(b, 560, (uint32_t)now);
	uint32_t unit = ls_unit(db, LS_T_BUNDLE, b, sizeof b);
	if (!unit) return 0;
	ls_bind(db, LS_T_BUNDLEIDBINDING, S(db, bid.lowercaseString), unit);
	ls_bind(db, LS_T_BUNDLENAMEBINDING, S(db, real.lastPathComponent.lowercaseString), unit);
	if ([info[@"CFBundleName"] length]) ls_bind(db, LS_T_BUNDLENAMEBINDING, S(db, info[@"CFBundleName"]), unit);
	for (NSString *a in acts) ls_bind(db, LS_T_ACTIVITYTYPEBINDING, S(db, a), unit);
	if (![real hasSuffix: @"/CoreTypes.bundle"]) {                                      /* CoreTypes' own types are written by LSDRegisterSystemTypes */
		uint32_t types = LSDRegisterBundleTypes(db, unit, real, info);                 /* before the claims: a claim may name a type the bundle declares */
		uint32_t claims = LSDRegisterClaims(db, unit, real, info);
		size_t len = 0; uint8_t *rec = ls_unit_payload(db, LS_T_BUNDLE, unit, &len);
		if (rec && len >= 524) { if (claims) p32(rec, 500, claims); if (types) p32(rec, 504, types); }	/* Bundle.claims, Bundle.types */
	}
	uint32_t services = LSDRegisterServices(db, unit, info);
	if (services) { size_t len = 0; uint8_t *rec = ls_unit_payload(db, LS_T_BUNDLE, unit, &len); if (rec && len >= 524) p32(rec, 508, services); }	/* Bundle.services */
	uint32_t plugs = RegisterPluginsOf(db, real, unit, container, 0);
	if (plugs) { size_t len = 0; uint8_t *rec = ls_unit_payload(db, LS_T_BUNDLE, unit, &len); if (rec && len >= 524) p32(rec, 520, plugs); }	/* Bundle.plugins */
	ls_set_sequence(db, seq);
	gUnitPaths[@(unit)] = path.stringByStandardizingPath;
	return unit;
}

NSUInteger LSDRegisterApplicationsIn(ls_db *db, NSArray<NSString *> *dirs, uint32_t container)
{
	NSUInteger n = 0;
	for (NSString *dir in dirs)
		for (NSString *name in [[NSFileManager defaultManager] contentsOfDirectoryAtPath: dir error: NULL])
			if ([name.pathExtension isEqualToString: @"app"] && LSDRegisterApplication(db, [dir stringByAppendingPathComponent: name], container)) n++;
	return n;
}

/* The seeding of a new database, in the order of the Mac's -[LSDatabaseBuilder findAndRegisterApplicationBundles:] (LaunchServices 26.7.2, decompiled;
 * research/docs/LAUNCHSERVICES-WIRE.md 12): the search paths of +[LSDatabaseBuilder searchPathsForDomain:] for the system domain (8), the local domain (2),
 * then /System/Applications and the two Cryptex paths, then the user domain (1).  kDirectories is { CoreServices (10), Applications (1), Developer
 * applications (3, system and local only), Library/ScriptingAdditions, Library/Services (not for the user), Library/Input Methods }; only paths that exist
 * are kept, each visited once.  Every path is scanned as ApplyScanPath does: a bundle is registered and not entered; a package or a symbolic link is not
 * entered; any other directory is entered, to any depth.  (Domains 0x40 and 0x1000 are asked too; pearOS has nothing there.) */
static NSArray<NSString *> *SeedRoots(void)
{
	/* the sysdir search paths of the Mac (sysdir_start_search_path_enumeration, research/tools/launchservices/probes/sysdirs.m on macOS 26.7.2) */
	NSString *home = NSHomeDirectory();
	NSMutableArray *r = [NSMutableArray arrayWithArray: @[
		@"/System/Library/CoreServices", @"/System/Cryptexes/App/System/Library/CoreServices",		/* system: CoreServices (10) */
		@"/System/Applications", @"/System/Cryptexes/App/System/Applications",				/* Applications (1) */
		@"/Developer/Applications",									/* Developer applications (3) */
		@"/System/Library/ScriptingAdditions", @"/System/Cryptexes/App/System/Library/ScriptingAdditions",	/* Library (5) + the three names */
		@"/System/Library/Services", @"/System/Cryptexes/App/System/Library/Services",
		@"/System/Library/Input Methods", @"/System/Cryptexes/App/System/Library/Input Methods",
		@"/Applications", @"/Developer/Applications",							/* local: no CoreServices */
		@"/Library/ScriptingAdditions", @"/Library/Services", @"/Library/Input Methods",
		@"/System/Applications", @"/System/Cryptexes/App/System/Applications", @"/System/Cryptexes/App/System/Library/CoreServices" ]];
	if (home.length) [r addObjectsFromArray: @[ [home stringByAppendingPathComponent: @"Applications"],	/* user: no developer applications, no Services */
		[home stringByAppendingPathComponent: @"Library/ScriptingAdditions"], [home stringByAppendingPathComponent: @"Library/Input Methods"] ]];
	if (getenv("LSD_SEED_ROOTS")) r = [NSMutableArray arrayWithArray: [@(getenv("LSD_SEED_ROOTS")) componentsSeparatedByString: @":"]];	/* tests: other roots than the system's */
	NSMutableArray *out = [NSMutableArray array];
	for (NSString *p in r) { NSString *s = p.stringByStandardizingPath; BOOL dir = NO;
		if ([[NSFileManager defaultManager] fileExistsAtPath: s isDirectory: &dir] && dir && ![out containsObject: s]) [out addObject: s]; }
	return out;
}

static NSUInteger ScanPath(ls_db *db, NSString *path, uint32_t container, NSMutableSet *visited, int depth)
{
	NSFileManager *fm = [NSFileManager defaultManager];
	NSDictionary *a = [fm attributesOfItemAtPath: path error: NULL];
	if (!a || depth > 64 || [visited containsObject: path]) return 0;
	[visited addObject: path];
	if (depth > 0 && [a[NSFileType] isEqual: NSFileTypeSymbolicLink]) return 0;
	if (![a[NSFileType] isEqual: NSFileTypeDirectory]) return 0;
	NSString *ext = path.pathExtension;
	if ([ext isEqualToString: @"app"] || [ext isEqualToString: @"service"]) {				/* a .service is an application bundle too */
		if (!db) { LSDNoteExecutable(path); return 0; }					/* collecting pass */
		return LSDRegisterApplication(db, path, container) ? 1 : 0;
	}
	if (depth > 0 && ext.length) return 0;			/* a package (a bundle that is not an application: not yet in our database) */
	NSUInteger n = 0;
	for (NSString *name in [[fm contentsOfDirectoryAtPath: path error: NULL] sortedArrayUsingSelector: @selector(compare:)])
		if (![name hasPrefix: @"."]) n += ScanPath(db, [path stringByAppendingPathComponent: name], container, visited, depth + 1);
	return n;
}

NSUInteger LSDSeedApplications(ls_db *db, uint32_t container, NSMutableSet *visited)
{
	NSUInteger n = 0;
	NSMutableSet *seen = [NSMutableSet set];
	for (NSString *root in SeedRoots()) ScanPath(NULL, root, container, seen, 0);			/* first pass: which identifiers have a bundle that can run */
	for (NSString *root in SeedRoots()) n += ScanPath(db, root, container, visited, 0);
	return n;
}
