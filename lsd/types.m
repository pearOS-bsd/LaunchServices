/* The uniform types of the system in the Launch Services database: what the Mac's lsd writes when it registers CoreTypes.bundle (_LSRegisterTypeDeclarationsCommon ->
 * __UTTypeAddWithDeclarationDictionary -> __UTTypeAdd, __LSBindableActivate, __UTUpdateActiveTypeForIdentifier of LaunchServices 26.7.2, decompiled):
 *   Type record (68 bytes, units of table 20):  w0 key  w1 1  w2 flags (bit 0 = active)  w3 UTI (string)  w5 Bundle unit  w6 LocalizedString of UTTypeDescription
 *   w10 PropertyList of UTTypeIcons  w11 delegate path (the bundle of
 *   Contents/Library that declares it, relative, with a slash)  w13 BindingList of UTTypeTagSpecification  w14 BindingList of UTTypeConformsTo (class = UTI)
 *   w15 UTTypeReferenceURL (string)
 *   bindings: UTIBinding[UTI] += type;  tag bindings (ExtensionBinding, OSTypeBinding, MIMEBinding, NSPasteboardBinding, DeviceModelCodeBinding, BluetoothVendor...) += type;
 *   UTIBinding[parent] += (type | 3) for every UTI the type conforms to.
 * Without these records every UTType call of every Mac application finds nothing (the type of "a.txt" is "dyn.ah62d4rv4ge81k8dy", UTTypeConformsTo says no, the icon recipe
 * draws a blank page).  Our own code (BSD-2-Clause). */
#import <Foundation/Foundation.h>
#import <string.h>
#import "../store/lsdb.h"
#import "apps.h"

static void p32(uint8_t *b, size_t o, uint32_t v) { memcpy(b + o, &v, 4); }
static uint32_t S(ls_db *db, NSString *s) { return s.length ? ls_string(db, s.UTF8String) : 0; }

typedef struct { NSString *tag; uint32_t table; BOOL fold; } TagClass;
static const TagClass kTags[] = {            /* the binding classes in the order the Mac's lsd reads UTTypeTagSpecification */
	{ @"public.filename-extension", LS_T_EXTENSIONBINDING, YES }, { @"com.apple.ostype", LS_T_OSTYPEBINDING, NO }, { @"public.mime-type", LS_T_MIMEBINDING, YES },
	{ @"com.apple.nspboard-type", 80, NO }, { @"com.apple.device-model-code", 84, NO }, { @"public.bluetooth-vendor-product-id", 88, NO } };

static NSArray<NSString *> *Strings(id v)
{
	if ([v isKindOfClass: [NSString class]]) return @[ v ];
	NSMutableArray *a = [NSMutableArray array];
	if ([v isKindOfClass: [NSArray class]]) for (id x in v) if ([x isKindOfClass: [NSString class]] && [x length]) [a addObject: x];
	return a;
}

/* BindingList = u32 n, then n x { u32 class (string id of the class name), u32 count, count x u32 value (string ids) } */
uint32_t LSDBindingList(ls_db *db, NSArray<NSString *> *classes, NSArray<NSArray<NSString *> *> *values, NSArray<NSNumber *> *folds)
{
	NSMutableData *d = [NSMutableData dataWithLength: 4]; uint32_t n = 0;
	for (NSUInteger i = 0; i < classes.count; i++) {
		if (!values[i].count) continue;
		uint32_t h[2] = { S(db, classes[i]), (uint32_t)values[i].count };
		[d appendBytes: h length: 8];
		for (NSString *v in values[i]) { uint32_t id = S(db, folds[i].boolValue ? v.lowercaseString : v); [d appendBytes: &id length: 4]; }
		n++;
	}
	if (!n) return 0;
	memcpy(d.mutableBytes, &n, 4);
	return ls_unit(db, LS_T_BINDINGLIST, d.bytes, d.length);
}

