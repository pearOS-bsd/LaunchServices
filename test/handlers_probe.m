/* Sets, reads and removes the user's default handlers through the public Launch Services calls and prints the answers and the LSHandlers entries of the test
 * names after every step (the same program on a Mac and on pearOS).  Uses made-up types only and removes what it sets.  Usage: handlers_probe [plist] */
#import <Foundation/Foundation.h>
#import <CoreServices/CoreServices.h>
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
		gPrefs = argc > 1 ? @(argv[1]) : [NSHomeDirectory() stringByAppendingPathComponent: @"Library/Preferences/com.apple.LaunchServices/com.apple.launchservices.secure.plist"];
		CFStringRef t = CFSTR("com.pearos.PearProbe.Type"), s = CFSTR("PearProbeScheme"), app = CFSTR("com.apple.TextEdit"), other = CFSTR("com.apple.Preview");
		printf("set viewer %d\n", (int)LSSetDefaultRoleHandlerForContentType(t, kLSRolesViewer, app)); Dump("viewer"); Ask();
		printf("set editor %d\n", (int)LSSetDefaultRoleHandlerForContentType(t, kLSRolesEditor, other)); Dump("viewer+editor"); Ask();
		printf("set all %d\n", (int)LSSetDefaultRoleHandlerForContentType(t, kLSRolesAll, app)); Dump("all"); Ask();
		printf("set viewer again %d\n", (int)LSSetDefaultRoleHandlerForContentType(t, kLSRolesViewer, other)); Dump("all+viewer"); Ask();
		printf("set scheme %d\n", (int)LSSetDefaultHandlerForURLScheme(s, app)); Dump("scheme"); Ask();
		printf("set unknown app %d\n", (int)LSSetDefaultHandlerForURLScheme(s, CFSTR("com.pearos.PearProbe.NoApp"))); Dump("unknown app"); Ask();
		printf("remove scheme %d\n", (int)LSSetDefaultHandlerForURLScheme(s, CFSTR("-"))); Dump("scheme -"); Ask();
		printf("remove type %d\n", (int)LSSetDefaultRoleHandlerForContentType(t, kLSRolesAll, CFSTR("-"))); Dump("type -"); Ask();
	}
	return 0;
}
