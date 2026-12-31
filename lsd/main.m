/* lsd: the Launch Services database daemon (Mach service com.apple.lsd.mapdb, protocol _LSDReadProtocol), wire-compatible with macOS 26.7.2.
 * Protocol, replies and store format: research/docs/LAUNCHSERVICES-WIRE.md (github.com/pearOS-bsd/research).
 * The database is written by our own code (store/csstore.c, store/lsdb.c, lsd/apps.m) to the place the Mac uses:
 *   <DARWIN_USER_DIR>/com.apple.LaunchServices.dv/com.apple.LaunchServices-20971545-v2.csstore (DARWIN_USER_DIR ends in 0/)
 * and handed to every client by getServerStoreNonBlockingWithCompletionHandler: as the Mac's lsd does (an _CSStore whose XPC representation is the
 * whole file, and the FSNode of the file).  The interface and the classes on the wire (_CSStore, FSNode) come from CoreServices at run time.
 * Our own code (BSD-2-Clause). */
#import <Foundation/Foundation.h>
#import <objc/message.h>
#import <dlfcn.h>
#import <sys/stat.h>
#import <unistd.h>
#import "../store/lsdb.h"
#import "apps.h"
#import "handlers.h"

extern uint32_t notify_post(const char *name);

#define MSG(T, ...) ((T (*)(__VA_ARGS__))objc_msgSend)

static void Log(NSString *fmt, ...) NS_FORMAT_FUNCTION(1, 2);
static void Log(NSString *fmt, ...)
{
	if (!getenv("LSD_LOG")) return;
	va_list a; va_start(a, fmt); NSString *s = [[NSString alloc] initWithFormat: fmt arguments: a]; va_end(a);
	fprintf(stderr, "lsd: %s\n", s.UTF8String);
}

static NSError *OSStatusError(int code, NSString *message)
{
	return [NSError errorWithDomain: NSOSStatusErrorDomain code: code userInfo: message ? @{ @"_LSErrorMessage": message } : nil];
}

/* the database file: where the Mac keeps it, one per user */
static NSString *StorePath(void)
{
	char buf[1024];
	if (getenv("LSD_STORE")) return @(getenv("LSD_STORE"));            /* tests on a Mac, where the real directory is the data vault of Apple's lsd */
	NSString *dir = confstr(_CS_DARWIN_USER_DIR, buf, sizeof buf) ? [@(buf) stringByAppendingPathComponent: @"com.apple.LaunchServices.dv"] : @"/var/db/lsd";
	[[NSFileManager defaultManager] createDirectoryAtPath: dir withIntermediateDirectories: YES attributes: @{ NSFilePosixPermissions: @0755 } error: NULL];
	return [dir stringByAppendingPathComponent: [NSString stringWithFormat: @"com.apple.LaunchServices-%u-v2.csstore", LS_SCHEMA_VERSION]];
}

/* the UUID and sequence of a database we wrote before (our layout: the DB Header table is the first table unit, its extra bytes at 0xb4); the UUID stays, the sequence goes on */
static BOOL ReadPrevious(NSString *path, uint8_t uuid[16], uint64_t *seq)
{
	NSData *d = [NSData dataWithContentsOfFile: path options: NSDataReadingMappedIfSafe error: NULL];
	const uint8_t *p = d.bytes;
	uint32_t magic, schema;
	if (d.length < 0xb4 + 0xc0) return NO;
	memcpy(&magic, p, 4); memcpy(&schema, p + 0xb4, 4);
	if (magic != 0x6c736462 || schema != LS_SCHEMA_VERSION) return NO;
	memcpy(seq, p + 0xb4 + 0x80, 8); memcpy(uuid, p + 0xb4 + 0x88, 16);
	return YES;
}

@interface LSDReadService : NSObject <NSXPCListenerDelegate>
@property (copy) NSString *storePath;
@property (strong) NSMutableDictionary<NSString *, id> *state; /* what com.apple.lsd.modifydb changed and every rebuild applies again (store.lsdstate) */
@property (assign) uint64_t sequence;
@property (assign) BOOL serving;                                 /* clients exist: tell them of a new database */
- (BOOL)writeDatabase;
- (void)loadState;
- (BOOL)saveState;
- (NSMutableArray *)stateList:(NSString *)key;
@end