/* the localized descriptions: InfoPlist.loctable of the bundle (language -> { English description -> text }), plus the English text itself */
static uint32_t Description(ls_db *db, NSString *desc, NSDictionary *loctable)
{
	if (!desc.length) return 0;
	NSMutableDictionary<NSString *, NSString *> *by = [NSMutableDictionary dictionary];
	for (NSString *lang in loctable) { NSDictionary *t = loctable[lang]; id v = [t isKindOfClass: [NSDictionary class]] ? t[desc] : nil; if ([v isKindOfClass: [NSString class]] && [v length]) by[lang] = v; }
	if (!by[@"en"]) by[@"en"] = desc;
	NSArray *langs = [[by allKeys] sortedArrayUsingSelector: @selector(compare:)];
	uint32_t lids[128], vids[128]; size_t n = 0;
	for (NSString *l in langs) if (n < 128) { lids[n] = S(db, l); vids[n] = S(db, by[l]); n++; }
	uint8_t u[12] = { 0 };
	p32(u, 0, ls_array(db, lids, n)); p32(u, 4, ls_array(db, vids, n));
	return ls_unit(db, LS_T_LOCALIZEDSTRING, u, sizeof u);
}

static uint32_t gKey;
uint32_t LSDNextKey(void) { return ++gKey; }          /* the key counter claims, types and services share (CSBindableKeyMapNextKey) */
static NSMutableSet<NSString *> *gDeclared;          /* UTIs that have a Type record in this database */

static uint32_t AddType(ls_db *db, NSDictionary *d, uint32_t bundle, NSDictionary *loctable, uint32_t flags, NSString *delegate)
{
	NSString *uti = d[@"UTTypeIdentifier"];
	if (![uti isKindOfClass: [NSString class]] || !uti.length) return 0;
	NSString *low = uti.lowercaseString;
	NSMutableArray *cls = [NSMutableArray array], *vals = [NSMutableArray array], *folds = [NSMutableArray array];
	NSDictionary *tags = [d[@"UTTypeTagSpecification"] isKindOfClass: [NSDictionary class]] ? d[@"UTTypeTagSpecification"] : nil;
	for (size_t i = 0; i < sizeof kTags / sizeof kTags[0]; i++) { [cls addObject: kTags[i].tag]; [vals addObject: Strings(tags[kTags[i].tag])]; [folds addObject: @(kTags[i].fold)]; }
	uint32_t tagList = LSDBindingList(db, cls, vals, folds);
	NSArray<NSString *> *parents = Strings(d[@"UTTypeConformsTo"]);
	uint32_t confList = LSDBindingList(db, @[ @"com.apple.uniform-type-identifier" ], @[ parents ], @[ @YES ]);
	uint8_t r[68] = { 0 };
	p32(r, 0, LSDNextKey()); p32(r, 4, 1);
	p32(r, 8, flags | ([d[@"UTTypeIsWildcard"] boolValue] ? 0x200 : 0));   /* bit 0 active, 0x10 exported (the Mac: 0x11 for an exported type of an application, 0x01 imported) */
	p32(r, 12, S(db, low));
	p32(r, 20, bundle);
	p32(r, 24, Description(db, [d[@"UTTypeDescription"] isKindOfClass: [NSString class]] ? d[@"UTTypeDescription"] : nil, loctable));
	if ([d[@"UTTypeIcons"] isKindOfClass: [NSDictionary class]]) p32(r, 40, LSDPlistUnit(db, d[@"UTTypeIcons"]));
	if ([d[@"UTTypeReferenceURL"] isKindOfClass: [NSString class]]) p32(r, 60, S(db, d[@"UTTypeReferenceURL"]));
	if (delegate) p32(r, 44, S(db, delegate));
	p32(r, 52, tagList); p32(r, 56, confList);
	uint32_t u = ls_unit(db, LS_T_TYPE, r, sizeof r);
	if (!u) return 0;
	ls_bind(db, LS_T_UTIBINDING, S(db, low), u);
	for (size_t i = 0; i < sizeof kTags / sizeof kTags[0]; i++) for (NSString *v in vals[i]) ls_bind(db, kTags[i].table, S(db, kTags[i].fold ? v.lowercaseString : v), u);
	for (NSString *p in parents) ls_bind(db, LS_T_UTIBINDING, S(db, p.lowercaseString), u | 3);
	return u;
}

