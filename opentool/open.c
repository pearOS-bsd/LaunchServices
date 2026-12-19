/*
 * open: the command line client of Launch Services (the Mac's /usr/bin/open), BSD-2-Clause.
 *
 *   open [-a APP] [-b BUNDLE-ID] [-e] [-t] [-n] [-g] [-j] [-R] [--args ARG ...] [FILE | URL ...]
 *
 * It opens items the way the Mac's tool does: through Launch Services (LSOpenCFURLRef, LSOpenFromURLSpec, LSOpenApplication), so the application that is started is the one of the Launch Services
 * database, in the same way as for a click in the Dock.  Plain C with its own declarations: no header of Apple is needed to build it (clang + ld64.lld, no Mac); CoreFoundation and CoreServices of the
 * Mac are bound at run time.
 *
 * Not done: -W (wait), -f (stdin), -F, -i/-o (stdin/stdout files), -s, -u.  -R opens the folder that holds the item in the Finder (it does not select the item yet).
 */
typedef unsigned char Boolean;
typedef signed int OSStatus;
typedef signed long CFIndex;
typedef unsigned int UInt32;
typedef const void *CFTypeRef;
typedef const void *CFAllocatorRef;
typedef const void *CFStringRef;
typedef const void *CFURLRef;
typedef const void *CFArrayRef;
typedef const void *CFDictionaryRef;
typedef void *CFErrorRef;
typedef struct { unsigned char hidden[80]; } FSRef;

extern char kCFTypeArrayCallBacks;
CFStringRef CFStringCreateWithCString(CFAllocatorRef, const char *, UInt32);
CFURLRef CFURLCreateFromFileSystemRepresentation(CFAllocatorRef, const unsigned char *, CFIndex, Boolean);
CFURLRef CFURLCreateWithString(CFAllocatorRef, CFStringRef, CFURLRef);
CFArrayRef CFArrayCreate(CFAllocatorRef, const void **, CFIndex, const void *);
CFIndex CFArrayGetCount(CFArrayRef);
const void *CFArrayGetValueAtIndex(CFArrayRef, CFIndex);
Boolean CFURLGetFileSystemRepresentation(CFURLRef, Boolean, unsigned char *, CFIndex);
void CFRelease(CFTypeRef);

typedef struct { CFURLRef appURL; CFArrayRef itemURLs; const void *passThruParams; UInt32 launchFlags; void *asyncRefCon; } LSLaunchURLSpec;
typedef struct { CFIndex version; UInt32 flags; const FSRef *application; void *asyncLaunchRefCon; CFDictionaryRef environment; CFArrayRef argv; const void *initialEvent; } LSApplicationParameters;
OSStatus LSOpenCFURLRef(CFURLRef, CFURLRef *);
OSStatus LSOpenFromURLSpec(const LSLaunchURLSpec *, CFURLRef *);
OSStatus LSOpenApplication(const LSApplicationParameters *, void *psn);
CFArrayRef LSCopyApplicationURLsForBundleIdentifier(CFStringRef, CFErrorRef *);
CFURLRef LSCopyDefaultApplicationURLForContentType(CFStringRef, UInt32, CFErrorRef *);
OSStatus FSPathMakeRef(const unsigned char *, FSRef *, Boolean *);

typedef unsigned long size_t;
long write(int, const void *, size_t);
size_t strlen(const char *);
int strcmp(const char *, const char *);
char *strchr(const char *, int);
char *strrchr(const char *, int);
char *strcpy(char *, const char *);
char *getenv(const char *);
char *getcwd(char *, size_t);
int access(const char *, int);
int snprintf(char *, size_t, const char *, ...);
void exit(int);

#define kCFStringEncodingUTF8 0x08000100
#define kLSLaunchDefaults 0x00000001
#define kLSLaunchDontSwitch 0x00000200
#define kLSLaunchAndHide 0x00100000
#define kLSLaunchNewInstance 0x00080000
#define kLSRolesEditor 0x00000004
#define PATHMAX 1024

