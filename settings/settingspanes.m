/* settingspanes: what System Settings would list.  Our own code (BSD-2-Clause).
 *   settingspanes [-r ROOT] list             name, identifier, legacy identifier, attribute keys
 *   settingspanes [-r ROOT] ids              identifiers only
 *   settingspanes [-r ROOT] resolve URL      the pane (and anchor) an x-apple.systempreferences: URL means */
#import "SPRegistry.h"

int main(int argc, char **argv)
{
	@autoreleasepool {
		NSString *root = @"";
		int i = 1;
		if (argc > 2 && !strcmp(argv[1], "-r")) { root = @(argv[2]); i = 3; }
		NSString *verb = i < argc ? @(argv[i]) : @"list";
		NSArray<SPPane *> *panes = SPPanesInDirectories(SPExtensionDirectories(root));
		if ([verb isEqualToString: @"list"]) {
			for (SPPane *p in panes)
				printf("%s\t%s\t%s\t%s\n", p.name.UTF8String, p.identifier.UTF8String, p.legacyIdentifier.UTF8String ?: "-",
				       [[[p.attributes.allKeys sortedArrayUsingSelector: @selector(compare:)] componentsJoinedByString: @","] UTF8String]);
		} else if ([verb isEqualToString: @"ids"]) {
			for (SPPane *p in panes) printf("%s\n", p.identifier.UTF8String);
		} else if ([verb isEqualToString: @"resolve"] && i + 1 < argc) {
			NSString *anchor = nil;
			SPPane *p = SPPaneForURL(panes, @(argv[i + 1]), &anchor);
			if (!p) return 1;
			printf("%s\t%s\n", p.identifier.UTF8String, anchor.UTF8String ?: "-");
		} else {
			fprintf(stderr, "usage: settingspanes [-r ROOT] list | ids | resolve URL\n");
			return 2;
		}
	}
	return 0;
}
