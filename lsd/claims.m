/* Claim records: what an application says it can open.  The Mac's lsd writes one Claim unit per entry of CFBundleDocumentTypes and CFBundleURLTypes of the
 * Info.plist.  Layout (44 bytes = 11 u32), read from the store of a macOS 26.7.2 VM with lsregister -dump for ground truth: 675 claims decoded (flags, rank, roles of every
 * one match the dump), then three probe applications registered with lsregister -f (research/docs/LAUNCHSERVICES-WIRE.md 5.14 and "Claim records"):
 *    0 key       the next key shared by Claim, Type and Service records (CSBindableKeyMapNextKey), unique in the database
 *    4 u32 1     (260 claims of updated bundles hold a sequence number here)
 *    8 flags     0x01 apple-default  0x02 apple-default-no-override  0x04 apple-internal  0x08 package (LSTypeIsPackage)  0x10 legacy wildcard (extension "*")
 *                0x20 document type  0x40 URL type  0x80 private scheme  0x200 resolves iCloud conflicts (NSDocumentClass)  0x400 UTI wildcard (public.data)
 *                0x800 supports collaboration  0x1000 relative icon path  0x2000 default-apps claim
 *   12 rank|roles   low 16 bits rank (0 None, 1 Alternate, 2 Default, 3 Owner: LSHandlerRank), high 16 bits role mask (1 None, 2 Viewer, 4 Editor, 8 Shell, 16 Importer: CFBundleTypeRole)
 *   16 bundle    the Bundle unit that holds it
 *   20 name      LocalizedString of CFBundleTypeName / CFBundleURLName: (string "LSDefaultLocalizedValue", the name, 3); 0 without a name
 *   24 -         0   28 icon: string CFBundleTypeIconFile / CFBundleURLIconFile as written   32, 36: 0
 *   40 bindings  BindingList of what is claimed: LSItemContentTypes alone when there are UTIs (extensions, MIME and OS types are then ignored), else
 *                public.filename-extension (lower case, a leading dot is kept), com.apple.ostype (as written), public.mime-type (lower case);
 *                a URL type: public.url-scheme (lower case)
 * Bindings: UTIBinding[uti lower] / ExtensionBinding[ext] / OSTypeBinding[type] / MIMEBinding[mime] / URLSchemeBinding[scheme] += claim unit | 2 (a Type is | 3).
 * Bundle.claims (offset 500) is the array of the claim units.  Our own code (BSD-2-Clause). */
#import <Foundation/Foundation.h>
#import <string.h>
#import "../store/lsdb.h"
#import "apps.h"

static void p32(uint8_t *b, size_t o, uint32_t v) { memcpy(b + o, &v, 4); }
static uint32_t S(ls_db *db, NSString *s) { return s.length ? ls_string(db, s.UTF8String) : 0; }

static NSArray<NSString *> *Strings(id v)
{
	NSMutableArray *a = [NSMutableArray array];
	if ([v isKindOfClass: [NSArray class]]) for (id x in v) if ([x isKindOfClass: [NSString class]] && [x length]) [a addObject: x];
	return a;
}

static uint32_t Role(id v)
{
	NSString *s = [v isKindOfClass: [NSString class]] ? v : nil;
	if (!s) return 2;                                                       /* no role: Viewer */
	if ([s isEqualToString: @"Editor"]) return 4;
	if ([s isEqualToString: @"Shell"]) return 8;
	if ([s isEqualToString: @"None"]) return 1;
	if ([s isEqualToString: @"QLGenerator"] || [s isEqualToString: @"Importer"]) return 16;
	return 2;
}

static uint32_t Rank(id v)
{
	NSString *s = [v isKindOfClass: [NSString class]] ? v : nil;
	if ([s isEqualToString: @"Owner"]) return 3;
	if ([s isEqualToString: @"Alternate"]) return 1;
	if ([s isEqualToString: @"None"]) return 0;
	return 2;                                                               /* Default */
}