@implementation LSDReadService
/* The Mac keeps these in its database, which survives restarts; lsd of pearOS builds the database again at each start, so it keeps them in a property list
 * next to the store: Registered and Unregistered (bundle paths), ExtensionPoints (dictionaries) and DroppedExtensionPoints ("identifier platform"). */
- (void)loadState
{
	NSData *d = [NSData dataWithContentsOfFile: [self.storePath stringByAppendingString: @".lsdstate"]];
	id plist = d ? [NSPropertyListSerialization propertyListWithData: d options: NSPropertyListMutableContainers format: NULL error: NULL] : nil;
	self.state = [plist isKindOfClass: [NSMutableDictionary class]] ? plist : [NSMutableDictionary dictionary];
}
- (NSMutableArray *)stateList:(NSString *)key
{
	if (![self.state[key] isKindOfClass: [NSMutableArray class]]) self.state[key] = [NSMutableArray array];
	return self.state[key];
}
- (BOOL)saveState
{
	NSData *d = [NSPropertyListSerialization dataWithPropertyList: self.state format: (NSPropertyListFormat)200 options: 0 error: NULL];
	return [d writeToFile: [self.storePath stringByAppendingString: @".lsdstate"] atomically: YES];
}

/* One build at a time.  NSXPC calls the two services of this program from a queue per connection, so two clients that register bundles at login call this at
 * once, and the builder has global state (extension points, plug-in UUIDs, executables): without the lock lsd died in malloc (abort in a CFDictionary rehash). */
- (BOOL)writeDatabase
{
	@synchronized (self) { return [self buildDatabase]; }
}

- (BOOL)buildDatabase
{
	ls_db_info in = { .system_version = { 26, 7, 2, 0 }, .build = "25G332", .model = "/iMac19,1", .xcode = "2416", .created = (uint32_t)time(NULL) };
	uint64_t seq = 0;
	if (ReadPrevious(self.storePath, in.uuid, &seq)) in.sequence = seq + 1;
	else { [[NSUUID UUID] getUUIDBytes: in.uuid]; in.sequence = 1; }
	ls_db *db = ls_db_new(&in);
	if (!db) return NO;
	LSDLoadKeptPluginUUIDs(self.storePath);
	LSDResetUnits([NSSet setWithArray: [self stateList: @"Unregistered"]]);
	LSDDropExtensionPoints([NSSet setWithArray: [self stateList: @"DroppedExtensionPoints"]]);
	/* the applications of the system, registered when the database is made (the Mac's lsd seeds its database the same way) */
	uint32_t container = LSDVolumeContainer(db);
	NSMutableSet *visited = [NSMutableSet set];
	NSUInteger npoints = LSDRegisterFrameworkExtensionPoints(db);
	LSDRegisterClientExtensionPoints(db, [self stateList: @"ExtensionPoints"]);
	NSUInteger nexts = LSDRegisterSystemExtensions(db, container);
	Log(@"%lu extension points, %lu system extensions registered", (unsigned long)npoints, (unsigned long)nexts);
	NSUInteger ntypes = LSDRegisterSystemTypes(db, container);
	Log(@"%lu system types registered", (unsigned long)ntypes);
	LSDResetExecutableNotes();
	NSArray<NSString *> *registered = [self stateList: @"Registered"];
	for (NSString *p in registered) LSDNoteExecutable(p);
	NSUInteger napps = LSDSeedApplications(db, container, visited);
	for (NSString *p in registered) if (![visited containsObject: p.stringByStandardizingPath] && LSDRegisterApplication(db, p, container)) napps++;	/* the seeded ones are in already */
	LSDLoadHandlers(db);	/* the user's default handlers, after the records that take the keys before them */
	in.sequence = ls_sequence(db);
	self.sequence = in.sequence;
	size_t n = 0;
	uint8_t *b = ls_db_build(db, &n);
	ls_db_free(db);
	if (!b) return NO;
	Log(@"%lu applications registered", (unsigned long)napps);
	NSData *d = [NSData dataWithBytesNoCopy: b length: n freeWhenDone: YES];
	NSString *tmp = [self.storePath stringByAppendingFormat: @".%d", getpid()];
	BOOL ok = [d writeToFile: tmp options: 0 error: NULL] && chmod(tmp.fileSystemRepresentation, 0644) == 0 && rename(tmp.fileSystemRepresentation, self.storePath.fileSystemRepresentation) == 0;
	if (ok) LSDSaveKeptPluginUUIDs(self.storePath);
	/* a running client keeps the database it has until this notification (_LSDatabaseNotificationCheck: a notify token on the name that
	 * -[_LSDefaults darwinNotificationNameForBaseName:optionalSessionKey:] makes) */
	if (ok && self.serving) {
		NSString *name = getuid() ? [NSString stringWithFormat: @"user.uid.%u.com.apple.LaunchServices.database", getuid()] : @"com.apple.LaunchServices.database";
		notify_post(name.UTF8String);
	}
	Log(@"database %@: %lu bytes, sequence %llu: %s", self.storePath, (unsigned long)n, (unsigned long long)in.sequence, ok ? "written" : "FAILED");
	return ok;
}

