// Run the real extension writer and wake-up in a separate process. The test
// supplies a temporary directory in place of a signed app group's container.
#import "../../Finder/FinderUploadRequest.h"

int main(int argc, const char *argv[]) {
  @autoreleasepool {
    if (argc != 4) return 2;
    NSURL *group = [NSURL fileURLWithPath:@(argv[1]) isDirectory:YES];
    NSURL *host = [NSURL fileURLWithPath:@(argv[2]) isDirectory:YES];
    NSURL *file = [NSURL fileURLWithPath:@(argv[3]) isDirectory:NO];
    if (!JesSeeWriteRequest(group, host, file)) return 1;
    JesSeeWakeHost();
    return 0;
  }
}
