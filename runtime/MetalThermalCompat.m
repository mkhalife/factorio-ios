/*
 * runtime/MetalThermalCompat.m
 *
 * - Supplies macOS-only MTLDevice.isDepth24Stencil8PixelFormatSupported -> NO
 * - Strict 60 FPS pacing via MTLCommandBuffer presentation timing + CADisplayLink ProMotion hint
 * - Dynamic CAMetalLayer render scale (1.5x / 2.0x / 2.5x / 3.0x)
 * - Auto Thermal Guard with hysteresis monitoring NSProcessInfo.thermalState
 * - Rolling FPS and resident memory metrics for PerfOverlay
 */
#import <Metal/Metal.h>
#import <QuartzCore/QuartzCore.h>
#import <UIKit/UIKit.h>
#import <mach/mach.h>
#import <objc/runtime.h>
#import <stdatomic.h>
#import <stdio.h>
#include <unistd.h>

#import "FactorioRuntime.h"

@interface FIOSDisplayRateHint : NSObject
- (void)tick:(CADisplayLink *)link;
@end

@implementation FIOSDisplayRateHint
- (void)tick:(CADisplayLink *)link {
    (void)link;
}
@end

static BOOL g_depth24_unsupported(id self, SEL _cmd) {
    (void)self; (void)_cmd;
    return NO;
}

static _Atomic(int) g_target_fps = 60;
static _Atomic(uint64_t) g_frame_count = 0;
static _Atomic(double) g_measured_fps = 0.0;
static CFTimeInterval g_fps_window_start = 0.0;
static uint64_t g_fps_window_frames = 0;

static float g_preferred_scale = 2.0f;
static float g_effective_scale = 2.0f;
static BOOL g_auto_thermal_guard = YES;
static BOOL g_corner_inset = YES;
static BOOL g_swizzled_present = NO;

static CADisplayLink *g_display_link = nil;
static FIOSDisplayRateHint *g_display_target = nil;

static IMP g_orig_present_drawable = NULL;
static IMP g_orig_commit = NULL;
static BOOL g_swizzled_commit = NO;
static _Atomic(BOOL) g_app_backgrounded = NO;
static _Atomic(int) g_inflight_cbs = 0;
static NSCondition *g_bg_cond = nil;

static void fios_record_present_timestamp(void) {
    atomic_fetch_add_explicit(&g_frame_count, 1, memory_order_relaxed);
    CFTimeInterval now = CACurrentMediaTime();
    if (g_fps_window_start <= 0.0) {
        g_fps_window_start = now;
        g_fps_window_frames = 0;
        return;
    }
    g_fps_window_frames++;
    CFTimeInterval dt = now - g_fps_window_start;
    if (dt >= 0.5) {
        double fps = (double)g_fps_window_frames / dt;
        atomic_store_explicit(&g_measured_fps, fps, memory_order_relaxed);
        g_fps_window_start = now;
        g_fps_window_frames = 0;
    }
}

static void fios_swizzled_presentDrawable(id self, SEL _cmd, id<MTLDrawable> drawable) {
    fios_record_present_timestamp();
    int cap = atomic_load_explicit(&g_target_fps, memory_order_relaxed);
    if (cap > 0 && drawable && [self respondsToSelector:@selector(presentDrawable:afterMinimumDuration:)]) {
        /* On 120 Hz ProMotion panels (8.33 ms vblank), a 16.16 ms minimum can miss
         * the 2nd vblank and snap down to 40 FPS (3 vblanks). Use a 4 ms lead so
         * 60 FPS hits the 2nd vblank cleanly (12.6 ms) and 30 FPS hits the 4th. */
        CFTimeInterval minDur = MAX(0.0, (1.0 / (double)cap) - 0.004);
        [(id<MTLCommandBuffer>)self presentDrawable:drawable afterMinimumDuration:minDur];
        return;
    }
    ((void (*)(id, SEL, id<MTLDrawable>))g_orig_present_drawable)(self, _cmd, drawable);
}

static void fios_swizzled_commit(id self, SEL _cmd) {
    if (atomic_load_explicit(&g_app_backgrounded, memory_order_acquire)) {
        if (!NSThread.isMainThread) {
            [g_bg_cond lock];
            while (atomic_load_explicit(&g_app_backgrounded, memory_order_acquire)) {
                [g_bg_cond wait];
            }
            [g_bg_cond unlock];
        } else {
            return;
        }
    }
    atomic_fetch_add_explicit(&g_inflight_cbs, 1, memory_order_release);
    [(id<MTLCommandBuffer>)self addCompletedHandler:^(id<MTLCommandBuffer> b) {
        (void)b;
        atomic_fetch_sub_explicit(&g_inflight_cbs, 1, memory_order_release);
    }];
    ((void (*)(id, SEL))g_orig_commit)(self, _cmd);
}