/* The types of the system table that no bundle on this system declares.  On a Mac they come from Apple's applications, extensions and
 * plug-ins (their Info.plists); uti_table.json, installed beside CoreTypes' own declarations, lists them.  PEAR_UTI_TABLE names
 * another file (tests). */
static NSArray<NSDictionary *> *TableTypes(NSString *root)
{
	const char *other = getenv("PEAR_UTI_TABLE");
	NSData *data = [NSData dataWithContentsOfFile: other ? @(other) : [root stringByAppendingPathComponent: @"Contents/Resources/uti_table.json"]];
	NSDictionary *table = data ? [NSJSONSerialization JSONObjectWithData: data options: 0 error: NULL] : nil;
	static const struct { NSString *key, *cls; } classes[] = { { @"ext", @"public.filename-extension" }, { @"ostype", @"com.apple.ostype" },
		{ @"mime", @"public.mime-type" }, { @"pboard", @"com.apple.nspboard-type" }, { @"model", @"com.apple.device-model-code" },
		{ @"bt", @"public.bluetooth-vendor-product-id" } };
	NSMutableArray *out = [NSMutableArray array];
	for (NSDictionary *t in table[@"types"]) {
		NSMutableDictionary *tags = [NSMutableDictionary dictionary];
		for (size_t i = 0; i < sizeof classes / sizeof classes[0]; i++)
			if ([t[@"tags"][classes[i].key] count]) tags[classes[i].cls] = t[@"tags"][classes[i].key];
		NSMutableDictionary *d = [NSMutableDictionary dictionaryWithObject: tags forKey: @"UTTypeTagSpecification"];
		if (t[@"uti"]) d[@"UTTypeIdentifier"] = t[@"uti"];
		if (t[@"conforms"]) d[@"UTTypeConformsTo"] = t[@"conforms"];
		if (t[@"desc"]) d[@"UTTypeDescription"] = t[@"desc"];
		if ([t[@"icon"] isKindOfClass: [NSDictionary class]]) d[@"UTTypeIcons"] = t[@"icon"];
		if ([t[@"flags"] containsObject: @"is-wildcard"]) d[@"UTTypeIsWildcard"] = @YES;
		[out addObject: d];
	}
	return out;
}

