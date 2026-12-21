// CalciteLauncher <-> Amethyst engine glue (iOS).
//
// Rust calls calcite_engine_launch() with a JSON request. We prepare the
// Amethyst environment (prefs, account, profile, game dir), download game
// files, wait for JIT and then hand the window over to Amethyst's
// SurfaceViewController, which starts the JVM.
#import <UIKit/UIKit.h>
#import <sys/stat.h>
#import <fcntl.h>
#import <unistd.h>
#import "JavaLauncher.h"
#import "LauncherPreferences.h"
#import "LauncherNavigationController.h"
#import "MinecraftResourceDownloadTask.h"
#import "MinecraftResourceUtils.h"
#import "PLProfiles.h"
#import "authenticator/BaseAuthenticator.h"
#import "SurfaceViewController.h"
#import "ios_uikit_bridge.h"
#import "utils.h"
#import "customcontrols/CustomControlsUtils.h"
#import "UIKit+hook.h"
#import "AFNetworking.h"
#import <objc/runtime.h>
#import <signal.h>
#import <execinfo.h>

extern BOOL isJailbroken;
extern void init_hookFunctions(void);
extern void init_hookUIKitConstructor(void);

static NSString *gStatus = @"idle";
static BOOL gBusy = NO;
static BOOL gPreInit = NO;

// Called from Rust. Returns 1 if the engine is linked in.
extern void calcite_force_all(void);
extern void calcite_airplay_start(void);
extern BOOL calcite_airplay_get(void);
extern void calcite_airplay_game_started(void);
int calcite_engine_probe(void) {
    calcite_force_all();
    calcite_airplay_start();
    (void)&launchJVM;
    (void)&loadPreferences;
    (void)[SurfaceViewController class];
    (void)[PLProfiles class];
    return 1;
}


// ---- crash breadcrumbs: read back by Rust on the next Play press ----
static char gCrumbPath[1024];
static void crumb(NSString *s) {
    if (!gCrumbPath[0]) return;
    FILE *f = fopen(gCrumbPath, "a");
    if (!f) return;
    fprintf(f, "%s\n", s.UTF8String);
    fflush(f); fsync(fileno(f)); fclose(f);
}
static void crashSignal(int sig) {
    int fd = open(gCrumbPath, O_WRONLY | O_APPEND | O_CREAT, 0644);
    if (fd >= 0) {
        char msg[64];
        int n = snprintf(msg, sizeof msg, "CRASH signal %d\n", sig);
        write(fd, msg, n);
        void *frames[24];
        int c = backtrace(frames, 24);
        backtrace_symbols_fd(frames, c, fd);
        close(fd);
    }
    signal(sig, SIG_DFL);
    raise(sig);
}
static void crashException(NSException *e) {
    crumb([NSString stringWithFormat:@"EXCEPTION %@: %@\n%@", e.name, e.reason, e.callStackSymbols]);
}
static void installCrumbs(NSString *ameHome) {
    NSString *p = [ameHome stringByAppendingPathComponent:@"last_launch.txt"];
    strlcpy(gCrumbPath, p.UTF8String, sizeof gCrumbPath);
    [[NSFileManager defaultManager] removeItemAtPath:p error:nil];
    NSSetUncaughtExceptionHandler(&crashException);
    int sigs[] = {SIGSEGV, SIGBUS, SIGILL, SIGABRT, SIGTRAP, SIGFPE};
    for (int i = 0; i < 6; i++) signal(sigs[i], crashSignal);
}

static void setStatus(NSString *s) {
    crumb([@"status: " stringByAppendingString:s]);
    @synchronized ([NSObject class]) { gStatus = [s copy]; }
    NSLog(@"[Calcite] %@", s);
}

// Returns "idle", "busy: <text>", "error: <text>" or "running".
const char *calcite_engine_status(void) {
    @synchronized ([NSObject class]) { return strdup(gStatus.UTF8String); }
}

static void fail(NSString *msg) {
    gBusy = NO;
    setStatus([@"error: " stringByAppendingString:msg]);
}