static void fios_signal_foreground(void) {
    if (!g_bg_cond) return;
    [g_bg_cond lock];
    atomic_store_explicit(&g_app_backgrounded, NO, memory_order_release);
    [g_bg_cond broadcast];
    [g_bg_cond unlock];
}

static void fios_apply_display_link_rate(void) {
    dispatch_block_t work = ^{
        if (!g_display_link) return;
        int cap = atomic_load_explicit(&g_target_fps, memory_order_relaxed);
        if (cap == 30) {
            g_display_link.preferredFrameRateRange = CAFrameRateRangeMake(30.0f, 30.0f, 30.0f);
        } else if (cap == 60) {
            g_display_link.preferredFrameRateRange = CAFrameRateRangeMake(30.0f, 60.0f, 60.0f);
        } else {
            g_display_link.preferredFrameRateRange = CAFrameRateRangeMake(60.0f, 120.0f, 120.0f);
        }
    };
    if (NSThread.isMainThread) work();
    else dispatch_async(dispatch_get_main_queue(), work);
}

static void fios_install_display_rate_hint(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (g_display_link) return;
        g_display_target = [FIOSDisplayRateHint new];
        g_display_link = [CADisplayLink displayLinkWithTarget:g_display_target selector:@selector(tick:)];
        [g_display_link addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
        fios_apply_display_link_rate();

        [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationDidEnterBackgroundNotification
                                                        object:nil
                                                         queue:NSOperationQueue.mainQueue
                                                    usingBlock:^(NSNotification *n) {
            (void)n;
            g_display_link.paused = YES;
            if (g_bg_cond) {
                [g_bg_cond lock];
                atomic_store_explicit(&g_app_backgrounded, YES, memory_order_release);
                [g_bg_cond unlock];
                for (int i = 0; i < 80; i++) {
                    if (atomic_load_explicit(&g_inflight_cbs, memory_order_acquire) <= 0) break;
                    usleep(5000);
                }
            }
        }];
        [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationWillEnterForegroundNotification
                                                        object:nil
                                                         queue:NSOperationQueue.mainQueue
                                                    usingBlock:^(NSNotification *n) {
            (void)n;
            fios_signal_foreground();
            g_display_link.paused = NO;
            fios_apply_display_link_rate();
        }];
        [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationDidBecomeActiveNotification
                                                        object:nil
                                                         queue:NSOperationQueue.mainQueue
                                                    usingBlock:^(NSNotification *n) {
            (void)n;
            fios_signal_foreground();
        }];
    });
}

static void fios_recompute_effective_scale(void) {
    float target = g_preferred_scale;
    if (g_auto_thermal_guard) {
        NSProcessInfoThermalState state = NSProcessInfo.processInfo.thermalState;
        float effBase = (target <= 0.01f) ? 3.0f : target;
        if (state == NSProcessInfoThermalStateCritical) {
            target = MIN(effBase, 1.25f);
        } else if (state == NSProcessInfoThermalStateSerious) {
            if (effBase > 2.0f) {
                target = 2.0f;
            } else if (effBase > 1.5f) {
                target = 1.5f;
            } else {
                target = 1.25f;
            }
        }
    }
    if (fabsf(target - g_effective_scale) > 0.01f) {
        g_effective_scale = target;
        FIOSSetRenderScale(g_effective_scale);
        fprintf(stderr, "FIOS: thermal=%s applied render scale=%.2fx (pref=%.2fx)\n",
                FIOSGetThermalStateLabel().UTF8String, g_effective_scale, g_preferred_scale);
    }
}

