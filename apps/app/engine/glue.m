// CalciteLauncher <-> Amethyst engine glue (iOS).
//
// Rust calls calcite_engine_launch() with a JSON request. We prepare the
// Amethyst environment (prefs, account, profile, game dir), download game
// files, wait for JIT and then hand the window over to Amethyst's
// SurfaceViewController, which starts the JVM.
#import <UIKit/UIKit.h>
#import <QuartzCore/CAMetalLayer.h>
#import <sys/stat.h>
#import <fcntl.h>
#import <unistd.h>
#import "JavaLauncher.h"
#import "LauncherPreferences.h"
#import "LauncherNavigationController.h"
#import "MinecraftResourceDownloadTask.h"
#import "MinecraftResourceUtils.h"
#import "PLProfiles.h"
#import "PLLogOutputView.h"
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
    static char buf[1024];
    @synchronized ([NSObject class]) { strlcpy(buf, gStatus.UTF8String, sizeof buf); }
    return buf;
}

static void fail(NSString *msg) {
    gBusy = NO;
    setStatus([@"error: " stringByAppendingString:msg]);
}


// ---- stdio -> latestlog.txt (port of main.m init_redirectStdio) ----
extern BOOL canAppendToLog;
static void redirectStdio(NSString *ameHome) {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSString *curr = [ameHome stringByAppendingPathComponent:@"latestlog.txt"];
    NSString *old = [ameHome stringByAppendingPathComponent:@"latestlog.old.txt"];
    [fm removeItemAtPath:old error:nil];
    [fm moveItemAtPath:curr toPath:old error:nil];
    [fm createFileAtPath:curr contents:nil attributes:nil];
    NSFileHandle *file = [NSFileHandle fileHandleForWritingAtPath:curr];
    if (!file) return;
    setvbuf(stdout, 0, _IOLBF, 0);
    setvbuf(stderr, 0, _IONBF, 0);
    static int pfd[2];
    if (pipe(pfd) != 0) return;
    dup2(pfd[1], fileno(stdout));
    dup2(pfd[1], fileno(stderr));
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        ssize_t n;
        char buf[2048];
        while ((n = read(pfd[0], buf, sizeof(buf) - 1)) > 0) {
            buf[n] = '\0';
            // keep the session id out of logs
            char *sess = strstr(buf, "(Session ID is ");
            if (sess) { strcpy(sess, "(Session ID is <censored>)\n"); n = strlen(buf); }
            if (canAppendToLog) [PLLogOutputView appendToLog:@(buf)];
            [file writeData:[NSData dataWithBytes:buf length:n]];
            [file synchronizeFile];
        }
        [file closeFile];
    });
}

// ---- launcher overlay: keep the Calcite UI on top until the Mojang screen ----
static UIViewController *gLauncherVC;
static UIWindow *gWindow;
static BOOL gLaunchedOnce;
static BOOL gPlaying;
static NSDictionary *gLastMetadata;

extern void calcite_airplay_game_ended(void);

static void showLauncher(void) {
    if (!gLauncherVC) return;
    gLauncherVC.view.hidden = NO;
}

static void restoreLauncher(void) {
    if (!gLauncherVC || !gWindow) return;
    UIViewController *vc = gLauncherVC;
    [vc willMoveToParentViewController:nil];
    [vc.view removeFromSuperview];
    [vc removeFromParentViewController];
    vc.view.hidden = NO;
    gWindow.rootViewController = vc;
    [gWindow makeKeyAndVisible];
    calcite_airplay_game_ended();
}

// Once libjli can find main() it calls it again on a new thread to start the VM.
// That second call must go back into JLI, not start the launcher UI again.
int calcite_jli_reenter(int argc, char **argv, int *result) {
    if (!pJLI_Launch) return 0;
    *result = pJLI_Launch(argc, (const char **)argv,
                          0, NULL, 0, NULL,
                          "1.8.0-internal", "1.8", "java", "openjdk",
                          JNI_FALSE, JNI_TRUE, JNI_FALSE, JNI_TRUE);
    return 1;
}