typedef struct { NSString *tag; uint32_t table; int fold; } Kind;
static const Kind kExt = { @"public.filename-extension", LS_T_EXTENSIONBINDING, 1 }, kOSType = { @"com.apple.ostype", LS_T_OSTYPEBINDING, 0 },
	kMIME = { @"public.mime-type", LS_T_MIMEBINDING, 1 }, kUTI = { @"com.apple.uniform-type-identifier", LS_T_UTIBINDING, 1 }, kScheme = { @"public.url-scheme", LS_T_URLSCHEMEBINDING, 1 };

static NSString *Key(Kind k, NSString *v) { return k.fold ? v.lowercaseString : v; }

/* one claim: name, role, rank, flags, what is claimed (per kind) and the icon */
static uint32_t AddClaim(ls_db *db, uint32_t bundle, NSString *name, uint32_t role, uint32_t rank, uint32_t flags, NSString *icon, const Kind *kinds, NSArray<NSString *> *const *vals, size_t n)
{
	NSMutableArray *cls = [NSMutableArray array], *vs = [NSMutableArray array], *fo = [NSMutableArray array];
	for (size_t i = 0; i < n; i++) { [cls addObject: kinds[i].tag]; [vs addObject: vals[i]]; [fo addObject: @(kinds[i].fold)]; }
	uint32_t list = LSDBindingList(db, cls, vs, fo);
	if (!list) return 0;
	uint8_t r[44] = { 0 };
	p32(r, 0, LSDNextKey()); p32(r, 4, 1); p32(r, 8, flags); p32(r, 12, (role << 16) | rank); p32(r, 16, bundle);
	if (name.length) {
		uint8_t u[12] = { 0 };
		p32(u, 0, S(db, @"LSDefaultLocalizedValue")); p32(u, 4, S(db, name)); p32(u, 8, 3);
		p32(r, 20, ls_unit(db, LS_T_LOCALIZEDSTRING, u, sizeof u));
	}
	p32(r, 28, S(db, icon));
	p32(r, 40, list);
	uint32_t unit = ls_unit(db, LS_T_CLAIM, r, sizeof r);
	if (!unit) return 0;
	for (size_t i = 0; i < n; i++) for (NSString *v in vals[i]) ls_bind(db, kinds[i].table, S(db, Key(kinds[i], v)), unit | 2);
	return unit;
}