static void put(int fd, const char *a, const char *b, const char *c, const char *d)
{
	const char *p[4]; int i; p[0] = a; p[1] = b; p[2] = c; p[3] = d;
	for (i = 0; i < 4; i++) if (p[i]) write(fd, p[i], strlen(p[i]));
}
static void usage(void)
{
	put(2, "Usage: open [-e] [-t] [-f] [-W] [-R] [-n] [-g] [-h] [-s <partial SDK name>][-b <bundle identifier>] [-a <application>] [-u URL] [filenames] [--args arguments]\n", 0, 0, 0);
	put(2, "Help: Open opens files from a shell.\n      By default, opens each file using the default application for that file.\n      If the file is in the form of a URL, the file will be opened as a URL.\n", 0, 0, 0);
	exit(64);
}
static CFStringRef cfs(const char *s) { return CFStringCreateWithCString(0, s, kCFStringEncodingUTF8); }
static CFURLRef path_url(const char *p, Boolean dir) { return CFURLCreateFromFileSystemRepresentation(0, (const unsigned char *)p, (CFIndex)strlen(p), dir); }
static int is_dir(const char *p) { char t[PATHMAX]; snprintf(t, sizeof t, "%s/.", p); return access(t, 0) == 0; }
static void absolute(const char *p, char *out)
{
	if (p[0] == '/') { snprintf(out, PATHMAX, "%s", p); return; }
	{ char cwd[PATHMAX]; if (!getcwd(cwd, sizeof cwd)) cwd[0] = 0; snprintf(out, PATHMAX, "%s/%s", cwd, p); }
}
static int looks_like_url(const char *s)
{
	const char *c = strchr(s, ':'); const char *q;
	if (!c || c - s < 2) return 0;
	for (q = s; q < c; q++) if (!((*q >= 'a' && *q <= 'z') || (*q >= 'A' && *q <= 'Z') || (*q >= '0' && *q <= '9') || *q == '+' || *q == '-' || *q == '.')) return 0;
	return 1;
}
/* an application by name or path: a path is taken as it is, a name is looked for in the places an application lives (the Mac's tool asks Launch Services for the name; this is its fallback) */
static CFURLRef find_app_by_name(const char *name)
{
	static const char *dirs[] = { "/System/Applications", "/System/Applications/Utilities", "/System/Library/CoreServices", "/System/Library/CoreServices/Applications", "/Applications", "/Applications/Utilities", 0, 0, 0 };
	char home[PATHMAX], path[PATHMAX], base[PATHMAX], cwd[PATHMAX]; size_t n = strlen(name); int i;
	const char *h = getenv("HOME");
	snprintf(base, sizeof base, "%s", name);
	if (n > 4 && strcmp(base + n - 4, ".app") == 0) base[n - 4] = 0;
	if (strchr(name, '/')) {
		absolute(name, path);
		if (is_dir(path)) return path_url(path, 1);
		snprintf(home, sizeof home, "%s.app", path);
		if (is_dir(home)) return path_url(home, 1);
		return 0;
	}
	if (h) { snprintf(home, sizeof home, "%s/Applications", h); dirs[6] = home; }
	if (getcwd(cwd, sizeof cwd)) dirs[7] = cwd;
	/* a bundle of the system volume that holds only the resources of the Mac's application (no program in Contents/MacOS) is passed over for one that can run: Preview is
	 * in /System/Applications as a skeleton and in /Applications with its program; the Mac's tool asks Launch Services, which does not register the skeleton */
	{ char first[PATHMAX], exe[PATHMAX]; first[0] = 0;
	for (i = 0; i < 9; i++) {
		if (!dirs[i]) continue;
		snprintf(path, sizeof path, "%s/%s.app", dirs[i], base);
		if (!is_dir(path)) continue;
		snprintf(exe, sizeof exe, "%s/Contents/MacOS/%s", path, base);
		if (access(exe, 1) == 0) return path_url(path, 1);
		if (!first[0]) snprintf(first, sizeof first, "%s", path);
	}
	if (first[0]) return path_url(first, 1); }
	return 0;
}
static CFURLRef find_app_by_id(const char *bid)
{
	CFStringRef s = cfs(bid); CFArrayRef a = LSCopyApplicationURLsForBundleIdentifier(s, 0); CFURLRef u = 0;
	if (a && CFArrayGetCount(a) > 0) u = CFArrayGetValueAtIndex(a, 0);   /* the array is never released: the URL stays valid for the life of this short-lived tool */
	CFRelease(s);
	return u;
}
static int failed(OSStatus st, const char *what)
{
	char num[32];
	if (st == 0) return 0;
	snprintf(num, sizeof num, "%d", (int)st);
	put(2, "LSOpenURLsWithRole() failed with error ", num, " for ", what);
	put(2, ".\n", 0, 0, 0);
	return 1;
}