- (void)getServerStoreNonBlockingWithCompletionHandler:(void (^)(id, id, id, BOOL, NSError *))reply
{
	NSURL *url = [NSURL fileURLWithPath: self.storePath];
	NSError *e = nil;
	id store = MSG(id, id, SEL, id, NSError **)([NSClassFromString(@"_CSStore") alloc], sel_registerName("initWithContentsOfURL:error:"), url, &e);
	id node = MSG(id, id, SEL, id, unsigned, NSError **)([NSClassFromString(@"FSNode") alloc], sel_registerName("initWithURL:flags:error:"), url, 0, NULL);
	Log(@"server store: %@ %@", store ? @"sent" : e, node ? @"" : @"(no FSNode)");
	reply(store, node, nil, NO, store ? nil : e);
}
- (void)getSystemContentStoreWithCompletionHandler:(void (^)(id, id, NSError *))reply { reply(nil, nil, OSStatusError(-10814, @"no system content store")); }
- (void)getServerStatusWithCompletionHandler:(void (^)(unsigned))reply { reply(256); }
- (void)getSystemModeWithCompletionHandler:(void (^)(NSString *, NSError *))reply { reply(nil, nil); }
- (void)getPreferencesWithCompletionHandler:(void (^)(NSDictionary *, NSError *))reply { reply(@{}, nil); }
- (void)getSettingsStoreConfigurationWithCompletionHandler:(void (^)(id, NSError *))reply { reply(nil, OSStatusError(-10814, @"no settings store")); }
- (void)getSelectedDeveloperDirectoryURLWithCompletionHandler:(void (^)(NSURL *))reply { reply(nil); }
- (void)getKernelPackageExtensionsWithCompletionHandler:(void (^)(NSArray *, NSError *))reply { reply(@[ @"app", @"bundle", @"framework", @"plugin", @"kext" ], nil); }
- (void)getApplicationCategoryIdentifiersSetWithCompletionHandler:(void (^)(NSSet *, NSError *))reply { reply([NSSet set], nil); }
- (void)getSessionLanguagesForImproperlyLocalizedProcessWithCompletionHandler:(void (^)(NSArray *))reply { reply(@[]); }
- (void)getEligibilityAnswerForDomain:(unsigned long long)domain withCompletionHandler:(void (^)(NSNumber *, NSError *))reply { reply(nil, OSStatusError(-50, [NSString stringWithFormat: @"Can't ask to evaluate domain %llu", domain])); }
- (void)getCurrentApplicationDefaultInfoForCategory:(unsigned long long)category completion:(void (^)(id, NSError *))reply { reply(nil, OSStatusError(-10814, nil)); }
- (void)mapBundleIdentifiers:(NSSet *)ids orMachOUUIDs:(NSSet *)uuids completionHandler:(void (^)(NSArray *, NSArray *, NSError *))reply { reply(nil, nil, OSStatusError(-54, @"required entitlement missing")); }
- (void)mapPlugInBundleIdentifiersToContainingBundleIdentifiers:(NSSet *)ids completionHandler:(void (^)(NSDictionary *, NSError *))reply { reply(nil, OSStatusError(-54, @"required entitlement missing")); }
- (void)getRedactedAppexRecordForSystemAppexWithUUID:(NSUUID *)u node:(id)node bundleIdentifier:(NSString *)b platform:(unsigned)p completionHandler:(void (^)(id, NSError *))reply { reply(nil, OSStatusError(-10814, nil)); }
- (void)getRedactedPluginProxyForSystemAppexWithUUID:(NSUUID *)u node:(id)node bundleIdentifier:(NSString *)b platform:(unsigned)p completionHandler:(void (^)(id, NSError *))reply { reply(nil, OSStatusError(-10814, nil)); }

