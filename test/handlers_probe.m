/* Sets, reads and removes the user's default handlers through the public Launch Services calls and prints the answers and the LSHandlers entries of the test
 * names after every step (the same program on a Mac and on pearOS).  Uses made-up types only and removes what it sets.  Usage: handlers_probe [plist] */
#import <Foundation/Foundation.h>
#ifndef PEAR_OPEN_HEADERS
#import <CoreServices/CoreServices.h>
#else          /* pearOS: built from the open header tree; CoreServices is loaded and bound at run time */
#import <dlfcn.h>
enum { kLSRolesViewer = 2, kLSRolesEditor = 4, kLSRolesAll = 0xffffffffu };
OSStatus LSSetDefaultRoleHandlerForContentType(CFStringRef, uint32_t, CFStringRef);
CFStringRef LSCopyDefaultRoleHandlerForContentType(CFStringRef, uint32_t);
OSStatus LSSetDefaultHandlerForURLScheme(CFStringRef, CFStringRef);
CFStringRef LSCopyDefaultHandlerForURLScheme(CFStringRef);
#endif
#pragma clang diagnostic ignored "-Wdeprecated-declarations"

static NSString *gPrefs;

static void Dump(const char *step)
{
	usleep(700000);
	NSArray *all = [NSDictionary dictionaryWithContentsOfFile: gPrefs][@"LSHandlers"];
	printf("== %s\n", step);
	for (NSDictionary *e in all) {
		if ([e.description rangeOfString: @"pearprobe" options: NSCaseInsensitiveSearch].location == NSNotFound) continue;
		NSMutableDictionary *m = [e mutableCopy];
		if (m[@"LSHandlerModificationDate"]) m[@"LSHandlerModificationDate"] = [NSString stringWithFormat: @"<%s, %.0f s from CFAbsoluteTime now>", [m[@"LSHandlerModificationDate"] objCType], [m[@"LSHandlerModificationDate"] doubleValue] - CFAbsoluteTimeGetCurrent()];
		printf("%s\n", [[m.description stringByReplacingOccurrencesOfString: @"\n" withString: @" "] UTF8String]);
	}
}

#ifndef PEAR_OPEN_HEADERS
#define SetType LSSetDefaultRoleHandlerForContentType
#else
/* a change of a content type's handler needs Apple's entitlement or the confirmation window (CoreServicesUIAgent; this probe calls modifydb itself, so sign it with com.apple.private.launchservices.changedefaulthandlers): the test sends what
 * Launch Services sends for an entitled program */
#import <objc/message.h>
static OSStatus SetType(CFStringRef type, uint32_t roles, CFStringRef app)
{
	__block BOOL done = NO;
	NSXPCConnection *c = [[NSXPCConnection alloc] initWithMachServiceName: @"com.apple.lsd.modifydb" options: 0];
	c.remoteObjectInterface = ((id (*)(id, SEL))objc_msgSend)(NSClassFromString(@"_LSDModifyService"), sel_registerName("XPCInterface"));
	[c resume];
	id proxy = [c synchronousRemoteObjectProxyWithErrorHandler: ^(NSError *e) { printf("error %s\n", e.description.UTF8String); }];
	struct v { unsigned char b[32]; } version = { { 0 } };
	((void (*)(id, SEL, id, struct v, uint32_t, id, void (^)(BOOL, NSError *)))objc_msgSend)(proxy,
		sel_registerName("setHandler:version:roles:forContentType:completionHandler:"), (__bridge id)app, version, roles, (__bridge id)type, ^(BOOL ok, NSError *e) { done = ok; });
	return done ? 0 : -1;
}
#endif

static void Ask(void)
{
	CFStringRef t = CFSTR("com.pearos.PearProbe.Type"), s = CFSTR("PearProbeScheme");
	printf("type viewer %s\n", [[(id)CFBridgingRelease(LSCopyDefaultRoleHandlerForContentType(t, kLSRolesViewer)) description] UTF8String]);
	printf("type editor %s\n", [[(id)CFBridgingRelease(LSCopyDefaultRoleHandlerForContentType(t, kLSRolesEditor)) description] UTF8String]);
	printf("type all %s\n", [[(id)CFBridgingRelease(LSCopyDefaultRoleHandlerForContentType(t, kLSRolesAll)) description] UTF8String]);
	printf("scheme %s\n", [[(id)CFBridgingRelease(LSCopyDefaultHandlerForURLScheme(s)) description] UTF8String]);
}

int main(int argc, char **argv)
{
	@autoreleasepool {
#ifdef PEAR_OPEN_HEADERS
		dlopen("/System/Library/Frameworks/CoreServices.framework/CoreServices", RTLD_NOW);
#endif
		setvbuf(stdout, NULL, _IONBF, 0);
		gPrefs = argc > 1 ? @(argv[1]) : [NSHomeDirectory() stringByAppendingPathComponent: @"Library/Preferences/com.apple.LaunchServices/com.apple.launchservices.secure.plist"];
		CFStringRef t = CFSTR("com.pearos.PearProbe.Type"), s = CFSTR("PearProbeScheme"), app = (__bridge CFStringRef)@(getenv("PROBE_APP") ?: "com.apple.TextEdit"), other = (__bridge CFStringRef)@(getenv("PROBE_OTHER") ?: "com.apple.Preview");
		if (argc > 2 && !strcmp(argv[2], "ask")) { Dump("on disk"); Ask(); return 0; }	/* a process that starts after the changes */
		printf("set viewer %d\n", (int)SetType(t, kLSRolesViewer, app)); Dump("viewer"); Ask();
		printf("set editor %d\n", (int)SetType(t, kLSRolesEditor, other)); Dump("viewer+editor"); Ask();
		printf("set all %d\n", (int)SetType(t, kLSRolesAll, app)); Dump("all"); Ask();
		if (argc > 2 && !strcmp(argv[2], "ask")) { Dump("on disk"); Ask(); return 0; }	/* a process that starts after the changes */
		printf("set viewer again %d\n", (int)SetType(t, kLSRolesViewer, other)); Dump("all+viewer"); Ask();
		printf("set scheme %d\n", (int)LSSetDefaultHandlerForURLScheme(s, app)); Dump("scheme"); Ask();
		printf("set unknown app %d\n", (int)LSSetDefaultHandlerForURLScheme(s, CFSTR("com.pearos.PearProbe.NoApp"))); Dump("unknown app"); Ask();
		printf("remove scheme %d\n", (int)LSSetDefaultHandlerForURLScheme(s, CFSTR("-"))); Dump("scheme -"); Ask();
		printf("remove type %d\n", (int)SetType(t, kLSRolesAll, CFSTR("-"))); Dump("type -"); Ask();
	}
	return 0;
}