static void installSurface(UIWindow *window, NSDictionary *metadata);
static void installExitHook(void) {
    static BOOL done;
    if (done) return;
    done = YES;
    Method m = class_getClassMethod(PLLogOutputView.class, @selector(handleExitCode:));
    if (!m) return;
    IMP imp = imp_implementationWithBlock(^BOOL(id cls, int code) {
        dispatch_async(dispatch_get_main_queue(), ^{
            setStatus([NSString stringWithFormat:@"exited: %d", code]);
            gBusy = NO;
            if (!gPlaying) gLaunchedOnce = NO; // failed before the game started: allow another try
            restoreLauncher();
        });
        return YES; // JVM thread stays parked; relaunch needs an app restart
    });
    method_setImplementation(m, imp);
}

static void showGame(NSString *why) {
    if (gPlaying) return;
    gPlaying = YES;
    crumb([@"stage: hiding launcher, " stringByAppendingString:why]);
    gLauncherVC.view.hidden = YES;
    setStatus(@"playing");
}

// Writes what is actually on screen to the live log, to debug a black screen.
static void dumpViews(UIView *v, int depth) {
    if (depth > 6 || v == gLauncherVC.view) {
        if (v == gLauncherVC.view) NSLog(@"[Screen] %*s(launcher) hidden=%d", depth * 2, "", v.hidden);
        return;
    }
    NSString *extra = @"";
    if ([v.layer isKindOfClass:CAMetalLayer.class]) {
        CGSize d = ((CAMetalLayer *)v.layer).drawableSize;
        extra = [NSString stringWithFormat:@" metal drawable=%.0fx%.0f", d.width, d.height];
    }
    CGFloat white = -1, alpha = 0;
    [v.backgroundColor getWhite:&white alpha:&alpha];
    NSLog(@"[Screen] %*s%@ frame=%@ hidden=%d alpha=%.1f bg=%.1f/%.1f%@", depth * 2, "",
          NSStringFromClass(v.class), NSStringFromCGRect(v.frame), v.hidden, v.alpha, white, alpha, extra);
    for (UIView *c in v.subviews) dumpViews(c, depth + 1);
}

static void dumpScreen(void) {
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class]) continue;
        for (UIWindow *w in ((UIWindowScene *)scene).windows) {
            NSLog(@"[Screen] window %@ level=%.0f hidden=%d game=%d", NSStringFromClass(w.class),
                  w.windowLevel, w.hidden, w == gWindow);
            dumpViews(w, 1);
        }
    }
}

// Called by the engine after every frame it presents (see build.rs).
void calcite_frame_swapped(void) {
    static unsigned long frames;
    unsigned long n = ++frames;
    if (n == 1) {
        NSLog(@"[Screen] first frame presented");
        dispatch_async(dispatch_get_main_queue(), ^{
            showGame(@"first frame");
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
                NSLog(@"[Screen] frames after 5s: %lu", frames);
                dumpScreen();
            });
        });
    } else if (n == 600) {
        NSLog(@"[Screen] 600 frames presented");
    }
}

static void watchForGameWindow(void) {
    NSString *path = [@(getenv("AME_HOME")) stringByAppendingPathComponent:@"latestlog.txt"];
    NSArray *needles = @[@"Reloading ResourceManager", @"Backend library", @"LWJGL Version", @"OpenAL initialized"];
    __block unsigned long long offset = 0;
    dispatch_source_t timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
    dispatch_source_set_timer(timer, DISPATCH_TIME_NOW, 300 * NSEC_PER_MSEC, 50 * NSEC_PER_MSEC);
    dispatch_source_set_event_handler(timer, ^{
        NSFileHandle *fh = [NSFileHandle fileHandleForReadingAtPath:path];
        if (!fh) return;
        [fh seekToFileOffset:offset];
        NSData *data = [fh readDataToEndOfFile];
        [fh closeFile];
        if (!data.length) return;
        offset += data.length;
        NSString *text = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] ?: @"";
        for (NSString *n in needles) {
            if ([text containsString:n]) {
                dispatch_source_cancel(timer);
                showGame(n);
                return;
            }
        }
    });
    dispatch_resume(timer);
}