static void preInit(NSString *ameHome, NSString *bundlePath) {
    if (gPreInit) return;
    gPreInit = YES;
    NSFileManager *fm = NSFileManager.defaultManager;
    [fm createDirectoryAtPath:ameHome withIntermediateDirectories:YES attributes:nil error:nil];
    setenv("AME_HOME", ameHome.UTF8String, 1);
    setenv("BUNDLE_PATH", bundlePath.UTF8String, 1);
    isJailbroken = [fm fileExistsAtPath:[bundlePath stringByAppendingPathComponent:@"trollstore_jit"]];

    crumb(@"pre: loadPreferences");
    loadPreferences(NO);
    crumb(@"pre: hookFunctions");
    init_hookFunctions();
    crumb(@"pre: hookUIKit");
    init_hookUIKitConstructor();
    crumb(@"pre: hooks done");

    // DNS for the JVM
    NSString *resolv = [ameHome stringByAppendingPathComponent:@"resolv.conf"];
    if (![fm fileExistsAtPath:resolv]) {
        [@"nameserver 8.8.8.8\nnameserver 8.8.4.4" writeToFile:resolv atomically:YES encoding:NSUTF8StringEncoding error:nil];
    }

    // Shared game dir (versions/libraries/assets) used by Amethyst
    setPrefObject(@"general.game_directory", @"default");
    NSString *multidir = [ameHome stringByAppendingPathComponent:@"instances/default"];
    NSString *lasm = [ameHome stringByAppendingPathComponent:@"Library/Application Support/minecraft"];
    [fm createDirectoryAtPath:multidir withIntermediateDirectories:YES attributes:nil error:nil];
    [fm createDirectoryAtPath:[lasm stringByDeletingLastPathComponent] withIntermediateDirectories:YES attributes:nil error:nil];
    [fm removeItemAtPath:lasm error:nil];
    [fm createSymbolicLinkAtPath:lasm withDestinationPath:multidir error:nil];
    [fm changeCurrentDirectoryPath:lasm];
    setenv("GAME_DIR", lasm.UTF8String, 1);
    [fm createDirectoryAtPath:[ameHome stringByAppendingPathComponent:@"accounts"] withIntermediateDirectories:YES attributes:nil error:nil];
    [fm createDirectoryAtPath:[ameHome stringByAppendingPathComponent:@"controlmap/gamepads"] withIntermediateDirectories:YES attributes:nil error:nil];
    crumb(@"pre: controls");
    generateAndSaveDefaultControl();
    generateAndSaveDefaultControlForGamepad();

    // Bundled runtimes live in <App>.app/java_runtimes/java-N-openjdk
    NSMutableDictionary *homes = [getPrefObject(@"java.java_homes") mutableCopy] ?: [NSMutableDictionary new];
    for (NSString *v in @[@"8", @"17", @"21", @"25"]) homes[v] = @"internal";
    NSMutableDictionary *tags = [homes[@"0"] mutableCopy] ?: [NSMutableDictionary new];
    tags[@"1_16_5_older"] = @"8";
    tags[@"1_17_newer"] = @"17";
    tags[@"execute_jar"] = @"8";
    homes[@"0"] = tags;
    setPrefObject(@"java.java_homes", homes);
    toggleIsolatedPref(NO);
}

static void waitForJIT(void (^then)(void)) {
    if (isJITEnabled(false) || getPrefBool(@"debug.debug_skip_wait_jit")) { then(); return; }
    NSString *bid = NSBundle.mainBundle.bundleIdentifier;
    NSString *url;
    if (isJailbroken) {
        url = [NSString stringWithFormat:@"apple-magnifier://enable-jit?bundle-id=%@", bid];
    } else if (@available(iOS 17.4, *)) {
        url = [NSString stringWithFormat:@"stikjit://enable-jit?bundle-id=%@&pid=%d", bid, getpid()];
    } else {
        url = [NSString stringWithFormat:@"sidestore://sidejit-enable?pid=%d", getpid()];
    }
    setStatus(@"busy: Waiting for JIT (enable it in StikDebug / SideStore)");
    [UIApplication.sharedApplication openURL:[NSURL URLWithString:url] options:@{} completionHandler:nil];
    dispatch_source_t timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
    dispatch_source_set_timer(timer, DISPATCH_TIME_NOW, 200 * NSEC_PER_MSEC, 50 * NSEC_PER_MSEC);
    dispatch_source_set_event_handler(timer, ^{
        if (isJITEnabled(false)) {
            dispatch_source_cancel(timer);
            then();
        }
    });
    dispatch_resume(timer);
}

