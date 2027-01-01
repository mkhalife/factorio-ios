#ifndef FIOS_CONTROLS_H
#define FIOS_CONTROLS_H

#import <UIKit/UIKit.h>
#import "../FactorioRuntime.h"

/* SDL3 USB HID Scancodes used by Factorio. */
enum {
    FIOS_SC_A = 4,
    FIOS_SC_B = 5,
    FIOS_SC_C = 6,
    FIOS_SC_D = 7,
    FIOS_SC_E = 8,
    FIOS_SC_F = 9,
    FIOS_SC_M = 16,
    FIOS_SC_Q = 20,
    FIOS_SC_R = 21,
    FIOS_SC_S = 22,
    FIOS_SC_T = 23,
    FIOS_SC_V = 25,
    FIOS_SC_W = 26,
    FIOS_SC_Z = 29,
    FIOS_SC_RETURN    = 40,
    FIOS_SC_ESCAPE    = 41,
    FIOS_SC_BACKSPACE = 42,
    FIOS_SC_TAB       = 43,
    FIOS_SC_SPACE     = 44,
    FIOS_SC_F5        = 62,
    FIOS_SC_RIGHT     = 79,
    FIOS_SC_LEFT      = 80,
    FIOS_SC_DOWN      = 81,
    FIOS_SC_UP        = 82,
    FIOS_SC_LCTRL     = 224,
    FIOS_SC_LSHIFT    = 225,
    FIOS_SC_LALT      = 226,
};

static inline UIColor *FIOSAccentColor(void) {
    return [UIColor colorWithRed:1.0 green:0.64 blue:0.16 alpha:0.96];
}
static inline UIColor *FIOSPanelColor(CGFloat alpha) {
    return [UIColor colorWithRed:0.10 green:0.105 blue:0.115 alpha:alpha];
}
static inline UIColor *FIOSButtonFill(BOOL held) {
    return held ? FIOSAccentColor() : [UIColor colorWithRed:0.15 green:0.16 blue:0.18 alpha:0.84];
}
static inline void FIOSHapticLight(void) {
    static UIImpactFeedbackGenerator *gen;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        gen = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight];
    });
    [gen impactOccurred];
}
static inline void FIOSHapticMedium(void) {
    static UIImpactFeedbackGenerator *gen;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        gen = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleMedium];
    });
    [gen impactOccurred];
}

/* Shared stylized tactile button used across floating overlay & portrait deck. */
@interface FIOSActionButton : UIButton
@property(nonatomic, assign) int scancode;        /* 0 if mouse button */
@property(nonatomic, assign) int mouseButton;     /* 0 if keyboard key */
@property(nonatomic, assign) BOOL latching;
@property(nonatomic, assign) BOOL inputHeld;
@property(nonatomic, copy) NSString *caption;
@property(nonatomic, copy) void (^onWake)(void);
+ (instancetype)keyButton:(NSString *)title symbol:(NSString *)symbol scancode:(int)scancode latching:(BOOL)latching;
+ (instancetype)mouseButton:(NSString *)title symbol:(NSString *)symbol button:(int)mouseBtn;
- (void)releaseInput;
- (void)refreshStyle;
@end

/* 8-way WASD or continuous analog cursor-aim stick. */
@interface FIOSVirtualStick : UIView
@property(nonatomic, assign) BOOL cursorAimMode; /* NO = WASD, YES = relative pointer glide */
@property(nonatomic, copy) void (^onWake)(void);
@property(nonatomic, copy) void (^onAimDelta)(CGFloat dx, CGFloat dy);
- (void)resetInput;
@end

/* Full-canvas multi-scheme gesture layer (Direct Touch / Twin-Stick / Trackpad). */
@interface FIOSCanvasGestures : UIView
@property(nonatomic, assign) FIOSControlScheme scheme;
@property(nonatomic, assign) BOOL mineLock; /* Direct Touch sub-toggle for rapid forest/ore clearing */
@property(nonatomic, assign) BOOL paintDrag; /* Precise scheme: drag holds LMB to paint belts/boxes */
@property(nonatomic, assign) BOOL hardwareCursorVisible;
@property(nonatomic, copy) void (^onWake)(void);
@property(nonatomic, copy) CGRect (^gameFrameProvider)(void);
- (void)moveReticleByDeltaX:(CGFloat)dx deltaY:(CGFloat)dy;
- (void)setHardwareCursorNormalized:(CGPoint)norm visible:(BOOL)visible;
- (void)resetInput;
@end

/* Native iOS keyboard bridge + Factorio shortcut accessory bar. */
@interface FIOSNativeKeyboard : UIView
@property(nonatomic, readonly, getter=isKeyboardOpen) BOOL keyboardOpen;
- (void)openKeyboard;
- (void)closeKeyboard;
- (void)toggleKeyboard;
@end

/* Solid portrait handheld gamepad deck below the game canvas. */
@interface FIOSGamepadDeck : UIView
@property(nonatomic, strong, readonly) FIOSVirtualStick *moveStick;
@property(nonatomic, strong, readonly) FIOSVirtualStick *aimStick;
@property(nonatomic, assign) FIOSControlScheme scheme;
@property(nonatomic, assign) BOOL paintDrag;
@property(nonatomic, copy) void (^onActionScheme)(void);
@property(nonatomic, copy) void (^onActionKeyboard)(void);
@property(nonatomic, copy) void (^onActionSettings)(void);
@property(nonatomic, copy) void (^onActionHide)(void);
@property(nonatomic, copy) void (^onActionPaintToggle)(void);
- (void)releaseAllInputs;
@end

/* Toggleable FPS / resolution / RAM / thermal / sync pill + Quick Settings Drawer. */
@interface FIOSPerfOverlay : UIView
@property(nonatomic, assign, readonly, getter=isDrawerOpen) BOOL drawerOpen;
@property(nonatomic, assign) FIOSControlScheme activeScheme;
@property(nonatomic, assign) BOOL mineLock;
@property(nonatomic, copy) void (^onSchemeChanged)(FIOSControlScheme scheme);
@property(nonatomic, copy) void (^onMineLockChanged)(BOOL enabled);
@property(nonatomic, copy) void (^onOpenKeyboard)(void);
@property(nonatomic, copy) void (^onHideControls)(void);
- (void)setDrawerOpen:(BOOL)open;
- (void)refreshTelemetry;
@end

/* Shared Twin-Stick aim sensitivity (persisted in NSUserDefaults, default 0.75). */
float FIOSGetAimSensitivity(void);
void  FIOSSetAimSensitivity(float value);

/* Temporarily hide/restore overlay while presenting system modals (e.g. UIDocumentPicker). */
void FIOSSetOverlayHiddenForModal(BOOL hidden);

#endif /* FIOS_CONTROLS_H */
