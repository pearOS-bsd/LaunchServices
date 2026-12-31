/* The user's default handlers: the LSHandlers entries of com.apple.launchservices.secure.plist and their HandlerPref records (lsd/handlers.m). */
#import <Foundation/Foundation.h>
#import "../store/lsdb.h"
NSString *LSDHandlersPath(void);
void LSDLoadHandlers(ls_db *db);                                                             /* a HandlerPref record per entry of the file */
/* The changes of com.apple.lsd.modifydb; version is the client's LSVersionNumber (32 bytes) or NULL; NO when the file cannot be written.  An empty bundle removes. */
BOOL LSDSetHandler(NSString *bundle, const void *version, uint32_t roles, NSString *contentType, NSString *scheme);
BOOL LSDRemoveHandlers(NSString *contentType, NSString *scheme, uint32_t roles);
BOOL LSDRemoveHandlersForBundle(NSString *bundle);                                           /* nil: every handler */
/* May the client with this pid change the handler of a content type or of a URL scheme (exactly one of them)?  0, -50 (the file scheme) or -54 (the Mac's
 * _LSCanModifyDefaultHandler: http, https, file and every content type need com.apple.private.launchservices.changedefaulthandlers). */
int LSDCanModifyDefaultHandler(int pid, NSString *contentType, NSString *scheme);
/* May this client change the handlers of a bundle or all of them (the entitlement for "*")?  0 or -54. */
int LSDCanRemoveHandlers(int pid);
/* A preference of an application, kept as the Mac's lsd does in com.apple.LaunchServices/com.apple.LaunchServices.plist: { key: { bundle id:
 * [bookmark of the bundle, value] } }.  A nil value removes it.  Returns 0, -50 (no bundle) , -54 (a sandboxed client) or -10813 (not written). */
int LSDSetPreference(int pid, NSURL *application, NSString *key, id value);
NSURL *LSDApplicationOfProcess(int pid);          /* the .app that contains the executable of a process, nil if there is none */