uint32_t LSDRegisterClaims(ls_db *db, uint32_t bundle, NSString *real, NSDictionary *info)
{
	NSMutableArray<NSNumber *> *units = [NSMutableArray array];
	if (getenv("LSD_LOG")) fprintf(stderr, "lsd: claims of %s: %lu document types, %lu url types\n", real.UTF8String, (unsigned long)[info[@"CFBundleDocumentTypes"] count], (unsigned long)[info[@"CFBundleURLTypes"] count]);
	id docs = info[@"CFBundleDocumentTypes"], urls = info[@"CFBundleURLTypes"];
	if ([docs isKindOfClass: [NSArray class]]) for (NSDictionary *d in docs) {
		if (![d isKindOfClass: [NSDictionary class]]) continue;
		NSArray<NSString *> *utis = Strings(d[@"LSItemContentTypes"]), *exts = Strings(d[@"CFBundleTypeExtensions"]), *mimes = Strings(d[@"CFBundleTypeMIMETypes"]), *ostypes = Strings(d[@"CFBundleTypeOSTypes"]);
		Kind kinds[3]; NSArray<NSString *> *vals[3]; size_t n = 0;
		uint32_t flags = 0x20;
		if (utis.count) {
			kinds[0] = kUTI; vals[0] = utis; n = 1;
			for (NSString *u in utis) if ([u.lowercaseString isEqualToString: @"public.data"]) flags |= 0x400;
		} else {
			if (exts.count) { kinds[n] = kExt; vals[n++] = exts; }
			if (ostypes.count) { kinds[n] = kOSType; vals[n++] = ostypes; }
			if (mimes.count) { kinds[n] = kMIME; vals[n++] = mimes; }
			if ([exts containsObject: @"*"]) flags |= 0x10;
		}
		if (!n) continue;
		if ([d[@"LSTypeIsPackage"] boolValue]) flags |= 0x8;
		if ([d[@"NSDocumentClass"] isKindOfClass: [NSString class]]) flags |= 0x200;
		if ([d[@"LSIsAppleDefaultForType"] boolValue]) flags |= 0x1;            /* TextEdit's "Plain Text Document" in the Mac's store: 0x225 = apple-default | apple-internal | doc-type | resolves-icloud-conflicts */
		NSString *icon = [d[@"CFBundleTypeIconFile"] isKindOfClass: [NSString class]] ? d[@"CFBundleTypeIconFile"] : nil;
		NSString *name = [d[@"CFBundleTypeName"] isKindOfClass: [NSString class]] ? d[@"CFBundleTypeName"] : nil;
		uint32_t u = AddClaim(db, bundle, name, Role(d[@"CFBundleTypeRole"]), Rank(d[@"LSHandlerRank"]), flags, icon, kinds, vals, n);
		if (u) [units addObject: @(u)];
	}
	if ([urls isKindOfClass: [NSArray class]]) for (NSDictionary *d in urls) {
		if (![d isKindOfClass: [NSDictionary class]]) continue;
		NSArray<NSString *> *schemes = Strings(d[@"CFBundleURLSchemes"]);
		if (!schemes.count) continue;
		Kind k = kScheme; NSArray<NSString *> *v = schemes;
		NSString *icon = [d[@"CFBundleURLIconFile"] isKindOfClass: [NSString class]] ? d[@"CFBundleURLIconFile"] : nil;
		NSString *name = [d[@"CFBundleURLName"] isKindOfClass: [NSString class]] ? d[@"CFBundleURLName"] : nil;
		uint32_t u = AddClaim(db, bundle, name, Role(d[@"CFBundleTypeRole"]), Rank(d[@"LSHandlerRank"]), 0x40, icon, &k, &v, 1);
		if (u) [units addObject: @(u)];
	}
	if (!units.count) return 0;
	uint32_t ids[units.count]; for (NSUInteger i = 0; i < units.count; i++) ids[i] = units[i].unsignedIntValue;
	return ls_array(db, ids, units.count);
}

/* Service records: what an application offers in the Services menu (NSServices of its Info.plist), as _LSRegisterServices and LaunchServices::Service::Add of
 * LaunchServices 26.7.2 write them (decompiled; research/docs/LAUNCHSERVICES-WIRE.md "Service records").  44 bytes = 11 u32:
 *   0 bundle   4 _LSBundleLibraryDelegate   8 NSPortName   12 NSMessage   16 NSMenuItem.default   20 NSKeyEquivalent.default   24 NSUserData
 *   28 NSTimeout (-1 without one)   32 BindingList of NSSendTypes   36 of NSReturnTypes   40 flags (1 NSRestricted, 2 one of Apple's own services below)
 * A type that can be declared (not dynamic, with a dot, letters, digits, "." and "-") is listed as a uniform type, any other string as a pasteboard type. */
static NSString *Str(id v) { return [v isKindOfClass: [NSString class]] ? v : nil; }
static NSString *Default(id v) { return [v isKindOfClass: [NSDictionary class]] ? Str(v[@"default"]) : nil; }