- (BOOL)listener:(NSXPCListener *)listener shouldAcceptNewConnection:(NSXPCConnection *)c
{
	NSXPCInterface *i = MSG(id, id, SEL)(NSClassFromString(@"_LSDReadService"), sel_registerName("XPCInterface"));     /* the interface of CoreServices: the class sets of the Mac exactly */
	if (!i) return NO;
	c.exportedInterface = i;
	c.exportedObject = self;
	[c resume];
	Log(@"connection");
	return YES;
}
@end

/* com.apple.lsd.modifydb (_LSDModifyProtocol, research/docs/LAUNCHSERVICES-WIRE.md 2.2 and "modifydb"): registration and unregistration of bundles and
 * extension points are kept (store.lsdstate) and the database rebuilt (the next getServerStore... returns the new store, its sequence bumped); default
 * handlers and application preferences go to the Mac's files (handlers.m).  The error codes are the ones Apple's lsd gives an unentitled client
 * (test/modify_probe.m).  The calls of the iOS installer (post-(un)installation, personas, SINF) are refused. */
@interface LSDModifyService : NSObject <NSXPCListenerDelegate>
@property (weak) LSDReadService *db;
@end
@implementation LSDModifyService
static int Caller(void)	/* the pid of the client of the message being served (the open header tree declares neither method) */
{
	id c = MSG(id, id, SEL)(NSClassFromString(@"NSXPCConnection"), sel_registerName("currentConnection"));
	return c ? MSG(int, id, SEL)(c, sel_registerName("processIdentifier")) : 0;
}

- (void)registerItemInfo:(id)info alias:(NSData *)alias diskImageAlias:(NSData *)dia bundleURL:(NSURL *)url installationPlist:(NSDictionary *)plist completionHandler:(void (^)(BOOL, unsigned, NSArray *, BOOL, NSError *))reply
{
	NSString *path = url.path.stringByStandardizingPath;
	BOOL ok = NO;
	if (path.length && [[NSFileManager defaultManager] fileExistsAtPath: [path stringByAppendingPathComponent: @"Contents/Info.plist"]]) {
		@synchronized (self.db) {		/* the state is read by the build */
			if (![[self.db stateList: @"Registered"] containsObject: path]) [[self.db stateList: @"Registered"] addObject: path];
			[[self.db stateList: @"Unregistered"] removeObject: path];
			[self.db saveState];
			ok = [self.db writeDatabase];
		}
	}
	Log(@"modify: registerItemInfo %@: %s (sequence %llu)", path, ok ? "registered" : "not a bundle", (unsigned long long)self.db.sequence);
	reply(ok, (unsigned)self.db.sequence, nil, NO, ok ? nil : OSStatusError(-10811, nil));
}
- (void)unregisterBundleUnit:(unsigned)unit options:(unsigned)o completionHandler:(void (^)(BOOL, NSError *))reply
{
	int status = unit ? -9499 : -50;		/* as the Mac: no unit -50, an unknown one -9499 */
	@synchronized (self.db) {
		NSString *path = unit ? LSDBundlePathOfUnit(unit) : nil;
		Log(@"modify: unregisterBundleUnit %u: %@", unit, path);
		if (path) {
			[[self.db stateList: @"Registered"] removeObject: path];
			if (![[self.db stateList: @"Unregistered"] containsObject: path]) [[self.db stateList: @"Unregistered"] addObject: path];
			status = [self.db saveState] && [self.db writeDatabase] ? 0 : -10813;
		}
	}
	reply(status == 0, status ? OSStatusError(status, nil) : nil);
}
- (void)registerContainerURL:(NSURL *)url completionHandler:(void (^)(unsigned, NSError *))reply { Log(@"modify: registerContainerURL %@", url); reply(4, nil); }
/* the Mac's lsd answers with the 24-byte Container record of the volume, current state (captured: 13000100 c42ab430 67456400 00000000 04000000 00000000 for unit 4);
 * ours: the same layout computed for "/" (LSDContainerRecord, state 1 = mounted) */
