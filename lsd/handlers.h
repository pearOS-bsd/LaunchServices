/* The user's default handlers: the LSHandlers entries of com.apple.launchservices.secure.plist and their HandlerPref records (lsd/handlers.m). */
#import <Foundation/Foundation.h>
#import "../store/lsdb.h"
NSString *LSDHandlersPath(void);
void LSDLoadHandlers(ls_db *db);                                                             /* a HandlerPref record per entry of the file */
/* The changes of com.apple.lsd.modifydb; version is the client's LSVersionNumber (32 bytes) or NULL; NO when the file cannot be written.  An empty bundle removes. */
BOOL LSDSetHandler(NSString *bundle, const void *version, uint32_t roles, NSString *contentType, NSString *scheme);
BOOL LSDRemoveHandlers(NSString *contentType, NSString *scheme, uint32_t roles);
BOOL LSDRemoveHandlersForBundle(NSString *bundle);                                           /* nil: every handler */
