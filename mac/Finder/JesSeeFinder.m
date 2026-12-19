#import <Cocoa/Cocoa.h>
#import <FinderSync/FinderSync.h>

@interface JesSeeFinder : FIFinderSync
@end

@implementation JesSeeFinder

- (instancetype)init {
  if ((self = [super init])) {
    // Finder supplies the selection on demand. No directory enumeration or badges.
    [FIFinderSyncController defaultController].directoryURLs =
        [NSSet setWithObject:[NSURL fileURLWithPath:@"/" isDirectory:YES]];
  }
  return self;
}

- (NSMenu *)menuForMenuKind:(FIMenuKind)kind {
  if (kind != FIMenuKindContextualMenuForItems) return nil;
  NSArray<NSURL *> *files = [FIFinderSyncController defaultController].selectedItemURLs;
  if (files.count != 1 || !files.firstObject.isFileURL || files.firstObject.hasDirectoryPath) return nil;
  NSMenu *menu = [NSMenu new];
  NSMenuItem *item = [menu addItemWithTitle:@"Upload with JesSee"
                                     action:@selector(upload:) keyEquivalent:@""];
  item.target = self;
  item.representedObject = files.firstObject;
  item.image = [[NSImage alloc] initWithContentsOfURL:
      [NSBundle.mainBundle URLForResource:@"JesSee" withExtension:@"icns"]];
  item.image.size = NSMakeSize(16, 16);
  return menu;
}

- (void)upload:(NSMenuItem *)item {
  // Use the host's existing service. Never send a file path through a public URL scheme.
  NSPasteboard *board = [NSPasteboard pasteboardWithUniqueName];
  BOOL sent = item.representedObject && [board writeObjects:@[item.representedObject]] &&
              NSPerformService(@"Upload with JesSee", board);
  [board releaseGlobally];
  if (!sent) {
    NSAlert *alert = [NSAlert new];
    alert.messageText = @"Couldn’t start the upload";
    alert.informativeText = @"Open JesSee and enable Upload with JesSee in Keyboard Shortcuts → Services, then try again.";
    [alert runModal];
  }
}
@end
