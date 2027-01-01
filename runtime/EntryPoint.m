/*
 * runtime/EntryPoint.m
 *
 * Entered via a single 16-byte LC_MAIN trampoline in Factorio's Mach-O header.
 * Zero edits to Factorio's __text instructions: we set SDL3_DYNAMIC_API to our
 * iOS libSDL3.dylib so Factorio's native SDL_DYNAPI loader redirects all 1,270
 * SDL3 calls cleanly.
 */
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#import <UIKit/UIKit.h>

#include <dlfcn.h>
#include <mach-o/dyld.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#import "FactorioRuntime.h"

typedef int (*MainFn)(int, char **);
typedef int (*SDLRunAppFn)(int, char **, MainFn, void *);

/* Function pointers resolved from libSDL3.dylib after dlopen(). */
static void (*p_FIOSKeyboard)(int, int);
static void (*p_FIOSTextInput)(const char *);
static int  (*p_FIOSIsTextInputActive)(void);
static void (*p_FIOSMouseButton)(int, int);
static void (*p_FIOSMouseMoveAbs)(float, float);
static void (*p_FIOSMouseMoveRel)(float, float);
static void (*p_FIOSMouseWheel)(float, float);
static int  (*p_FIOSGetPointer)(float *, float *);
static void (*p_FIOSSetReservedBottom)(float);
static float (*p_FIOSGetReservedBottom)(void);
static void (*p_FIOSSetCornerMargin)(float);
static float (*p_FIOSGetCornerMargin)(void);
static void (*p_FIOSSetRenderScale)(float);
static float (*p_FIOSGetRenderScale)(float);
static void (*p_FIOSRequestLayoutUpdate)(void);
static void (*p_FIOSGetWindowMetrics)(int *, int *, int *, int *);

void FIOSBridgeLoad(void *sdlHandle) {
    if (!sdlHandle) return;
    p_FIOSKeyboard           = dlsym(sdlHandle, "FIOSKeyboard");
    p_FIOSTextInput          = dlsym(sdlHandle, "FIOSTextInput");
    p_FIOSIsTextInputActive  = dlsym(sdlHandle, "FIOSIsTextInputActive");
    p_FIOSMouseButton        = dlsym(sdlHandle, "FIOSMouseButton");
    p_FIOSMouseMoveAbs       = dlsym(sdlHandle, "FIOSMouseMoveAbs");
    p_FIOSMouseMoveRel       = dlsym(sdlHandle, "FIOSMouseMoveRel");
    p_FIOSMouseWheel         = dlsym(sdlHandle, "FIOSMouseWheel");
    p_FIOSGetPointer         = dlsym(sdlHandle, "FIOSGetPointer");
    p_FIOSSetReservedBottom  = dlsym(sdlHandle, "FIOSSetReservedBottom");
    p_FIOSGetReservedBottom  = dlsym(sdlHandle, "FIOSGetReservedBottom");
    p_FIOSSetCornerMargin    = dlsym(sdlHandle, "FIOSSetCornerMargin");
    p_FIOSGetCornerMargin    = dlsym(sdlHandle, "FIOSGetCornerMargin");
    p_FIOSSetRenderScale     = dlsym(sdlHandle, "FIOSSetRenderScale");
    p_FIOSGetRenderScale     = dlsym(sdlHandle, "FIOSGetRenderScale");
    p_FIOSRequestLayoutUpdate = dlsym(sdlHandle, "FIOSRequestLayoutUpdate");
    p_FIOSGetWindowMetrics   = dlsym(sdlHandle, "FIOSGetWindowMetrics");
}