static void startGame(MinecraftResourceDownloadTask *task) {
    waitForJIT(^{
        setStatus(@"busy: Starting game");
        UIWindow *window = UIWindow.mainWindow ?: UIApplication.sharedApplication.windows.firstObject;
        setStatus(@"running");
        crumb(@"stage: launching surface VC");
        UIKit_launchMinecraftSurfaceVC(window, task.metadata);
        calcite_airplay_game_started();
    });
}

static NSString *writeAccount(NSDictionary *req) {
    NSString *name = req[@"username"];
    NSString *home = @(getenv("AME_HOME"));
    NSMutableDictionary *acc = [NSMutableDictionary new];
    acc[@"username"] = name;
    acc[@"profileId"] = req[@"uuid"] ?: @"00000000-0000-0000-0000-000000000000";
    acc[@"accessToken"] = req[@"accessToken"] ?: @"0";
    acc[@"clientToken"] = @"0";
    // expiresAt == 0 makes Amethyst treat this as a plain token account, so it
    // never tries to refresh through its own Microsoft flow (Calcite does that).
    acc[@"expiresAt"] = @0;
    // Satisfies Amethyst's download ownership check; Calcite gates accounts itself.
    acc[@"xboxGamertag"] = name;
    NSData *data = [NSJSONSerialization dataWithJSONObject:acc options:0 error:nil];
    NSString *path = [NSString stringWithFormat:@"%@/accounts/%@.json", home, name];
    [data writeToFile:path atomically:YES];
    setPrefObject(@"internal.selected_account", name);
    BaseAuthenticator.current = [BaseAuthenticator loadSavedName:name];
    return BaseAuthenticator.current ? nil : @"Could not load account";
}

static void writeProfile(NSDictionary *req) {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSString *home = @(getenv("AME_HOME"));
    // gameDir is resolved as <home>/instances/default/<gameDir>, so link the instance in.
    NSString *link = [home stringByAppendingPathComponent:@"instances/default/calcite_instance"];
    [fm removeItemAtPath:link error:nil];
    [fm createDirectoryAtPath:req[@"gameDir"] withIntermediateDirectories:YES attributes:nil error:nil];
    [fm createSymbolicLinkAtPath:link withDestinationPath:req[@"gameDir"] error:nil];

    // Share Calcite's libraries dir so loader-generated jars (Forge/NeoForge patched
    // clients) are found where Amethyst expects them.
    NSString *libs = req[@"librariesDir"];
    if (libs.length) {
        NSString *amLibs = [@(getenv("GAME_DIR")) stringByAppendingPathComponent:@"libraries"];
        [fm createDirectoryAtPath:libs withIntermediateDirectories:YES attributes:nil error:nil];
        [fm removeItemAtPath:amLibs error:nil];
        [fm createSymbolicLinkAtPath:amLibs withDestinationPath:libs error:nil];
    }

    NSMutableDictionary *p = [NSMutableDictionary new];
    p[@"name"] = @"calcite";
    p[@"lastVersionId"] = req[@"versionId"];
    p[@"gameDir"] = @"./calcite_instance";
    p[@"javaVersion"] = [NSString stringWithFormat:@"%d", [req[@"javaMajor"] intValue]];
    NSString *rend = req[@"renderer"];
    if (rend.length && ![rend isEqualToString:@"auto"]) { p[@"renderer"] = rend; setPrefObject(@"video.renderer", rend); }
    else setPrefObject(@"video.renderer", @"auto");
    if ([req[@"javaArgs"] length]) p[@"javaArgs"] = req[@"javaArgs"];
    NSDictionary *root = @{@"profiles": @{@"calcite": p}, @"selectedProfile": @"calcite"};
    NSString *path = [@(getenv("GAME_DIR")) stringByAppendingPathComponent:@"launcher_profiles.json"];
    [[NSJSONSerialization dataWithJSONObject:root options:0 error:nil] writeToFile:path atomically:YES];
    [PLProfiles updateCurrent];

    NSNumber *mem = req[@"memoryMB"];
    if (mem.intValue > 0) {
        setPrefObject(@"java.auto_ram", @NO);
        setPrefObject(@"java.allocated_memory", mem);
    }
    setPrefObject(@"video.fullscreen_airplay", @(calcite_airplay_get()));
    if (req[@"resolutionScale"]) setPrefObject(@"video.resolution", req[@"resolutionScale"]);
}

