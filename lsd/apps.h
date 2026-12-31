/* Registration of applications in the Launch Services database (lsd/apps.m). */
#import <Foundation/Foundation.h>
#import "../store/lsdb.h"
void LSDContainerRecord(uint8_t rec[24]);                                                     /* the 24-byte Container record of the root volume */
uint32_t LSDVolumeContainer(ls_db *db);                                                      /* the Container record the bundles point at (once per database) */
uint32_t LSDRegisterApplication(ls_db *db, NSString *path, uint32_t container);              /* the Bundle unit id, 0 if the bundle cannot be read */
void LSDResetUnits(NSSet<NSString *> *unregistered);                                        /* start of a build; those paths are not registered */
NSString *LSDBundlePathOfUnit(uint32_t unit);                                               /* the path of a Bundle unit of the last build */
void LSDDropExtensionPoints(NSSet<NSString *> *dropped);                                    /* "identifier platform": not registered in this build */
void LSDRegisterClientExtensionPoints(ls_db *db, NSArray<NSDictionary *> *points);          /* name, platform, path, info: after the frameworks' */
NSUInteger LSDRegisterApplicationsIn(ls_db *db, NSArray<NSString *> *dirs, uint32_t container); /* every .app directly in these directories */
NSUInteger LSDSeedApplications(ls_db *db, uint32_t container, NSMutableSet *visited);      /* the Mac's seeding: its search paths, scanned to any depth */
void LSDLoadKeptPluginUUIDs(NSString *store);   /* the UUIDs given to plug-ins outside the system at the last build (store.pluginuuids) */
void LSDSaveKeptPluginUUIDs(NSString *store);
NSUInteger LSDRegisterSystemExtensions(ls_db *db, uint32_t container);                       /* /System/Library/ExtensionKit/Extensions, before the applications */
NSUInteger LSDRegisterFrameworkExtensionPoints(ls_db *db);                                  /* NSExtensionSDK of the frameworks: first of all */
uint32_t LSDPlistUnit(ls_db *db, id plist);                                               /* a PropertyList unit ('lnch' + compacted binary plist) */
NSUInteger LSDRegisterSystemTypes(ls_db *db, uint32_t container);                           /* the uniform types of CoreTypes.bundle (Type records, tag and conformance bindings) */
void LSDResetExecutableNotes(void);          /* identifiers that have a bundle with an executable: forget (start of a database build) */
void LSDNoteExecutable(NSString *path);      /* note the identifier of this application bundle if it can run (call for the registered paths before seeding) */
uint32_t LSDBindingList(ls_db *db, NSArray<NSString *> *classes, NSArray<NSArray<NSString *> *> *values, NSArray<NSNumber *> *folds);   /* types.m */
uint32_t LSDNextKey(void);                                                                  /* the key every Claim / Type record takes (types.m) */
uint32_t LSDRegisterBundleTypes(ls_db *db, uint32_t bundle, NSString *real, NSDictionary *info);   /* Type records of the UT*TypeDeclarations of an application: the Bundle.types array */
uint32_t LSDRegisterClaims(ls_db *db, uint32_t bundle, NSString *real, NSDictionary *info);        /* Claim records of CFBundleDocumentTypes / CFBundleURLTypes: the Bundle.claims array (claims.m) */
uint32_t LSDRegisterServices(ls_db *db, uint32_t bundle, NSDictionary *info);                        /* Service records of NSServices: the Bundle.services array (claims.m) */