- (void)updateContainerUnit:(unsigned)unit completionHandler:(void (^)(NSData *, NSError *))reply { Log(@"modify: updateContainerUnit %u", unit); uint8_t rec[24]; LSDContainerRecord(rec); reply([NSData dataWithBytes: rec length: sizeof rec], nil); }
- (void)removeContainer:(unsigned)unit { Log(@"modify: removeContainer %u", unit); }
- (void)registerExtensionPoint:(NSString *)n platform:(unsigned)p declaringURL:(NSURL *)u withInfo:(NSDictionary *)i completionHandler:(void (^)(BOOL, NSError *))reply
{
	Log(@"modify: registerExtensionPoint %@ (%u)", n, p);
	if (!n.length || !i) { reply(NO, OSStatusError(-50, nil)); return; }
	BOOL ok;
	@synchronized (self.db) {
		[self forgetExtensionPoint: n platform: p];
		[[self.db stateList: @"DroppedExtensionPoints"] removeObject: [NSString stringWithFormat: @"%@ %u", n, p]];
		NSMutableDictionary *point = [NSMutableDictionary dictionaryWithDictionary: @{ @"name": n, @"platform": @(p), @"info": i }];
		point[@"path"] = u.path;
		[[self.db stateList: @"ExtensionPoints"] addObject: point];
		ok = [self.db saveState] && [self.db writeDatabase];
	}
	reply(ok, ok ? nil : OSStatusError(-10813, nil));
}
- (void)forgetExtensionPoint:(NSString *)n platform:(unsigned)p
{
	NSMutableArray<NSDictionary *> *points = (NSMutableArray<NSDictionary *> *)[self.db stateList: @"ExtensionPoints"];
	for (NSInteger k = (NSInteger)points.count - 1; k >= 0; k--)
		if ([points[k][@"name"] isEqual: n] && [points[k][@"platform"] unsignedIntValue] == p) [points removeObjectAtIndex: k];
}
- (void)unregisterExtensionPoint:(NSString *)n platform:(unsigned)p withVersion:(NSString *)v parentBundleUnit:(unsigned)b completionHandler:(void (^)(BOOL, NSError *))reply
{
	Log(@"modify: unregisterExtensionPoint %@ (%u)", n, p);
	if (!n.length) { reply(NO, OSStatusError(-50, nil)); return; }
	BOOL ok;
	@synchronized (self.db) {
		[self forgetExtensionPoint: n platform: p];
		NSString *key = [NSString stringWithFormat: @"%@ %u", n, p];
		if (![[self.db stateList: @"DroppedExtensionPoints"] containsObject: key]) [[self.db stateList: @"DroppedExtensionPoints"] addObject: key];
		ok = [self.db saveState] && [self.db writeDatabase];
	}
	reply(ok, ok ? nil : OSStatusError(-10813, nil));
}
- (void)performPostInstallationRegistration:(NSArray *)a personaUniqueStrings:(NSArray *)ps operationUUID:(NSUUID *)op reply:(void (^)(id, id, NSError *))reply { reply(nil, nil, OSStatusError(-54, nil)); }
- (void)performPostUninstallationUnregistrationOfBundleID:(NSString *)b operationUUID:(NSUUID *)op unregisterType:(unsigned)t precondition:(id)pre reply:(void (^)(id, NSError *))reply { reply(nil, OSStatusError(-54, nil)); }
- (void)performUpdateOfPersonasOfBundleIDs:(NSSet *)b toPersonaUniqueStrings:(NSSet *)p operationUUID:(NSUUID *)op reply:(void (^)(id, NSError *))reply { reply(nil, OSStatusError(-54, nil)); }
- (void)updateRecordForApp:(NSString *)b withSINF:(NSDictionary *)s iTunesMetadata:(NSDictionary *)i placeholderMetadata:(NSDictionary *)p sendNotification:(int)n operationUUID:(NSUUID *)op returnSaveToken:(BOOL)t completionHandler:(void (^)(BOOL, id, NSError *))reply { reply(NO, nil, OSStatusError(-54, nil)); }
/* the user's default handlers (handlers.m): the file is changed and the database rebuilt with its records */
- (void)changeHandlers:(int)status change:(BOOL (^)(void))change reply:(void (^)(BOOL, NSError *))reply
{
	if (!status) @synchronized (self) { if (!change() || ![self.db writeDatabase]) status = -10813; }
	reply(status == 0, status ? OSStatusError(status, nil) : nil);
}
- (void)setHandler:(NSString *)b version:(struct { unsigned char v[32]; })v forURLScheme:(NSString *)s completionHandler:(void (^)(BOOL, NSError *))reply
{
	Log(@"modify: setHandler %@ for scheme %@", b, s);
	[self changeHandlers: b.length && s.length ? LSDCanModifyDefaultHandler(Caller(), nil, s) : -50 change: ^BOOL { return LSDSetHandler(b, &v, 0xffffffffu, nil, s); } reply: reply];
}
- (void)setHandler:(NSString *)b version:(struct { unsigned char v[32]; })v roles:(unsigned)r forContentType:(NSString *)t completionHandler:(void (^)(BOOL, NSError *))reply
{
	Log(@"modify: setHandler %@ for type %@ roles %#x", b, t, r);
	[self changeHandlers: b.length && t.length ? LSDCanModifyDefaultHandler(Caller(), t, nil) : -50 change: ^BOOL { return LSDSetHandler(b, &v, r, t, nil); } reply: reply];
}
- (void)removeHandlerForURLScheme:(NSString *)s completionHandler:(void (^)(BOOL, NSError *))reply
{
	[self changeHandlers: s.length ? LSDCanModifyDefaultHandler(Caller(), nil, s) : -50 change: ^BOOL { return LSDRemoveHandlers(nil, s, 0xffffffffu); } reply: reply];
}
- (void)removeHandlerForContentType:(NSString *)t roles:(unsigned)r completionHandler:(void (^)(BOOL, NSError *))reply
{
	[self changeHandlers: t.length ? LSDCanModifyDefaultHandler(Caller(), t, nil) : -50 change: ^BOOL { return LSDRemoveHandlers(t, nil, r); } reply: reply];
}
- (void)removeAllHandlerPrefsForBundleID:(NSString *)b completionHandler:(void (^)(BOOL, NSError *))reply
{
	[self changeHandlers: b.length ? LSDCanRemoveHandlers(Caller()) : -50 change: ^BOOL { return LSDRemoveHandlersForBundle(b); } reply: reply];
}
- (void)removeAllHandlersWithCompletionHandler:(void (^)(BOOL, NSError *))reply
{
	[self changeHandlers: LSDCanRemoveHandlers(Caller()) change: ^BOOL { return LSDRemoveHandlersForBundle(nil); } reply: reply];
}
- (void)setPreferenceValue:(id)v forKey:(NSString *)k forApplicationAtURL:(NSURL *)u completionHandler:(void (^)(BOOL, NSError *))reply
{
	int status;
	@synchronized (self) { status = LSDSetPreference(Caller(), u, k, v); }
	Log(@"modify: setPreferenceValue %@ of %@: %d", k, u.path, status);
	reply(status == 0, status ? OSStatusError(status, nil) : nil);
}
- (void)setPreferenceValueForCallingApplication:(id)v forKey:(NSString *)k completionHandler:(void (^)(BOOL, NSError *))reply
{
	int pid = Caller(), status;
	@synchronized (self) { status = LSDSetPreference(pid, LSDApplicationOfProcess(pid), k, v); }
	Log(@"modify: setPreferenceValueForCallingApplication %@: %d", k, status);
	reply(status == 0, status ? OSStatusError(status, nil) : nil);
}
- (void)setDatabaseIsSeeded:(BOOL)seeded completionHandler:(void (^)(BOOL, NSError *))reply { Log(@"modify: setDatabaseIsSeeded %d", seeded); reply(YES, nil); }	/* every start seeds */
- (void)garbageCollectDatabaseWithCompletionHandler:(void (^)(BOOL, NSError *))reply { reply(YES, nil); }
- (void)resetServerStoreWithCompletionHandler:(void (^)(BOOL, NSError *))reply { BOOL ok = [self.db writeDatabase]; reply(ok, nil); }
- (void)removeDatabaseStoreOnNextOpportunity:(void (^)(BOOL, NSError *))reply { reply(YES, nil); }
- (void)forceSaveForTestingWithCompletion:(void (^)(NSError *))reply { reply(nil); }
- (void)requestLSDExitSafely:(double)t completionHandler:(void (^)(BOOL, NSError *))reply { reply(YES, nil); }
- (void)registerSelf { }
- (void)synchronizeWithMobileInstallation { }
- (BOOL)listener:(NSXPCListener *)listener shouldAcceptNewConnection:(NSXPCConnection *)c
{
	NSXPCInterface *i = MSG(id, id, SEL)(NSClassFromString(@"_LSDModifyService"), sel_registerName("XPCInterface"));
	if (!i) return NO;
	c.exportedInterface = i;
	c.exportedObject = self;
	[c resume];
	Log(@"modify: connection");
	return YES;
}
@end