// Returns 0 if the launch started, otherwise -1 (see calcite_engine_status()).
int calcite_engine_launch(const char *requestJson) {
    if (gBusy) return -1;
    NSData *d = [NSData dataWithBytes:requestJson length:strlen(requestJson)];
    NSDictionary *req = [NSJSONSerialization JSONObjectWithData:d options:0 error:nil];
    if (![req isKindOfClass:NSDictionary.class]) { fail(@"Bad launch request"); return -1; }
    gBusy = YES;
    setStatus(@"busy: Preparing");

    dispatch_async(dispatch_get_main_queue(), ^{
        @try {
            installCrumbs(req[@"ameHome"]);
            crumb(@"stage: preInit");
            preInit(req[@"ameHome"], NSBundle.mainBundle.bundlePath);
            crumb(@"stage: preInit done");
            crumb(@"stage: account");
            NSString *err = writeAccount(req);
            if (err) { fail(err); return; }
            crumb(@"stage: profile");
            writeProfile(req);
            crumb(@"stage: profile done");

            // Version manifest (Amethyst resolves vanilla ids through it).
            remoteVersionList = @[
                @{@"id": @"latest-release", @"type": @"release"},
                @{@"id": @"latest-snapshot", @"type": @"snapshot"}
            ].mutableCopy;
            setStatus(@"busy: Fetching version list");
            AFHTTPSessionManager *manager = [AFHTTPSessionManager manager];
            [manager GET:@"https://piston-meta.mojang.com/mc/game/version_manifest_v2.json" parameters:nil headers:nil progress:nil
                success:^(NSURLSessionTask *t, NSDictionary *resp) {
                    [remoteVersionList addObjectsFromArray:resp[@"versions"]];
                    setPrefObject(@"internal.latest_version", resp[@"latest"]);
                    MinecraftResourceDownloadTask *task = [MinecraftResourceDownloadTask new];
                    __weak MinecraftResourceDownloadTask *wt = task;
                    task.handleError = ^{ fail(@"Download failed (see latestlog)"); };
                    NSDictionary *ver = @{@"id": req[@"versionId"], @"type": req[@"versionType"] ?: @"release"};
                    setStatus(@"busy: Downloading game files");
                    [task downloadVersion:ver];
                    // Poll for completion.
                    dispatch_source_t timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
                    dispatch_source_set_timer(timer, DISPATCH_TIME_NOW, 250 * NSEC_PER_MSEC, 50 * NSEC_PER_MSEC);
                    dispatch_source_set_event_handler(timer, ^{
                        MinecraftResourceDownloadTask *tk = wt;
                        if (!tk) { dispatch_source_cancel(timer); return; }
                        if (!gBusy) { dispatch_source_cancel(timer); return; } // failed
                        if (tk.progress.finished && tk.metadata) {
                            dispatch_source_cancel(timer);
                            startGame(tk);
                        } else if (tk.progress.totalUnitCount > 0) {
                            setStatus([NSString stringWithFormat:@"busy: Downloading game files %d%%",
                                (int)(tk.progress.fractionCompleted * 100)]);
                        }
                    });
                    dispatch_resume(timer);
                    // keep the task alive until the timer ends
                    objc_setAssociatedObject(timer, "task", task, OBJC_ASSOCIATION_RETAIN);
                }
                failure:^(NSURLSessionTask *t, NSError *e) {
                    fail([@"Could not fetch version list: " stringByAppendingString:e.localizedDescription]);
                }];
        } @catch (NSException *ex) {
            fail(ex.reason ?: @"Unknown error");
        }
    });
    return 0;
}