// The engine finds its window through this global, which its own SceneDelegate
// (not used here) would normally set. Without it engine alerts are invisible.
extern __weak UIWindow *mainWindow;

static void installSurface(UIWindow *window, NSDictionary *metadata) {
    mainWindow = window;
    gLastMetadata = metadata;
    crumb(@"stage: launching surface VC");
    gWindow = window;
    gLauncherVC = window.rootViewController;
    SurfaceViewController *svc = [[SurfaceViewController alloc] initWithMetadata:metadata];
    window.rootViewController = svc;
    [window makeKeyAndVisible];
    if (gLauncherVC) {
        [svc addChildViewController:gLauncherVC];
        gLauncherVC.view.frame = svc.view.bounds;
        gLauncherVC.view.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        [svc.view addSubview:gLauncherVC.view];
        [gLauncherVC didMoveToParentViewController:svc];
    }
    watchForGameWindow();
}

static void preInit(NSString *ameHome, NSString *bundlePath) {
    if (gPreInit) return;
    gPreInit = YES;
    NSFileManager *fm = NSFileManager.defaultManager;
    [fm createDirectoryAtPath:ameHome withIntermediateDirectories:YES attributes:nil error:nil];
    setenv("AME_HOME", ameHome.UTF8String, 1);
    setenv("BUNDLE_PATH", bundlePath.UTF8String, 1);
    isJailbroken = [fm fileExistsAtPath:[bundlePath stringByAppendingPathComponent:@"trollstore_jit"]];

    redirectStdio(ameHome);
    crumb(@"pre: loadPreferences");
    loadPreferences(NO);
    crumb(@"pre: hookFunctions");
    init_hookFunctions();
    crumb(@"pre: hookUIKit");
    init_hookUIKitConstructor();
    crumb(@"pre: hooks done");
    installExitHook();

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
        gLaunchedOnce = YES;
        installSurface(window, task.metadata);
        calcite_airplay_game_started();
    });
}

static NSString *writeAccount(NSDictionary *req) {
    NSString *name = req[@"username"];
    NSString *home = @(getenv("AME_HOME"));
    NSMutableDictionary *acc = [NSMutableDictionary new];
    acc[@"username"] = name;
    acc[@"profileId"] = req[@"uuid"] ?: @"00000000-0000-0000-0000-000000000000";
    // Amethyst censors the token in logs by string replacement, so a token like "0" mangles every 0.
    NSString *tok = req[@"accessToken"];
    if (tok.length < 8) tok = @"CalciteOfflineToken";
    acc[@"accessToken"] = tok;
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

    NSString *assets = req[@"assetsDir"];
    if (assets.length) {
        NSString *amAssets = [@(getenv("GAME_DIR")) stringByAppendingPathComponent:@"assets"];
        [fm createDirectoryAtPath:assets withIntermediateDirectories:YES attributes:nil error:nil];
        [fm removeItemAtPath:amAssets error:nil];
        [fm createSymbolicLinkAtPath:amAssets withDestinationPath:assets error:nil];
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
    if (gLaunchedOnce) { fail(@"Minecraft can only be started once per app session. Fully close and reopen CalciteLauncher to play again."); return -1; }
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

// "Open folder" on iOS: jump to the folder in Files (Filza on a jailbreak).
void calcite_open_folder(const char *cpath) {
    NSString *path = [@(cpath) stringByResolvingSymlinksInPath];
    dispatch_async(dispatch_get_main_queue(), ^{
        BOOL dir = NO;
        if (![NSFileManager.defaultManager fileExistsAtPath:path isDirectory:&dir]) return;
        NSString *folder = dir ? path : path.stringByDeletingLastPathComponent;
        // Sandbox containers live under /private/var; Files wants that form.
        if ([folder hasPrefix:@"/var/"]) folder = [@"/private" stringByAppendingString:folder];
        NSString *enc = [folder stringByAddingPercentEncodingWithAllowedCharacters:NSCharacterSet.URLPathAllowedCharacterSet];
        BOOL jb = [NSFileManager.defaultManager fileExistsAtPath:
                   [NSBundle.mainBundle.bundlePath stringByAppendingPathComponent:@"trollstore_jit"]];
        NSURL *url = [NSURL URLWithString:[(jb ? @"filza://view" : @"shareddocuments://") stringByAppendingString:enc]];
        [UIApplication.sharedApplication openURL:url options:@{} completionHandler:^(BOOL ok) {
            NSLog(@"[Calcite] open folder %@ -> %d", folder, ok);
            if (ok) return;
            UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Could not open the folder"
                message:folder preferredStyle:UIAlertControllerStyleAlert];
            [a addAction:[UIAlertAction actionWithTitle:@"Copy path" style:UIAlertActionStyleDefault
                handler:^(UIAlertAction *x) { UIPasteboard.generalPasteboard.string = folder; }]];
            [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleCancel handler:nil]];
            UIViewController *top = nil;
            for (UIScene *s in UIApplication.sharedApplication.connectedScenes) {
                if (![s isKindOfClass:UIWindowScene.class]) continue;
                for (UIWindow *w in ((UIWindowScene *)s).windows) if (w.isKeyWindow) top = w.rootViewController;
            }
            while (top.presentedViewController) top = top.presentedViewController;
            [top presentViewController:a animated:YES completion:nil];
        }];
    });
}