void FIOSPrepareMetalCompatibility(id<MTLDevice> device) {
    if (!device) return;

    // 1. Add macOS-only depth24 query so Factorio picks Depth32Float_Stencil8 on iOS.
    SEL depthSel = sel_registerName("isDepth24Stencil8PixelFormatSupported");
    if (![device respondsToSelector:depthSel]) {
        class_addMethod(object_getClass(device), depthSel, (IMP)g_depth24_unsupported, "B@:");
    }

    if (!g_bg_cond) {
        g_bg_cond = [NSCondition new];
    }

    // 2. Swizzle concrete MTLCommandBuffer presentDrawable: and commit once for pacing + background guard.
    if (!g_swizzled_present || !g_swizzled_commit) {
        id<MTLCommandQueue> q = [device newCommandQueue];
        id<MTLCommandBuffer> cb = [q commandBuffer];
        if (cb) {
            Class cbClass = object_getClass(cb);
            if (!g_swizzled_present) {
                SEL presentSel = @selector(presentDrawable:);
                Method m = class_getInstanceMethod(cbClass, presentSel);
                if (m) {
                    g_orig_present_drawable = method_getImplementation(m);
                    method_setImplementation(m, (IMP)fios_swizzled_presentDrawable);
                    g_swizzled_present = YES;
                    fprintf(stderr, "FIOS: installed 60 FPS presentation pacing on %s\n", class_getName(cbClass));
                }
            }
            if (!g_swizzled_commit) {
                SEL commitSel = @selector(commit);
                Method cm = class_getInstanceMethod(cbClass, commitSel);
                if (cm) {
                    g_orig_commit = method_getImplementation(cm);
                    method_setImplementation(cm, (IMP)fios_swizzled_commit);
                    g_swizzled_commit = YES;
                    fprintf(stderr, "FIOS: installed background Metal commit guard on %s\n", class_getName(cbClass));
                }
            }
        }
    }

    // 3. Load persisted thermal / FPS / margin preferences.
    NSUserDefaults *ud = NSUserDefaults.standardUserDefaults;
    if ([ud objectForKey:@"fios_target_fps"]) {
        atomic_store_explicit(&g_target_fps, (int)[ud integerForKey:@"fios_target_fps"], memory_order_relaxed);
    }
    if ([ud objectForKey:@"fios_auto_thermal"]) {
        g_auto_thermal_guard = [ud boolForKey:@"fios_auto_thermal"];
    }
    FIOSSetCornerMargin(g_corner_inset ? 10.0f : 0.0f);
    FIOSSetRenderScale(g_effective_scale);

    // 4. Observe thermal state changes (with slight delay on recovery for hysteresis).
    [NSNotificationCenter.defaultCenter addObserverForName:NSProcessInfoThermalStateDidChangeNotification
                                                    object:nil
                                                     queue:NSOperationQueue.mainQueue
                                                usingBlock:^(NSNotification *n) {
        (void)n;
        NSProcessInfoThermalState s = NSProcessInfo.processInfo.thermalState;
        if (s >= NSProcessInfoThermalStateSerious) {
            fios_recompute_effective_scale();
        } else {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(8.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                fios_recompute_effective_scale();
            });
        }
    }];

    fios_install_display_rate_hint();
}

void FIOSSetTargetFPS(FIOSFPSCap cap) {
    atomic_store_explicit(&g_target_fps, (int)cap, memory_order_relaxed);
    [NSUserDefaults.standardUserDefaults setInteger:(NSInteger)cap forKey:@"fios_target_fps"];
    fios_apply_display_link_rate();
}

FIOSFPSCap FIOSGetTargetFPS(void) {
    return (FIOSFPSCap)atomic_load_explicit(&g_target_fps, memory_order_relaxed);
}

void FIOSSetPreferredRenderScale(float scale) {
    g_preferred_scale = scale;
    g_effective_scale = scale;
    [NSUserDefaults.standardUserDefaults setFloat:scale forKey:@"fios_render_scale"];
    FIOSSetRenderScale(scale);
    fios_recompute_effective_scale();
}

float FIOSGetPreferredRenderScale(void) {
    return g_preferred_scale;
}

float FIOSGetEffectiveRenderScale(void) {
    return g_effective_scale;
}

void FIOSSetAutoThermalGuard(BOOL enabled) {
    g_auto_thermal_guard = enabled;
    [NSUserDefaults.standardUserDefaults setBool:enabled forKey:@"fios_auto_thermal"];
    fios_recompute_effective_scale();
}

BOOL FIOSGetAutoThermalGuard(void) {
    return g_auto_thermal_guard;
}

void FIOSSetCornerInsetEnabled(BOOL enabled) {
    g_corner_inset = enabled;
    [NSUserDefaults.standardUserDefaults setBool:enabled forKey:@"fios_corner_inset"];
    FIOSSetCornerMargin(enabled ? 10.0f : 0.0f);
    FIOSRequestLayoutUpdate();
}

BOOL FIOSGetCornerInsetEnabled(void) {
    return g_corner_inset;
}

double FIOSGetMeasuredFPS(void) {
    return atomic_load_explicit(&g_measured_fps, memory_order_relaxed);
}

double FIOSGetResidentMemoryMB(void) {
    task_vm_info_data_t info;
    mach_msg_type_number_t count = TASK_VM_INFO_COUNT;
    if (task_info(mach_task_self(), TASK_VM_INFO, (task_info_t)&info, &count) == KERN_SUCCESS) {
        return (double)info.phys_footprint / (1024.0 * 1024.0);
    }
    return 0.0;
}

NSProcessInfoThermalState FIOSGetThermalState(void) {
    return NSProcessInfo.processInfo.thermalState;
}

NSString *FIOSGetThermalStateLabel(void) {
    switch (NSProcessInfo.processInfo.thermalState) {
        case NSProcessInfoThermalStateNominal:  return @"Nominal";
        case NSProcessInfoThermalStateFair:     return @"Fair";
        case NSProcessInfoThermalStateSerious:  return @"Serious";
        case NSProcessInfoThermalStateCritical: return @"Critical";
    }
    return @"Unknown";
}
