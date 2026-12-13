/* lsopen PATH: opens an application or a document as the Dock does (LSOpenCFURLRef) and prints the status; LSOPEN_LOG=1 prints what Launch Services logs.  Flat lookup build. */
#include <dlfcn.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
typedef const void *Ref;
extern void *os_log_set_hook(unsigned char level, void (^hook)(unsigned char type, void *msg));
extern char *os_log_copy_message_string(void *msg);
extern Ref CFURLCreateFromFileSystemRepresentation(Ref, const unsigned char *, long, unsigned char);
extern int LSOpenCFURLRef(Ref url, Ref *launched);
extern int backtrace(void **, int);
extern void backtrace_symbols_fd(void *const *, int, int);
extern char *strstr(const char *, const char *);

int main(int argc, char **argv)
{
	if (argc < 2) { printf("usage: lsopen PATH\n"); return 2; }
	dlopen("/System/Library/Frameworks/CoreServices.framework/CoreServices", RTLD_NOW | RTLD_GLOBAL);
	if (getenv("LSOPEN_LOG"))
		os_log_set_hook(2, ^(unsigned char t, void *m) { char *s = os_log_copy_message_string(m); if (s) { fprintf(stderr, "oslog: %s\n", s); if (getenv("LSOPEN_BT") && strstr(s, getenv("LSOPEN_BT"))) { void *f[32]; backtrace_symbols_fd(f, backtrace(f, 32), 2); } free(s); } });
	Ref url = CFURLCreateFromFileSystemRepresentation(0, (const unsigned char *)argv[1], (long)strlen(argv[1]), argv[1][strlen(argv[1]) - 1] == '/' || strstr(argv[1], ".app") != NULL);
	int st = LSOpenCFURLRef(url, 0);
	printf("LSOpenCFURLRef(%s) = %d\n", argv[1], st);
	sleep(3);
	return st != 0;
}
