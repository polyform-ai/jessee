#import <Cocoa/Cocoa.h>
#import <unistd.h>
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
  // Hand Finder a self-contained, menu-sized bitmap instead of the full app icon.
  NSURL *url = [[NSBundle bundleForClass:self.class] URLForResource:@"JesSeeMenu" withExtension:@"png"];
  NSImage *icon = url ? [[NSImage alloc] initWithContentsOfURL:url] : nil;
  icon.size = NSMakeSize(16, 16);
  item.image = icon ?: [NSImage imageWithSystemSymbolName:@"square.and.arrow.up"
                                 accessibilityDescription:@"Upload with JesSee"];
#if __MAC_OS_X_VERSION_MAX_ALLOWED >= 270000
  if (@available(macOS 27.0, *)) {
    item.preferredImageVisibility = NSMenuItemImageVisibilityVisible;
  }
#endif
  return menu;
}

- (void)showUploadError:(NSString *)detail {
  NSAlert *alert = [NSAlert new];
  alert.messageText = @"Couldn’t start the upload";
  alert.informativeText = detail;
  [alert.window setLevel:NSFloatingWindowLevel];
  [alert.window orderFrontRegardless];
  [alert runModal];
}

- (void)upload:(id)sender {
  // Finder reconstructs the menu. Ask it for the active selection at action time.
  NSArray<NSURL *> *files = [FIFinderSyncController defaultController].selectedItemURLs;
  if (files.count != 1 || !files.firstObject.isFileURL || files.firstObject.hasDirectoryPath) {
    [self showUploadError:@"Select one file in Finder and try again."];
    return;
  }

  NSFileManager *manager = NSFileManager.defaultManager;
  NSURL *group = [manager containerURLForSecurityApplicationGroupIdentifier:
      @"UQ2Q6U9BR8.ai.polyform.jessee.finder"];
  NSURL *host = NSBundle.mainBundle.bundleURL.URLByDeletingLastPathComponent
      .URLByDeletingLastPathComponent.URLByDeletingLastPathComponent;
  if (!group || ![host.pathExtension isEqualToString:@"app"]) {
    [self showUploadError:@"Open JesSee and use Import file in the Library."];
    return;
  }

  // Only the signed app and extension share this inbox. No path goes in a
  // distributed notification, command line, public URL scheme or clipboard.
  NSURL *inbox = [group URLByAppendingPathComponent:@"FinderUploads" isDirectory:YES];
  NSURL *request = [inbox URLByAppendingPathComponent:
      [NSUUID.UUID.UUIDString stringByAppendingPathExtension:@"json"]];
  NSData *data = [NSJSONSerialization dataWithJSONObject:@{
    @"file": files.firstObject.path, @"host": host.path,
    @"created": @(NSDate.date.timeIntervalSince1970)
  } options:0 error:nil];
  if (![manager createDirectoryAtURL:inbox withIntermediateDirectories:YES attributes:nil error:nil] ||
      ![data writeToURL:request options:NSDataWritingAtomic error:nil]) {
    [self showUploadError:@"JesSee couldn’t receive this file. Use Import file in the Library."];
    return;
  }

  // The app removes a request before processing it. Only the winner of the
  // removal race can upload it or report a delivery failure.
  void (^cancelRequest)(void) = ^{
    if (unlink(request.fileSystemRepresentation) == 0) {
      [self showUploadError:@"JesSee didn’t receive the file. Open the app and try again."];
    }
  };
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 15 * NSEC_PER_SEC),
                 dispatch_get_main_queue(), cancelRequest);
  NSWorkspaceOpenConfiguration *config = [NSWorkspaceOpenConfiguration configuration];
  config.activates = NO;
  [NSWorkspace.sharedWorkspace openApplicationAtURL:host configuration:config
      completionHandler:^(NSRunningApplication *app, NSError *error) {
    if (!app || error) {
      dispatch_async(dispatch_get_main_queue(), cancelRequest);
      return;
    }
    [NSDistributedNotificationCenter.defaultCenter
        postNotificationName:@"ai.polyform.jessee.finder.upload" object:nil
        userInfo:nil deliverImmediately:YES];
  }];
}
@end
