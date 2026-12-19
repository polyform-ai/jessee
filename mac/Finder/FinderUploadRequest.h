#import <Foundation/Foundation.h>

static inline NSURL *JesSeeWriteRequest(NSURL *group, NSURL *host, NSURL *file) {
  // Only the signed app and extension share this inbox. No path goes in a
  // distributed notification, command line, public URL scheme or clipboard.
  NSURL *inbox = [group URLByAppendingPathComponent:@"FinderUploads" isDirectory:YES];
  NSURL *request = [inbox URLByAppendingPathComponent:
      [NSUUID.UUID.UUIDString stringByAppendingPathExtension:@"json"]];
  NSData *data = [NSJSONSerialization dataWithJSONObject:@{
    @"file": file.path, @"host": host.path,
    @"created": @(NSDate.date.timeIntervalSince1970)
  } options:0 error:nil];
  if (![NSFileManager.defaultManager createDirectoryAtURL:inbox withIntermediateDirectories:YES attributes:nil error:nil] ||
      ![data writeToURL:request options:NSDataWritingAtomic error:nil]) {
    return nil;
  }
  return request;
}

static inline void JesSeeWakeHost(void) {
  [NSDistributedNotificationCenter.defaultCenter
        postNotificationName:@"ai.polyform.jessee.finder.upload" object:nil
        userInfo:nil deliverImmediately:YES];
}