int main(int argc, char **argv)
{
	const char *app = 0, *bid = 0, *items[1024]; int nitems = 0, i, rc = 0, edit = 0, text = 0, newinst = 0, noswitch = 0, hide = 0, reveal = 0, nargs = 0; const char **args = 0;
	UInt32 flags = kLSLaunchDefaults;
	CFURLRef appurl = 0;
	for (i = 1; i < argc; i++) {
		const char *a = argv[i];
		if (strcmp(a, "--args") == 0) { args = (const char **)&argv[i + 1]; nargs = argc - i - 1; break; }
		if (a[0] == '-' && a[1] && a[1] != '-') {
			const char *f;
			for (f = a + 1; *f; f++) switch (*f) {
			case 'a': if (f[1] || i + 1 >= argc) usage(); app = argv[++i]; break;
			case 'b': if (f[1] || i + 1 >= argc) usage(); bid = argv[++i]; break;
			case 'e': edit = 1; break;
			case 't': text = 1; break;
			case 'n': newinst = 1; break;
			case 'g': noswitch = 1; break;
			case 'j': hide = 1; break;
			case 'R': reveal = 1; break;
			case 'F': break;
			case 'h': usage(); break;
			case 'u': if (f[1] || i + 1 >= argc) usage(); items[nitems++] = argv[++i]; break;
			case 'W': case 'f': case 'i': case 'o': case 's': put(2, "open: this option is not supported yet.\n", 0, 0, 0); exit(64); break;
			default: usage();
			}
		} else if (a[0] == '-' && a[1] == '-') usage();
		else if (nitems < 1024) items[nitems++] = a;
	}
	if (newinst) flags |= kLSLaunchNewInstance;
	if (noswitch) flags |= kLSLaunchDontSwitch;
	if (hide) flags |= kLSLaunchAndHide;
	if (!app && !bid && !edit && !text && nitems == 0) usage();

	if (edit) bid = "com.apple.TextEdit";
	if (app) {
		appurl = find_app_by_name(app);
		if (!appurl) { put(2, "Unable to find application named '", app, "'\n", 0); return 1; }
	} else if (bid) {
		appurl = find_app_by_id(bid);
		if (!appurl) { put(2, "Unable to find application with identifier '", bid, "'\n", 0); return 1; }
	} else if (text) {
		CFStringRef t = cfs("public.plain-text");
		appurl = LSCopyDefaultApplicationURLForContentType(t, kLSRolesEditor, 0);
		CFRelease(t);
		if (!appurl) { put(2, "Unable to find the default text editor.\n", 0, 0, 0); return 1; }
	}
	if (reveal) {
		CFURLRef finder; CFArrayRef list; const void *v[1024]; int n = 0;
		finder = find_app_by_id("com.apple.finder");
		if (!finder) { put(2, "Unable to find application with identifier 'com.apple.finder'\n", 0, 0, 0); return 1; }
		for (i = 0; i < nitems; i++) {
			char path[PATHMAX], *slash;
			absolute(items[i], path);
			if (access(path, 0) != 0) { put(2, "The file ", path, " does not exist.\n", 0); rc = 1; continue; }
			slash = strrchr(path, '/'); if (slash && slash != path) *slash = 0;
			v[n++] = path_url(path, 1);
		}
		if (n) {
			LSLaunchURLSpec spec = { finder, 0, 0, flags, 0 };
			list = CFArrayCreate(0, v, n, &kCFTypeArrayCallBacks); spec.itemURLs = list;
			if (failed(LSOpenFromURLSpec(&spec, 0), "the Finder")) rc = 1;
		}
		return rc;
	}
	/* an application with arguments: LSOpenApplication (the only call that takes an argument vector) */
	if (appurl && nargs > 0) {
		unsigned char p[PATHMAX]; FSRef ref; LSApplicationParameters ap; const void *v[256]; CFArrayRef al; int n = 0; char psn[16];
		CFURLGetFileSystemRepresentation(appurl, 1, p, PATHMAX);
		if (FSPathMakeRef(p, &ref, 0) != 0) { put(2, "Unable to find application at ", (const char *)p, "\n", 0); return 1; }
		{ char exe[PATHMAX]; const char *b = strrchr((const char *)p, '/'); size_t l; snprintf(exe, sizeof exe, "%s", b ? b + 1 : (const char *)p); l = strlen(exe); if (l > 4 && strcmp(exe + l - 4, ".app") == 0) exe[l - 4] = 0; v[n++] = cfs(exe); }
		for (i = 0; i < nargs && n < 255; i++) v[n++] = cfs(args[i]);
		al = CFArrayCreate(0, v, n, &kCFTypeArrayCallBacks);
		ap.version = 0; ap.flags = flags; ap.application = &ref; ap.asyncLaunchRefCon = 0; ap.environment = 0; ap.argv = al; ap.initialEvent = 0;
		return failed(LSOpenApplication(&ap, psn), (const char *)p) ? 1 : 0;
	}
	if (appurl) {
		LSLaunchURLSpec spec; const void *v[1024]; int n = 0;
		for (i = 0; i < nitems; i++) {
			if (access(items[i], 0) != 0 && looks_like_url(items[i])) { CFStringRef s = cfs(items[i]); v[n++] = CFURLCreateWithString(0, s, 0); CFRelease(s); continue; }
			{ char path[PATHMAX]; absolute(items[i], path); if (access(path, 0) != 0) { put(2, "The file ", path, " does not exist.\n", 0); rc = 1; continue; } v[n++] = path_url(path, is_dir(path)); }
		}
		if (nitems > 0 && n == 0) return 1;
		spec.appURL = appurl; spec.itemURLs = n ? CFArrayCreate(0, v, n, &kCFTypeArrayCallBacks) : 0; spec.passThruParams = 0; spec.launchFlags = flags; spec.asyncRefCon = 0;
		{ unsigned char p[PATHMAX]; CFURLGetFileSystemRepresentation(appurl, 1, p, PATHMAX); if (failed(LSOpenFromURLSpec(&spec, 0), (const char *)p)) rc = 1; }
		return rc;
	}
	for (i = 0; i < nitems; i++) {
		CFURLRef u; char path[PATHMAX];
		if (access(items[i], 0) != 0 && looks_like_url(items[i])) { CFStringRef s = cfs(items[i]); u = CFURLCreateWithString(0, s, 0); CFRelease(s); if (!u) { put(2, "The file ", items[i], " does not exist.\n", 0); rc = 1; continue; } if (failed(LSOpenCFURLRef(u, 0), items[i])) rc = 1; continue; }
		absolute(items[i], path);
		if (access(path, 0) != 0) { put(2, "The file ", path, " does not exist.\n", 0); rc = 1; continue; }
		u = path_url(path, is_dir(path));
		if (failed(LSOpenCFURLRef(u, 0), path)) rc = 1;
	}
	return rc;
}
