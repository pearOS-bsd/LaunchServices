/* Sends _LSDModifyProtocol messages to com.apple.lsd.modifydb and prints each answer (the same program on a Mac and on pearOS; unsigned or signed
 * ad hoc, with or without com.apple.private.launchservices.changedefaulthandlers).  Changes only made-up types, schemes and applications, except the
 * calls for http, https and file, which an unentitled caller is refused.  Usage: modify_probe [refused | prefs APP-PATH | register APP-PATH |
 * unregister UNIT]
 * Our own code (BSD-2-Clause). */
#import <Foundation/Foundation.h>
#import <objc/message.h>
#import <dlfcn.h>

typedef struct { unsigned char v[32]; } Version;

static void Say(const char *what, BOOL ok, NSError *e)
{
	printf("%-32s ok %d %s%s%ld\n", what, ok, e ? e.domain.UTF8String : "", e ? " " : "", e ? (long)e.code : 0L);
}

int main(int argc, char **argv)
{
	@autoreleasepool {
		dlopen("/System/Library/Frameworks/CoreServices.framework/CoreServices", RTLD_NOW);
		setvbuf(stdout, NULL, _IONBF, 0);
		NSXPCConnection *c = [[NSXPCConnection alloc] initWithMachServiceName: @"com.apple.lsd.modifydb" options: 0];
		c.remoteObjectInterface = ((id (*)(id, SEL))objc_msgSend)(NSClassFromString(@"_LSDModifyService"), sel_registerName("XPCInterface"));
		[c resume];
		__block const char *call = "";
		id p = [c synchronousRemoteObjectProxyWithErrorHandler: ^(NSError *e) { printf("%-32s connection error %ld\n", call, (long)e.code); }];
		void (^done)(BOOL, NSError *) = ^(BOOL ok, NSError *e) { Say(call, ok, e); };
		Version v = { { 0 } };
		NSString *app = @"com.pearos.PearProbe.NoApp";
#define SCHEME(s, label) (call = label, ((void (*)(id, SEL, id, Version, id, id))objc_msgSend)(p, sel_registerName("setHandler:version:forURLScheme:completionHandler:"), app, v, s, done))
#define TYPE(t, label) (call = label, ((void (*)(id, SEL, id, Version, unsigned, id, id))objc_msgSend)(p, sel_registerName("setHandler:version:roles:forContentType:completionHandler:"), app, v, 0xffffffffu, t, done))
#define ONE(sel, a, label) (call = label, ((void (*)(id, SEL, id, id))objc_msgSend)(p, sel_registerName(sel), a, done))
		NSString *mode = argc > 1 ? @(argv[1]) : @"refused";
		if ([mode isEqualToString: @"refused"]) {
			SCHEME(@"http", "set scheme http");
			SCHEME(@"HTTPS", "set scheme HTTPS");
			SCHEME(@"file", "set scheme file");
			SCHEME(@"pearprobescheme", "set scheme made-up");
			TYPE(@"com.pearos.PearProbe.Type", "set type made-up");
			TYPE(@"public.html", "set type public.html");
			ONE("removeHandlerForURLScheme:completionHandler:", @"https", "remove scheme https");
			ONE("removeHandlerForURLScheme:completionHandler:", @"pearprobescheme", "remove scheme made-up");
			call = "remove type made-up";
			((void (*)(id, SEL, id, unsigned, id))objc_msgSend)(p, sel_registerName("removeHandlerForContentType:roles:completionHandler:"), @"com.pearos.PearProbe.Type", 0xffffffffu, done);
			ONE("removeAllHandlerPrefsForBundleID:completionHandler:", app, "remove all of a bundle");
			call = "unregister unit 0";
			((void (*)(id, SEL, unsigned, unsigned, id))objc_msgSend)(p, sel_registerName("unregisterBundleUnit:options:completionHandler:"), 0, 0, done);
			call = "unregister unknown unit";
			((void (*)(id, SEL, unsigned, unsigned, id))objc_msgSend)(p, sel_registerName("unregisterBundleUnit:options:completionHandler:"), 0x7ffffff0, 0, done);
			call = "database is seeded";
			((void (*)(id, SEL, BOOL, id))objc_msgSend)(p, sel_registerName("setDatabaseIsSeeded:completionHandler:"), YES, done);
			call = "preference, no file URL";
			((void (*)(id, SEL, id, id, id, id))objc_msgSend)(p, sel_registerName("setPreferenceValue:forKey:forApplicationAtURL:completionHandler:"), @1, @"PearProbeKey", [NSURL URLWithString: @"http://x/"], done);
			call = "preference of the caller";
			((void (*)(id, SEL, id, id, id))objc_msgSend)(p, sel_registerName("setPreferenceValueForCallingApplication:forKey:completionHandler:"), @1, @"PearProbeKey", done);
		} else if ([mode isEqualToString: @"prefs"] && argc > 2) {
			NSURL *u = [NSURL fileURLWithPath: @(argv[2])];
			const char *keys[] = { "PearProbeKey", "LSArchitecturesForX86_64v2", "LSRequiresNativeExecution", "LSPrefersInterpreting" };
			for (int i = 0; i < 4; i++) {
				call = keys[i];
				((void (*)(id, SEL, id, id, id, id))objc_msgSend)(p, sel_registerName("setPreferenceValue:forKey:forApplicationAtURL:completionHandler:"), @YES, @(keys[i]), u, done);
			}
		} else if ([mode isEqualToString: @"register"] && argc > 2) {
			int (*reg)(CFURLRef, Boolean) = (int (*)(CFURLRef, Boolean))dlsym(RTLD_DEFAULT, "LSRegisterURL");
			printf("register %d\n", reg((__bridge CFURLRef)[NSURL fileURLWithPath: @(argv[2])], 1));
		} else if ([mode isEqualToString: @"unregister"] && argc > 2) {
			call = "unregister";
			((void (*)(id, SEL, unsigned, unsigned, id))objc_msgSend)(p, sel_registerName("unregisterBundleUnit:options:completionHandler:"), (unsigned)strtoul(argv[2], NULL, 0), 0, done);
		}
	}
	return 0;
}