void FIOSKeyboard(int s, int d) { if (p_FIOSKeyboard) p_FIOSKeyboard(s, d); }
void FIOSTextInput(const char *t) { if (p_FIOSTextInput) p_FIOSTextInput(t); }
int  FIOSIsTextInputActive(void) { return p_FIOSIsTextInputActive ? p_FIOSIsTextInputActive() : 0; }
void FIOSMouseButton(int b, int d) { if (p_FIOSMouseButton) p_FIOSMouseButton(b, d); }
void FIOSMouseMoveAbs(float x, float y) { if (p_FIOSMouseMoveAbs) p_FIOSMouseMoveAbs(x, y); }
void FIOSMouseMoveRel(float dx, float dy) { if (p_FIOSMouseMoveRel) p_FIOSMouseMoveRel(dx, dy); }
void FIOSMouseWheel(float dx, float dy) { if (p_FIOSMouseWheel) p_FIOSMouseWheel(dx, dy); }
int  FIOSGetPointer(float *x, float *y) { return p_FIOSGetPointer ? p_FIOSGetPointer(x, y) : 0; }
void FIOSSetReservedBottom(float pts) { if (p_FIOSSetReservedBottom) p_FIOSSetReservedBottom(pts); }
float FIOSGetReservedBottom(void) { return p_FIOSGetReservedBottom ? p_FIOSGetReservedBottom() : 0.0f; }
void FIOSSetCornerMargin(float pts) { if (p_FIOSSetCornerMargin) p_FIOSSetCornerMargin(pts); }
float FIOSGetCornerMargin(void) { return p_FIOSGetCornerMargin ? p_FIOSGetCornerMargin() : 0.0f; }
void FIOSSetRenderScale(float s) { if (p_FIOSSetRenderScale) p_FIOSSetRenderScale(s); }
float FIOSGetRenderScale(float n) { return p_FIOSGetRenderScale ? p_FIOSGetRenderScale(n) : n; }
void FIOSRequestLayoutUpdate(void) { if (p_FIOSRequestLayoutUpdate) p_FIOSRequestLayoutUpdate(); }
void FIOSGetWindowMetrics(int *ww, int *wh, int *pw, int *ph) {
    if (p_FIOSGetWindowMetrics) {
        p_FIOSGetWindowMetrics(ww, wh, pw, ph);
    } else {
        if (ww) *ww = 0; if (wh) *wh = 0; if (pw) *pw = 0; if (ph) *ph = 0;
    }
}