int main(int argc, char **argv)
{
	@autoreleasepool {
		if (!dlopen("/System/Library/Frameworks/CoreServices.framework/CoreServices", RTLD_NOW)) { fprintf(stderr, "lsd: CoreServices: %s\n", dlerror()); return 1; }
		LSDReadService *read = [LSDReadService new];
		read.storePath = StorePath();
		if ((argc == 3 || argc == 4) && !strcmp(argv[1], "--write")) {               /* build the database into a file and exit (tests, CI): no Mach service is touched; a count builds it that many times at once */
			read.storePath = @(argv[2]);
			[read loadState];
			__block BOOL ok = YES;
			dispatch_apply(argc == 4 ? (size_t)MAX(atoi(argv[3]), 1) : 1, dispatch_get_global_queue(0, 0), ^(size_t i) { if (![read writeDatabase]) ok = NO; });
			return ok ? 0 : 1;
		}
		[read loadState];
		read.serving = YES;
		if (![read writeDatabase]) fprintf(stderr, "lsd: cannot write the database %s\n", read.storePath.UTF8String);
		NSXPCListener *mapdb = [[NSXPCListener alloc] initWithMachServiceName: @"com.apple.lsd.mapdb"];
		mapdb.delegate = read;
		[mapdb resume];
		LSDModifyService *modify = [LSDModifyService new];
		modify.db = read;
		NSXPCListener *modifydb = [[NSXPCListener alloc] initWithMachServiceName: @"com.apple.lsd.modifydb"];
		modifydb.delegate = modify;
		[modifydb resume];
		[[NSRunLoop currentRunLoop] run];
	}
	return 0;
}