// ---- Files shared to the app -> Documents/CalciteLauncher/imports ----
// The launcher UI watches that folder and asks where to install each file.
static void calcite_import_url(NSURL *url) {
    if (!url.isFileURL) return;
    NSString *ext = url.pathExtension.lowercaseString;
    if (![@[@"jar", @"mrpack", @"zip"] containsObject:ext]) return;
    NSString *docs = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject;
    NSString *dir = [docs stringByAppendingPathComponent:@"CalciteLauncher/imports"];
    NSFileManager *fm = NSFileManager.defaultManager;
    [fm createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    if ([url.path.stringByResolvingSymlinksInPath hasPrefix:dir.stringByResolvingSymlinksInPath]) return;
    // The access granted by the share sheet belongs to this NSURL object.
    BOOL scoped = [url startAccessingSecurityScopedResource];
    NSString *dest = [dir stringByAppendingPathComponent:url.lastPathComponent];
    NSString *partial = [dest stringByAppendingString:@".partial"];
    [fm removeItemAtPath:partial error:nil];
    NSError *error = nil;
    if ([fm copyItemAtPath:url.path toPath:partial error:&error]) {
        [fm removeItemAtPath:dest error:nil];
        [fm moveItemAtPath:partial toPath:dest error:nil];
        // "Copy to" leaves its own copy in Documents/Inbox.
        if ([url.path.stringByDeletingLastPathComponent.lastPathComponent isEqualToString:@"Inbox"])
            [fm removeItemAtPath:url.path error:nil];
    } else {
        NSLog(@"[Import] could not copy %@: %@", url.lastPathComponent, error);
    }
    if (scoped) [url stopAccessingSecurityScopedResource];
}

@interface CalciteImportHooks : NSObject
@end
@implementation CalciteImportHooks
+ (void)load {
    // Scene-based delivery: the app framework reads the URL from this object.
    Method getter = class_getInstanceMethod(UIOpenURLContext.class, @selector(URL));
    if (getter) {
        NSURL *(*original)(id, SEL) = (void *)method_getImplementation(getter);
        method_setImplementation(getter, imp_implementationWithBlock(^NSURL *(id context) {
            NSURL *url = original(context, @selector(URL));
            calcite_import_url(url);
            return url;
        }));
    }
    // Delegate-based delivery, used when the app has no scene manifest.
    [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationDidFinishLaunchingNotification
        object:nil queue:nil usingBlock:^(NSNotification *note) {
        id delegate = UIApplication.sharedApplication.delegate;
        SEL sel = @selector(application:openURL:options:);
        Method open = class_getInstanceMethod([delegate class], sel);
        if (!open) return;
        void (*original)(id, SEL, id, id, id) = (void *)method_getImplementation(open);
        method_setImplementation(open, imp_implementationWithBlock(^BOOL(id me, UIApplication *app, NSURL *url, NSDictionary *options) {
            calcite_import_url(url);
            original(me, sel, app, url, options);
            return YES;
        }));
    }];
}
@end
