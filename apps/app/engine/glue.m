// CalciteLauncher <-> Amethyst engine glue (iOS).
#import <UIKit/UIKit.h>
#import "JavaLauncher.h"
#import "LauncherPreferences.h"
#import "PLProfiles.h"
#import "SurfaceViewController.h"

// Called from Rust. Returns 1 if the engine is linked in.
int calcite_engine_probe(void) {
    // Touch a few engine symbols so the linker has to resolve them.
    (void)&launchJVM;
    (void)&loadPreferences;
    (void)[SurfaceViewController class];
    (void)[PLProfiles class];
    return 1;
}
