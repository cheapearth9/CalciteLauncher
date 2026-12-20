// Stand-ins for pieces of Amethyst's launcher UI / third-party kits that we don't ship.
#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import "ALTServerConnection.h"
#import "UnzipKit.h"
#import "installer/FabricInstallViewController.h"
#import "installer/ForgeInstallViewController.h"
#import "installer/ModpackInstallViewController.h"

@implementation ALTServerManager
+ (instancetype)sharedManager { return nil; }
@end

@implementation UZKArchive
- (instancetype)initWithPath:(NSString *)filePath error:(NSError **)error { return nil; }
@end

@implementation FabricInstallViewController
@end
@implementation ForgeInstallViewController
@end
@implementation ModpackInstallViewController
@end

// liblzma (only used to unpack JREs, which are bundled pre-extracted)
int lzma_stream_decoder(void *strm, uint64_t memlimit, uint32_t flags) { return 11; }
int lzma_code(void *strm, int action) { return 11; }
void lzma_end(void *strm) {}