NSUInteger LSDRegisterSystemTypes(ls_db *db, uint32_t container)
{
	NSString *root = @"/System/Library/CoreServices/CoreTypes.bundle";
	[gDeclared removeAllObjects];                                  /* a new database */
	uint32_t bundle = LSDRegisterApplication(db, root, container);
	if (!bundle) return 0;
	NSMutableArray<NSString *> *plists = [NSMutableArray arrayWithObject: [root stringByAppendingPathComponent: @"Contents/Info.plist"]];
	NSString *lib = [root stringByAppendingPathComponent: @"Contents/Library"];
	for (NSString *n in [[[NSFileManager defaultManager] contentsOfDirectoryAtPath: lib error: NULL] sortedArrayUsingSelector: @selector(compare:)])
		if ([n.pathExtension isEqualToString: @"bundle"]) {
			/* some are flat bundles, with Info.plist at the top (RawCameraTypes.bundle) */
			NSString *b = [lib stringByAppendingPathComponent: n], *deep = [b stringByAppendingPathComponent: @"Contents/Info.plist"];
			[plists addObject: [[NSFileManager defaultManager] fileExistsAtPath: deep] ? deep : [b stringByAppendingPathComponent: @"Info.plist"]];
		}
	NSDictionary *loc = [NSDictionary dictionaryWithContentsOfFile: [root stringByAppendingPathComponent: @"Contents/Resources/InfoPlist.loctable"]];
	NSMutableArray<NSNumber *> *units = [NSMutableArray array]; NSMutableSet *seen = [NSMutableSet set];
	for (NSString *pl in plists) @autoreleasepool {
		NSDictionary *info = [NSDictionary dictionaryWithContentsOfFile: pl];
		for (NSString *key in @[ @"UTExportedTypeDeclarations", @"UTImportedTypeDeclarations" ]) for (NSDictionary *d in info[key]) {
			if (![d isKindOfClass: [NSDictionary class]]) continue;
			NSString *uti = d[@"UTTypeIdentifier"]; if (![uti isKindOfClass: [NSString class]] || [seen containsObject: uti.lowercaseString]) continue;
			uint32_t u = AddType(db, d, bundle, loc, 1, [pl hasPrefix: lib] ? [[pl substringFromIndex: lib.length + 1].pathComponents.firstObject stringByAppendingString: @"/"] : nil);
			if (u) { [seen addObject: uti.lowercaseString]; [units addObject: @(u)]; if (!gDeclared) gDeclared = [NSMutableSet set]; [gDeclared addObject: uti.lowercaseString]; }
		}
	}
	for (NSDictionary *d in TableTypes(root)) @autoreleasepool {
		NSString *uti = d[@"UTTypeIdentifier"]; if (![uti isKindOfClass: [NSString class]] || [seen containsObject: uti.lowercaseString]) continue;
		uint32_t u = AddType(db, d, bundle, loc, 1, nil);
		if (u) { [seen addObject: uti.lowercaseString]; [units addObject: @(u)]; if (!gDeclared) gDeclared = [NSMutableSet set]; [gDeclared addObject: uti.lowercaseString]; }
	}
	uint32_t ids[units.count + 1]; for (NSUInteger i = 0; i < units.count; i++) ids[i] = units[i].unsignedIntValue;
	size_t len = 0; uint8_t *rec = ls_unit_payload(db, LS_T_BUNDLE, bundle, &len);
	if (rec && len >= 508) p32(rec, 504, ls_array(db, ids, units.count));                        /* Bundle.types */
	return units.count;
}

/* The type declarations of an application (UTExportedTypeDeclarations, UTImportedTypeDeclarations of its Info.plist): Type records like the Mac's lsd writes them for
 * ~/lsq/ClaimProbe2.app (flags 0x11 exported / 0x01 imported, w5 the declaring Bundle); a UTI that has a Type record already (the system's) is not declared again.
 * Returns the Bundle.types array unit (0 when there is none). */
uint32_t LSDRegisterBundleTypes(ls_db *db, uint32_t bundle, NSString *real, NSDictionary *info)
{
	NSMutableArray<NSNumber *> *units = [NSMutableArray array];
	NSDictionary *loc = nil;
	for (NSString *key in @[ @"UTExportedTypeDeclarations", @"UTImportedTypeDeclarations" ]) {
		id list = info[key]; if (![list isKindOfClass: [NSArray class]]) continue;
		for (NSDictionary *d in list) {
			if (![d isKindOfClass: [NSDictionary class]]) continue;
			NSString *uti = d[@"UTTypeIdentifier"]; if (![uti isKindOfClass: [NSString class]] || !uti.length) continue;
			if (!gDeclared) gDeclared = [NSMutableSet set];
			if ([gDeclared containsObject: uti.lowercaseString]) continue;
			if (!loc) loc = [NSDictionary dictionaryWithContentsOfFile: [real stringByAppendingPathComponent: @"Contents/Resources/InfoPlist.loctable"]] ?: @{};
			uint32_t u = AddType(db, d, bundle, loc, [key hasPrefix: @"UTExported"] ? 0x11 : 0x01, nil);
			if (u) { [gDeclared addObject: uti.lowercaseString]; [units addObject: @(u)]; }
		}
	}
	if (!units.count) return 0;
	uint32_t ids[units.count]; for (NSUInteger i = 0; i < units.count; i++) ids[i] = units[i].unsignedIntValue;
	return ls_array(db, ids, units.count);
}