static NSString *UpsertConfigLine(NSString *text, NSString *section, NSString *key, NSString *value, BOOL force) {
    NSArray<NSString *> *rawLines = [text componentsSeparatedByString:@"\n"];
    NSMutableArray<NSString *> *lines = [rawLines mutableCopy];
    BOOL inSection = NO;
    NSInteger sectionEnd = -1;
    NSString *prefix = [key stringByAppendingString:@"="];

    for (NSUInteger i = 0; i < lines.count; i++) {
        NSString *trimmed = [lines[i] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
        if ([trimmed hasPrefix:@"["] && [trimmed hasSuffix:@"]"]) {
            if (inSection) {
                sectionEnd = (NSInteger)i;
            }
            inSection = [trimmed isEqualToString:section];
            continue;
        }
        if (inSection) {
            if ([trimmed hasPrefix:prefix]) {
                if (force) {
                    lines[i] = [prefix stringByAppendingString:value];
                }
                return [lines componentsJoinedByString:@"\n"];
            }
            sectionEnd = (NSInteger)i + 1;
        }
    }

    NSString *entry = [prefix stringByAppendingString:value];
    if (sectionEnd >= 0) {
        [lines insertObject:entry atIndex:(NSUInteger)sectionEnd];
    } else {
        [lines addObject:section];
        [lines addObject:entry];
    }
    return [lines componentsJoinedByString:@"\n"];
}

static void EnsureMobileConfig(NSString *rootDir, NSString *userDir, NSString *dataDir) {
    NSString *configPath = [rootDir stringByAppendingPathComponent:@"config.ini"];
    NSFileManager *fm = NSFileManager.defaultManager;
    NSError *err = nil;

    [fm createDirectoryAtPath:[userDir stringByAppendingPathComponent:@"saves"]
  withIntermediateDirectories:YES
                   attributes:nil
                        error:&err];

    NSString *text = @"";
    BOOL firstRun = ![fm fileExistsAtPath:configPath];
    if (!firstRun) {
        text = [NSString stringWithContentsOfFile:configPath encoding:NSUTF8StringEncoding error:nil] ?: @"";
    }

    // Remove any legacy/non-standard keys we previously wrote
    for (NSString *bad in @[@"lights-render-quality=0.5", @"graphics-quality=high", @"full-screen=true", @"v-sync=true"]) {
        text = [text stringByReplacingOccurrencesOfString:[bad stringByAppendingString:@"\n"] withString:@""];
        text = [text stringByReplacingOccurrencesOfString:bad withString:@""];
    }

    // Always refresh container-relative paths (sandbox UUID can change on reinstall).
    text = UpsertConfigLine(text, @"[path]", @"read-data", dataDir, YES);
    text = UpsertConfigLine(text, @"[path]", @"write-data", userDir, YES);
    text = UpsertConfigLine(text, @"[general]", @"check-updates", @"false", YES);
    text = UpsertConfigLine(text, @"[other]", @"enable-crash-log-uploading", @"false", YES);

    NSUserDefaults *ud = NSUserDefaults.standardUserDefaults;
    BOOL migrateV5 = ![ud boolForKey:@"fios_config_v5_migrated"];
    BOOL migrateV6 = ![ud boolForKey:@"fios_config_v6_migrated"];

    // Smart mobile GPU/thermal defaults on first run (and one-time v5/v6 startup optimizations).
    if (firstRun || migrateV5 || migrateV6) {
        if (firstRun) {
            text = UpsertConfigLine(text, @"[graphics]", @"texture-compression-level", @"low-quality", YES);
            text = UpsertConfigLine(text, @"[graphics]", @"compress-virtual-atlas", @"true", YES);
            text = UpsertConfigLine(text, @"[graphics]", @"video-memory-usage", @"high", YES);
        }
        if (firstRun || migrateV5) {
            text = UpsertConfigLine(text, @"[graphics]", @"gpu-accelerated-compression", @"true", YES);
            text = UpsertConfigLine(text, @"[graphics]", @"gpu-accelerated-mipmap-compression", @"true", YES);
        }
        int spriteThreads = (int)MAX(2, MIN(8, (NSInteger)NSProcessInfo.processInfo.processorCount));
        text = UpsertConfigLine(text, @"[graphics]", @"cache-sprite-atlas", @"false", YES);
        text = UpsertConfigLine(text, @"[graphics]", @"max-sprite-loading-threads",
                                [NSString stringWithFormat:@"%d", spriteThreads], YES);
        if (migrateV5) {
            [ud setBool:YES forKey:@"fios_config_v5_migrated"];
        }
        if (migrateV6) {
            for (NSString *staleName in @[@"atlas-cache.dat", @"atlas-cache.tmp"]) {
                NSString *stalePath = [userDir stringByAppendingPathComponent:staleName];
                if ([fm fileExistsAtPath:stalePath]) {
                    if ([fm removeItemAtPath:stalePath error:nil]) {
                        fprintf(stderr, "FIOS: removed stale %s\n", staleName.UTF8String);
                    }
                }
            }
            [ud setBool:YES forKey:@"fios_config_v6_migrated"];
        }
    }

    text = [text stringByTrimmingCharactersInSet:NSCharacterSet.newlineCharacterSet];
    text = [text stringByAppendingString:@"\n"];

    [text writeToFile:configPath atomically:YES encoding:NSUTF8StringEncoding error:&err];
    if (err) {
        fprintf(stderr, "FIOS: failed to write config.ini: %s\n", err.localizedDescription.UTF8String);
    }
}

__attribute__((constructor))
static void FIOSPreInitDynamicSDL(void) {
    @autoreleasepool {
        NSString *bundlePath = NSBundle.mainBundle.bundlePath;
        if (!bundlePath.length) return;
        NSString *sdlPath = [bundlePath stringByAppendingPathComponent:@"Frameworks/libSDL3.dylib"];
        setenv("SDL3_DYNAMIC_API", sdlPath.fileSystemRepresentation, 1);
        setenv("SDL_HINT_TOUCH_MOUSE_EVENTS", "0", 1);
        setenv("SDL_HINT_MOUSE_TOUCH_EVENTS", "0", 1);
        setenv("SDL_IOS_ORIENTATIONS", "LandscapeLeft LandscapeRight Portrait", 1);
        fprintf(stderr, "FIOS: pre-init set SDL3_DYNAMIC_API=%s\n", sdlPath.fileSystemRepresentation);
    }
}

__attribute__((visibility("default")))
int FactorioIOSMain(int argc, char **argv) {
    MainFn originalMain = (MainFn)((char *)_dyld_get_image_header(0) + ORIGINAL_MAIN_OFFSET);

    NSString *bundlePath = NSBundle.mainBundle.bundlePath;
    NSString *sdlPath = [bundlePath stringByAppendingPathComponent:@"Frameworks/libSDL3.dylib"];

    // Activate Factorio 2.1.28's native SDL_DYNAPI loader BEFORE any SDL function runs!
    setenv("SDL3_DYNAMIC_API", sdlPath.fileSystemRepresentation, 1);
    setenv("SDL_HINT_TOUCH_MOUSE_EVENTS", "0", 1);
    setenv("SDL_HINT_MOUSE_TOUCH_EVENTS", "0", 1);
    setenv("SDL_IOS_ORIENTATIONS", "LandscapeLeft LandscapeRight Portrait", 1);
    fprintf(stderr, "FIOS: env SDL3_DYNAMIC_API=%s\n", getenv("SDL3_DYNAMIC_API") ?: "(null)");

    // Pre-open libSDL3.dylib and bind our FIOS bridge functions.
    void *sdlHandle = dlopen(sdlPath.fileSystemRepresentation, RTLD_NOW | RTLD_LOCAL);
    if (!sdlHandle) {
        fprintf(stderr, "FIOS: FATAL dlopen(libSDL3.dylib) failed: %s\n", dlerror());
        return 1;
    }
    FIOSBridgeLoad(sdlHandle);
    {
        typedef int (*DynApiFn)(unsigned int, void *, unsigned int);
        DynApiFn dyn = (DynApiFn)dlsym(sdlHandle, "SDL_DYNAPI_entry");
        fprintf(stderr, "FIOS: libSDL3 SDL_DYNAPI_entry=%p SDL_InitSubSystem=%p\n",
                (void *)dyn, dlsym(sdlHandle, "SDL_InitSubSystem"));
    }

    bool probeCore = (argc >= 2 && strcmp(argv[1], "--probe-core") == 0);
    bool probeBench = (argc >= 2 && strcmp(argv[1], "--probe-benchmark") == 0);
    bool isHeadless = probeCore || probeBench;
    for (int i = 1; i < argc; i++) {
        if (!strcmp(argv[i], "--version") || !strcmp(argv[i], "--help") ||
            !strcmp(argv[i], "--create") || !strcmp(argv[i], "--benchmark")) {
            isHeadless = true;
        }
    }

    @autoreleasepool {
        NSString *rootDir = [NSHomeDirectory() stringByAppendingPathComponent:@"Documents/Factorio"];
        NSString *userDir = [rootDir stringByAppendingPathComponent:@"user"];
        NSString *savesDir = [userDir stringByAppendingPathComponent:@"saves"];
        NSString *dataDir = [bundlePath stringByAppendingPathComponent:@"data"];
        NSString *configPath = [rootDir stringByAppendingPathComponent:@"config.ini"];

        if (argc == 1 || probeCore || probeBench) {
            EnsureMobileConfig(rootDir, userDir, dataDir);

            NSMutableArray<NSString *> *args = [@[[NSString stringWithUTF8String:argv[0]], @"--config", configPath] mutableCopy];
            if (probeCore) {
                NSString *settingsPath = [rootDir stringByAppendingPathComponent:@"map-gen-settings.json"];
                [@"{\"width\":64,\"height\":64,\"seed\":12345}" writeToFile:settingsPath
                                                                   atomically:YES
                                                                     encoding:NSUTF8StringEncoding
                                                                        error:nil];
                [args addObjectsFromArray:@[
                    @"--disable-audio",
                    @"--create", [userDir stringByAppendingPathComponent:@"probe-map.zip"],
                    @"--map-gen-settings", settingsPath
                ]];
            } else if (probeBench) {
                [args addObjectsFromArray:@[
                    @"--disable-audio",
                    @"--benchmark", [userDir stringByAppendingPathComponent:@"probe-map.zip"],
                    @"--benchmark-ticks", @"120"
                ]];
            } else {
                [args addObjectsFromArray:@[@"--force-metal", @"--graphics-quality", @"high"]];
            }

            argc = (int)args.count;
            char **owned = calloc((size_t)argc + 1, sizeof(char *));
            for (int i = 0; i < argc; i++) {
                owned[i] = strdup(args[(NSUInteger)i].UTF8String);
            }
            argv = owned;
        }

        if (isHeadless) {
            fprintf(stderr, "FIOS: running headless probe (SDL3_DYNAMIC_API=%s)\n", sdlPath.UTF8String);
            return originalMain(argc, argv);
        }

        // Load saved display/thermal preferences before SDL creates the Metal view.
        NSUserDefaults *ud = NSUserDefaults.standardUserDefaults;
        float savedScale = [ud objectForKey:@"fios_render_scale"] ? [ud floatForKey:@"fios_render_scale"] : 2.0f;
        BOOL defaultCornerInset = (UIDevice.currentDevice.userInterfaceIdiom != UIUserInterfaceIdiomPad);
        BOOL cornerInset = [ud objectForKey:@"fios_corner_inset"] ? [ud boolForKey:@"fios_corner_inset"] : defaultCornerInset;
        FIOSSetPreferredRenderScale(savedScale);
        FIOSSetCornerInsetEnabled(cornerInset);

        // Initialize iCloud Drive folder sync manager & pull latest saves before menu loads.
        FIOSSaveSyncInitialize(savesDir);
        atexit(FIOSSaveSyncFlushSync);
        FIOSSaveSyncNow(NO, nil);

        // Prepare Metal compatibility + 60 FPS pacing + thermal governor.
        id<MTLDevice> device = MTLCreateSystemDefaultDevice();
        FIOSPrepareMetalCompatibility(device);
        fprintf(stderr, "FIOS: Metal device=%s bc=%d apple7=%d mac1=%d\n",
                device.name.UTF8String ?: "none",
                device ? [device supportsBCTextureCompression] : 0,
                device ? [device supportsFamily:MTLGPUFamilyApple7] : 0,
                device ? [device supportsFamily:MTLGPUFamilyMac1] : 0);

        SDLRunAppFn sdlRunApp = (SDLRunAppFn)dlsym(sdlHandle, "SDL_RunApp");
        if (!sdlRunApp) {
            fprintf(stderr, "FIOS: FATAL SDL_RunApp missing from libSDL3.dylib\n");
            return 1;
        }

        // Keep screen awake during play (matching Bloodborne/Switch-2 ports).
        [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationDidBecomeActiveNotification
                                                        object:nil
                                                         queue:NSOperationQueue.mainQueue
                                                    usingBlock:^(NSNotification *note) {
            (void)note;
            UIApplication.sharedApplication.idleTimerDisabled = YES;
        }];

        FIOSInstallTouchControls();
        fprintf(stderr, "FIOS: entering SDL_RunApp with original Factorio main (offset=0x%lx)\n",
                (unsigned long)ORIGINAL_MAIN_OFFSET);
        int rc = sdlRunApp(argc, argv, originalMain, NULL);
        FIOSSaveSyncFlushSync();
        return rc;
    }
}