static BOOL Declarable(NSString *t)
{
	/* _UTTypeIdentifierIsValid: a name without a dot (NSStringPboardType) is listed by the Mac as a pasteboard type */
	if (!t.length || [t.lowercaseString hasPrefix: @"dyn."] || [t rangeOfString: @"."].location == NSNotFound) return NO;
	for (NSUInteger i = 0; i < t.length; i++) {
		unichar c = [t characterAtIndex: i];
		if (c < 128 && !((c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c == '.' || c == '-')) return NO;
	}
	return YES;
}

static uint32_t TypeList(ls_db *db, id types)
{
	NSMutableArray *utis = [NSMutableArray array], *boards = [NSMutableArray array];
	for (NSString *t in Strings(types)) [(Declarable(t) ? utis : boards) addObject: t];
	/* the Mac's list is ordered by the string id of the class name */
	BOOL first = S(db, kUTI.tag) < S(db, @"com.apple.nspboard-type");
	return LSDBindingList(db, first ? @[ kUTI.tag, @"com.apple.nspboard-type" ] : @[ @"com.apple.nspboard-type", kUTI.tag ],
	    first ? @[ utis, boards ] : @[ boards, utis ], first ? @[ @YES, @NO ] : @[ @NO, @YES ]);
}

uint32_t LSDRegisterServices(ls_db *db, uint32_t bundle, NSDictionary *info)
{
	NSString *const own[][2] = {
		{ @"com.apple.BluetoothFileExchange", @"Send File To Bluetooth Device" },
		{ @"com.apple.ChineseTextConverterService", @"ChineseTextConverter/Convert Selected Simplified Chinese File" },
		{ @"com.apple.ChineseTextConverterService", @"ChineseTextConverter/Convert Selected Traditional Chinese File" },
		{ @"com.apple.FolderActionsSetup", @"Folder Actions Setup" },
		{ @"com.apple.ScriptEditor2", @"Script Editor/Get Result of AppleScript" },
		{ @"com.apple.ScriptEditor2", @"Script Editor/Run as AppleScript" },
		{ @"com.apple.finder", @"Finder/Open" },
		{ @"com.apple.systemuiserver", @"Open URL" } };
	id list = info[@"NSServices"];
	if (![list isKindOfClass: [NSArray class]]) return 0;
	NSString *bid = Str(info[@"CFBundleIdentifier"]);
	NSMutableArray<NSNumber *> *units = [NSMutableArray array];
	for (NSDictionary *d in list) {
		if (![d isKindOfClass: [NSDictionary class]]) continue;
		NSString *title = Default(d[@"NSMenuItem"]);
		uint32_t flags = 0;
		if ([d[@"NSRestricted"] respondsToSelector: @selector(boolValue)] && [d[@"NSRestricted"] boolValue]) flags = 1;
		else if (title && bid) for (size_t i = 0; i < sizeof own / sizeof own[0]; i++)
			if ([bid isEqualToString: own[i][0]] && [title isEqualToString: own[i][1]]) flags = 2;
		id t = d[@"NSTimeout"];
		int timeout = [t isKindOfClass: [NSString class]] || [t isKindOfClass: [NSNumber class]] ? [t intValue] : -1;
		uint8_t r[44] = { 0 };
		p32(r, 0, bundle);
		p32(r, 4, S(db, Str(d[@"_LSBundleLibraryDelegate"])));
		p32(r, 8, S(db, Str(d[@"NSPortName"])));
		p32(r, 12, S(db, Str(d[@"NSMessage"])));
		p32(r, 16, S(db, title));
		p32(r, 20, S(db, Default(d[@"NSKeyEquivalent"])));
		p32(r, 24, S(db, Str(d[@"NSUserData"])));
		p32(r, 28, (uint32_t)(timeout < 0 ? -1 : timeout));
		p32(r, 32, TypeList(db, d[@"NSSendTypes"]));
		p32(r, 36, TypeList(db, d[@"NSReturnTypes"]));
		p32(r, 40, flags);
		uint32_t unit = ls_unit(db, LS_T_SERVICE, r, sizeof r);
		if (unit) [units addObject: @(unit)];
	}
	if (!units.count) return 0;
	uint32_t ids[units.count]; for (NSUInteger i = 0; i < units.count; i++) ids[i] = units[i].unsignedIntValue;
	return ls_array(db, ids, units.count);
}
