/* Asks Launch Services to make an application the default for the http scheme (a protected change: on a Mac the confirmation window of CoreServicesUIAgent
 * appears) and prints what the call returns.  Usage: prompt_probe BUNDLE-ID [scheme|content-type]  */
#import <Foundation/Foundation.h>
#import <dlfcn.h>

int main(int argc, char **argv)
{
	@autoreleasepool {
		void *cs = dlopen("/System/Library/Frameworks/CoreServices.framework/CoreServices", RTLD_NOW);
		setvbuf(stdout, NULL, _IONBF, 0);
		NSString *app = @(argc > 1 ? argv[1] : "com.apple.TextEdit"), *what = @(argc > 2 ? argv[2] : "http");
		int status;
		if ([what rangeOfString: @"."].location != NSNotFound) {
			int (*set)(CFStringRef, uint32_t, CFStringRef) = (int (*)(CFStringRef, uint32_t, CFStringRef))dlsym(cs, "LSSetDefaultRoleHandlerForContentType");
			status = set((__bridge CFStringRef)what, 0xffffffffu, (__bridge CFStringRef)app);
		} else {
			int (*set)(CFStringRef, CFStringRef) = (int (*)(CFStringRef, CFStringRef))dlsym(cs, "LSSetDefaultHandlerForURLScheme");
			status = set((__bridge CFStringRef)what, (__bridge CFStringRef)app);
		}
		printf("set %s -> %s: %d\n", what.UTF8String, app.UTF8String, status);
		sleep(argc > 3 ? atoi(argv[3]) : 1);
	}
	return 0;
}
