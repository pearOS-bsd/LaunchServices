/* Prints the Services menu records Launch Services has for the probe application (test/services/Info.plist), with the private LSServiceRecord class (what the
 * Services menu reads): the same program on a Mac and on pearOS.  On a Mac: services_probe /path/to/ServiceProbe.app registers it first.  BSD-2-Clause. */
#import <Foundation/Foundation.h>
#import <objc/message.h>
#import <dlfcn.h>

static id Msg(id o, const char *sel) { return ((id (*)(id, SEL))objc_msgSend)(o, sel_registerName(sel)); }
static NSString *One(id v) { return v ? [[[v description] componentsSeparatedByCharactersInSet: NSCharacterSet.newlineCharacterSet] componentsJoinedByString: @""] : @"(nil)"; }

int main(int argc, char **argv)
{
	@autoreleasepool {
		dlopen("/System/Library/Frameworks/CoreServices.framework/CoreServices", RTLD_NOW);
		setvbuf(stdout, NULL, _IONBF, 0);
		if (argc > 1) {
			int (*reg)(CFURLRef, Boolean) = (int (*)(CFURLRef, Boolean))dlsym(RTLD_DEFAULT, "LSRegisterURL");
			printf("register %d\n", reg ? reg((__bridge CFURLRef)[NSURL fileURLWithPath: @(argv[1])], 1) : -1);
			sleep(2);
		}
		NSMutableArray *lines = [NSMutableArray array];
		NSUInteger total = 0;
		for (id r in Msg(NSClassFromString(@"LSServiceRecord"), "enumerator")) {
			total++;
			if (![Msg(r, "portName") isEqual: @"ServiceProbe"]) continue;
			NSUInteger mask = ((NSUInteger (*)(id, SEL))objc_msgSend)(r, sel_registerName("keyEquivalentModifierMask"));
			double timeout = 0;
			id t = [r valueForKey: @"timeout"]; if (t) timeout = [t doubleValue];
			[lines addObject: [NSString stringWithFormat: @"title=%@ message=%@ send=%@ return=%@ key=%@ mask=%#lx userData=%@ timeout=%g restricted=%d raw=%@ bundle=%@",
			    One(Msg(r, "localizedMenuItemTitle")), One(Msg(r, "message")), One(Msg(r, "sendTypeIdentifiers")), One(Msg(r, "returnTypeIdentifiers")),
			    One(Msg(r, "keyEquivalent")), (unsigned long)mask, One(Msg(r, "userData")), timeout,
			    (int)((BOOL (*)(id, SEL))objc_msgSend)(r, sel_registerName("isRestricted")), [r valueForKey: @"_rawFlags"],
			    One(Msg(Msg(r, "declaringBundleRecord"), "bundleIdentifier"))]];
		}
		for (NSString *l in [lines sortedArrayUsingSelector: @selector(compare:)]) printf("service %s\n", l.UTF8String);
		printf("probe services %lu, all services %s\n", (unsigned long)lines.count, total ? "some" : "none");
	}
	return 0;
}
