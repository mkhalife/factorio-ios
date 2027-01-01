#ifndef FACTORIO_RUNTIME_H
#define FACTORIO_RUNTIME_H

#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#import <UIKit/UIKit.h>

#ifdef __cplusplus
extern "C" {
#endif

/* SDLBridge.c functions exported by our iOS libSDL3.dylib (resolved dynamically
 * via dlsym so FactorioCompat.dylib has zero hard link cycle with libSDL3). */
void FIOSBridgeLoad(void *sdlHandle);
void FIOSKeyboard(int scancode, int down);
void FIOSTextInput(const char *utf8);
int  FIOSIsTextInputActive(void);
void FIOSMouseButton(int button, int down);
void FIOSMouseMoveAbs(float normX, float normY);
void FIOSMouseMoveRel(float dx, float dy);
void FIOSMouseWheel(float dx, float dy);
int  FIOSGetPointer(float *normX, float *normY);
void FIOSSetReservedBottom(float pts);
float FIOSGetReservedBottom(void);
void FIOSSetCornerMargin(float pts);
float FIOSGetCornerMargin(void);
void FIOSSetRenderScale(float scale);
float FIOSGetRenderScale(float nativeScale);
void FIOSRequestLayoutUpdate(void);
void FIOSGetWindowMetrics(int *winW, int *winH, int *pixW, int *pixH);

/* SDL3 constants (avoid hard header coupling inside runtime/). */
#define FIOS_MOUSE_LEFT   1
#define FIOS_MOUSE_MIDDLE 2
#define FIOS_MOUSE_RIGHT  3

typedef NS_ENUM(NSInteger, FIOSControlScheme) {
    FIOSControlSchemeDirectTouch = 0,
    FIOSControlSchemeTwinStick   = 1,
    FIOSControlSchemeTrackpad    = 2,
    FIOSControlSchemeDirectAim   = 3,
};

typedef NS_ENUM(NSInteger, FIOSFPSCap) {
    FIOSFPSCap60       = 60,
    FIOSFPSCap30       = 30,
    FIOSFPSCapUncapped = 0,
};

/* MetalThermalCompat.m */
void FIOSPrepareMetalCompatibility(id<MTLDevice> device);
void FIOSSetTargetFPS(FIOSFPSCap cap);
FIOSFPSCap FIOSGetTargetFPS(void);
void FIOSSetPreferredRenderScale(float scale); /* 0 = native, 1.5, 2.0, 2.5, 3.0 */
float FIOSGetPreferredRenderScale(void);
float FIOSGetEffectiveRenderScale(void);
void FIOSSetAutoThermalGuard(BOOL enabled);
BOOL FIOSGetAutoThermalGuard(void);
double FIOSGetMeasuredFPS(void);
double FIOSGetResidentMemoryMB(void);
NSString *FIOSGetThermalStateLabel(void);
NSProcessInfoThermalState FIOSGetThermalState(void);
void FIOSSetCornerInsetEnabled(BOOL enabled);
BOOL FIOSGetCornerInsetEnabled(void);

/* SaveSyncManager.m */
void FIOSSaveSyncInitialize(NSString *localSavesPath);
void FIOSSaveSyncNow(BOOL interactive, void (^completion)(NSString *status));
void FIOSSaveSyncFlushSync(void);
void FIOSSaveSyncPresentFolderPicker(UIViewController *presenter, void (^completion)(NSString *status));
BOOL FIOSSaveSyncHasFolder(void);
NSString *FIOSSaveSyncStatusText(void);
NSString *FIOSSaveSyncFolderName(void);

/* TouchOverlay.m */
void FIOSInstallTouchControls(void);
UIViewController *FIOSActiveViewController(void);

#ifdef __cplusplus
}
#endif

#endif /* FACTORIO_RUNTIME_H */
