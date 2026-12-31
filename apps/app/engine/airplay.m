// AirPlay / external display support for CalciteLauncher.
//
// Ported from MeloNX's Air.swift (itself based on heestand-xyz/AirKit, MIT):
// watch for an external UIScreen, give it a UIWindow on the matching
// UIWindowScene, and hand that window to Amethyst's SurfaceViewController
// (switchToExternalDisplay / switchToInternalDisplay), which moves the game
// picture there while the touch controls stay on the device.
#import <UIKit/UIKit.h>
#import "SurfaceViewController.h"

extern UIWindow *externalWindow; // weak global read by Amethyst's UIWindow.externalWindow

static NSString *const kAirplayKey = @"calcite.airplay";
static UIWindow *gAirWindow;
static UIScreen *gAirScreen;
static BOOL gObserving;

BOOL calcite_airplay_get(void) {
    id v = [NSUserDefaults.standardUserDefaults objectForKey:kAirplayKey];
    return v ? [v boolValue] : YES;
}

static SurfaceViewController *surfaceVC(void) {
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class]) continue;
        for (UIWindow *w in ((UIWindowScene *)scene).windows) {
            if ([w.rootViewController isKindOfClass:SurfaceViewController.class])
                return (SurfaceViewController *)w.rootViewController;
        }
    }
    return nil;
}

// iOS mirrors the whole device to a display that has no window of its own, so
// "off" must keep a black window there; hiding it would still show the game.
static void blankExternal(void) {
    if (!gAirWindow) return;
    gAirWindow.rootViewController = [UIViewController new];
    gAirWindow.rootViewController.view.backgroundColor = UIColor.blackColor;
    gAirWindow.hidden = NO;
}

static void applyToGame(BOOL external) {
    SurfaceViewController *vc = surfaceVC();
    if (!vc || !gAirWindow) return;
    UIView *surface = [vc valueForKey:@"surfaceView"];
    BOOL isExternal = surface.window == gAirWindow;
    // The engine's switch methods must not run twice in the same direction.
    if (external && calcite_airplay_get()) {
        if (!isExternal) [vc switchToExternalDisplay];
    } else if (isExternal) {
        [vc switchToInternalDisplay];
        blankExternal();
    }
}

static UIWindowScene *sceneForScreen(UIScreen *screen) {
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if ([scene isKindOfClass:UIWindowScene.class] && ((UIWindowScene *)scene).screen == screen)
            return (UIWindowScene *)scene;
    }
    return nil;
}

static void addScreenAttempt(UIScreen *screen, int attempt);

static void addScreen(UIScreen *screen, BOOL retry) {
    addScreenAttempt(screen, retry ? 0 : 99);
}

// Some hosts (e.g. LiveContainer + SideStore) create the external scene late or not
// at all, so retry for a few seconds and finally fall back to a plain screen-bound window.
static void addScreenAttempt(UIScreen *screen, int attempt) {
    if (gAirWindow) return;
    UIWindowScene *scene = sceneForScreen(screen);
    if (!scene && attempt < 10) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 500 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
            addScreenAttempt(screen, attempt + 1);
        });
        return;
    }
    gAirScreen = screen;
    if (scene) {
        gAirWindow = [[UIWindow alloc] initWithWindowScene:scene];
    } else {
        gAirWindow = [[UIWindow alloc] initWithFrame:screen.bounds];
        gAirWindow.screen = screen;
    }
    gAirWindow.frame = screen.bounds;
    gAirWindow.rootViewController = [UIViewController new];
    gAirWindow.rootViewController.view.backgroundColor = UIColor.blackColor;
    gAirWindow.hidden = NO;
    externalWindow = gAirWindow;
    applyToGame(YES);
}

static void removeScreen(void) {
    applyToGame(NO);
    gAirWindow.hidden = YES;
    gAirWindow = nil;
    gAirScreen = nil;
    externalWindow = nil;
}

static void check(void) {
    for (UIScreen *s in UIScreen.screens) {
        if (s != UIScreen.mainScreen && !gAirWindow) { addScreen(s, YES); return; }
    }
}

// Start watching for external displays (safe to call more than once).
void calcite_airplay_start(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!gObserving) {
            gObserving = YES;
            NSNotificationCenter *nc = NSNotificationCenter.defaultCenter;
            [nc addObserverForName:UIScreenDidConnectNotification object:nil queue:NSOperationQueue.mainQueue
                        usingBlock:^(NSNotification *n) {
                if ([n.object isKindOfClass:UIScreen.class]) addScreen(n.object, YES);
            }];
            [nc addObserverForName:UISceneWillConnectNotification object:nil queue:NSOperationQueue.mainQueue
                        usingBlock:^(NSNotification *n) {
                if (!gAirWindow) dispatch_async(dispatch_get_main_queue(), ^{ check(); });
            }];
            [nc addObserverForName:UIScreenDidDisconnectNotification object:nil queue:NSOperationQueue.mainQueue
                        usingBlock:^(NSNotification *n) { removeScreen(); }];
        }
        check();
    });
}

void calcite_airplay_set(BOOL enabled) {
    [NSUserDefaults.standardUserDefaults setBool:enabled forKey:kAirplayKey];
    dispatch_async(dispatch_get_main_queue(), ^{
        if (enabled) { check(); applyToGame(YES); }
        else applyToGame(NO);
    });
}

// Called right after the game screen is up so an already-connected display is used.
void calcite_airplay_game_started(void) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 1500 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        check();
        if (gAirWindow) applyToGame(YES);
    });
}

// ---- tiny string settings store (renderer, resolution) shared with Rust ----
// Returned strings are static-lifetime copies owned by a small ring buffer.
const char *calcite_setting_get(const char *key) {
    static char bufs[4][128];
    static int idx = 0;
    NSString *k = [@"calcite." stringByAppendingString:@(key)];
    NSString *v = [NSUserDefaults.standardUserDefaults stringForKey:k];
    char *b = bufs[idx++ & 3];
    strlcpy(b, v ? v.UTF8String : "", 128);
    return b;
}

void calcite_setting_set(const char *key, const char *value) {
    NSString *k = [@"calcite." stringByAppendingString:@(key)];
    [NSUserDefaults.standardUserDefaults setObject:@(value) forKey:k];
}

// The game is gone (launcher restored): blank the external window until the next game.
void calcite_airplay_game_ended(void) {
    blankExternal();
}
