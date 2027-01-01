/*
 * runtime/controls/TouchOverlay.m
 *
 * Root overlay coordinator for Factorio iOS / iPhone Duo:
 *  - Installs cleanly onto the active UIWindowScene window once SDL creates it
 *  - Supports 3 live-switchable control schemes (Direct Touch, Twin-Stick, Trackpad)
 *  - Landscape: full-screen game with translucent auto-fading floating controls
 *  - Portrait: unobstructed game ABOVE a solid GamepadDeck (aligns automatically
 *    below the iPhone Duo's physical hinge/crease via UIHingeInteraction when present!)
 *  - Auto-hides touch controls when a Bluetooth keyboard, mouse/trackpad, or controller connects
 *  - Guarantees zero stuck keys/buttons on hide, rotation, background, or resize
 */
#import <GameController/GameController.h>
#import <UIKit/UIKit.h>
#import "FIOSControls.h"

#if __has_include(<UIKit/UIHingeInteraction.h>)
#import <UIKit/UIHingeInteraction.h>
#define FIOS_HAS_HINGE_API 1
#else
#define FIOS_HAS_HINGE_API 0
#endif

@interface FIOSTouchOverlayView : UIView
@property(nonatomic, weak) UIWindow *hostWindow;
@property(nonatomic, strong) FIOSCanvasGestures *canvas;
@property(nonatomic, strong) FIOSVirtualStick *moveStick;
@property(nonatomic, strong) FIOSVirtualStick *aimStick;
@property(nonatomic, strong) FIOSGamepadDeck *deck;
@property(nonatomic, strong) FIOSNativeKeyboard *nativeKB;
@property(nonatomic, strong) FIOSPerfOverlay *perfOverlay;

@property(nonatomic, strong) NSMutableArray<FIOSActionButton *> *floatingButtons;
@property(nonatomic, strong) UIView *topPill;
@property(nonatomic, strong) UIButton *schemePillBtn;
@property(nonatomic, strong) UIButton *kbPillBtn;
@property(nonatomic, strong) UIButton *perfPillBtn;
@property(nonatomic, strong) UIButton *escPillBtn;
@property(nonatomic, strong) UIButton *eyePillBtn;
@property(nonatomic, strong) UILabel *toastLabel;

@property(nonatomic, strong) FIOSActionButton *btnUse;
@property(nonatomic, strong) FIOSActionButton *btnMine;
@property(nonatomic, strong) FIOSActionButton *btnRotate;
@property(nonatomic, strong) FIOSActionButton *btnPipette;
@property(nonatomic, strong) FIOSActionButton *btnPickup;
@property(nonatomic, strong) FIOSActionButton *btnShoot;
@property(nonatomic, strong) FIOSActionButton *btnWeapon;
@property(nonatomic, strong) FIOSActionButton *btnEsc;
@property(nonatomic, strong) FIOSActionButton *btnInv;
@property(nonatomic, strong) FIOSActionButton *btnMap;
@property(nonatomic, strong) FIOSActionButton *btnTech;
@property(nonatomic, strong) FIOSActionButton *btnAlt;
@property(nonatomic, strong) FIOSActionButton *btnShift;
@property(nonatomic, strong) FIOSActionButton *btnCtrl;
@property(nonatomic, strong) UIButton *btnPaint;

@property(nonatomic, assign) FIOSControlScheme scheme;
@property(nonatomic, assign) BOOL controlsHidden;
@property(nonatomic, assign) BOOL hardwareSuppressed;
@property(nonatomic, assign) BOOL userOverrodeHardware;
@property(nonatomic, assign) CGFloat lastReserve;
@property(nonatomic, assign) NSInteger hingeStatus;
@property(nonatomic, strong) NSTimer *fadeTimer;
@property(nonatomic, strong) NSTimer *telemetryTimer;
@property(nonatomic, assign) CGSize lastBoundsSize;
@end

static __weak FIOSTouchOverlayView *g_overlay = nil;

static BOOL FIOSHasConnectedHardware(void) {
    /* On iOS 27 / iPhone Duo, GCKeyboard.coalescedKeyboard can be non-nil even
     * without an external keyboard attached, so only treat real external mice
     * or extended gamepads (or explicit DidConnect notifications) as hardware. */
    if (GCMouse.mice.count > 0) {
        return YES;
    }
    for (GCController *c in GCController.controllers) {
        if (c.extendedGamepad != nil) {
            return YES;
        }
    }
    return NO;
}

static NSString *FIOSSchemeTitle(FIOSControlScheme s) {
    switch (s) {
        case FIOSControlSchemeDirectTouch: return @"Direct";
        case FIOSControlSchemeDirectAim:   return @"Precise";
        case FIOSControlSchemeTwinStick:   return @"Twin";
        case FIOSControlSchemeTrackpad:    return @"Pad";
    }
    return @"Direct";
}

@implementation FIOSTouchOverlayView

- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *hit = [super hitTest:point withEvent:event];
    if (hit == self) return nil;
    return hit;
}

- (UIButton *)pillButtonWithSymbol:(NSString *)sym title:(NSString *)title action:(SEL)sel {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
    if (sym.length > 0) {
        UIImageSymbolConfiguration *cfg = [UIImageSymbolConfiguration configurationWithPointSize:13.0 weight:UIImageSymbolWeightSemibold];
        [b setImage:[UIImage systemImageNamed:sym withConfiguration:cfg] forState:UIControlStateNormal];
    }
    if (title.length > 0) {
        [b setTitle:title forState:UIControlStateNormal];
        b.titleLabel.font = [UIFont systemFontOfSize:11.0 weight:UIFontWeightSemibold];
    }
    b.tintColor = [UIColor colorWithWhite:0.95 alpha:0.96];
    [b setTitleColor:[UIColor colorWithWhite:0.95 alpha:0.96] forState:UIControlStateNormal];
    b.layer.cornerRadius = 10.0;
    [b addTarget:self action:sel forControlEvents:UIControlEventTouchUpInside];
    return b;
}

- (FIOSActionButton *)addFloat:(FIOSActionButton *)b {
    __weak typeof(self) weakSelf = self;
    b.onWake = ^{ [weakSelf wakeControls]; };
    [self.floatingButtons addObject:b];
    [self addSubview:b];
    return b;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.backgroundColor = UIColor.clearColor;
        self.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        _floatingButtons = [NSMutableArray array];

        NSUserDefaults *ud = NSUserDefaults.standardUserDefaults;
        _scheme = [ud objectForKey:@"fios_control_scheme"]
            ? (FIOSControlScheme)[ud integerForKey:@"fios_control_scheme"]
            : FIOSControlSchemeDirectTouch;

        __weak typeof(self) weakSelf = self;

        // 1. Canvas gesture surface (behind controls, above Metal view)
        _canvas = [[FIOSCanvasGestures alloc] initWithFrame:frame];
        _canvas.scheme = _scheme;
        _canvas.onWake = ^{ [weakSelf wakeControls]; };
        _canvas.gameFrameProvider = ^CGRect{
            FIOSTouchOverlayView *s = weakSelf;
            if (!s) return CGRectZero;
            UIView *gameView = s.hostWindow.rootViewController.view;
            if (gameView && gameView != s) {
                return [gameView convertRect:gameView.bounds toView:s];
            }
            return s.bounds;
        };
        [self addSubview:_canvas];

        // 2. Native iOS keyboard bridge
        _nativeKB = [[FIOSNativeKeyboard alloc] initWithFrame:CGRectZero];
        [self addSubview:_nativeKB];

        // 3. Landscape floating controls
        _moveStick = [FIOSVirtualStick new];
        _moveStick.onWake = ^{ [weakSelf wakeControls]; };
        [self addSubview:_moveStick];

        _aimStick = [FIOSVirtualStick new];
        _aimStick.cursorAimMode = YES;
        _aimStick.onWake = ^{ [weakSelf wakeControls]; };
        _aimStick.onAimDelta = ^(CGFloat dx, CGFloat dy) {
            [weakSelf.canvas moveReticleByDeltaX:dx deltaY:dy];
        };
        [self addSubview:_aimStick];

        _btnUse     = [self addFloat:[FIOSActionButton mouseButton:@"Use" symbol:@"hand.tap.fill" button:FIOS_MOUSE_LEFT]];
        _btnMine    = [self addFloat:[FIOSActionButton mouseButton:@"Mine" symbol:@"hammer.fill" button:FIOS_MOUSE_RIGHT]];
        _btnRotate  = [self addFloat:[FIOSActionButton keyButton:@"Rot" symbol:@"rotate.right" scancode:FIOS_SC_R latching:NO]];
        _btnPipette = [self addFloat:[FIOSActionButton keyButton:@"Pick" symbol:@"eyedropper" scancode:FIOS_SC_Q latching:NO]];
        _btnPickup  = [self addFloat:[FIOSActionButton keyButton:@"F" symbol:nil scancode:FIOS_SC_F latching:NO]];
        _btnShoot   = [self addFloat:[FIOSActionButton keyButton:@"Fire" symbol:nil scancode:FIOS_SC_SPACE latching:NO]];
        _btnWeapon  = [self addFloat:[FIOSActionButton keyButton:@"Tab" symbol:nil scancode:FIOS_SC_TAB latching:NO]];
        _btnEsc     = [self addFloat:[FIOSActionButton keyButton:@"Esc" symbol:nil scancode:FIOS_SC_ESCAPE latching:NO]];
        _btnInv     = [self addFloat:[FIOSActionButton keyButton:@"E" symbol:nil scancode:FIOS_SC_E latching:NO]];
        _btnMap     = [self addFloat:[FIOSActionButton keyButton:@"M" symbol:nil scancode:FIOS_SC_M latching:NO]];
        _btnTech    = [self addFloat:[FIOSActionButton keyButton:@"T" symbol:nil scancode:FIOS_SC_T latching:NO]];
        _btnAlt     = [self addFloat:[FIOSActionButton keyButton:@"Alt" symbol:nil scancode:FIOS_SC_LALT latching:YES]];
        _btnShift   = [self addFloat:[FIOSActionButton keyButton:@"⇧" symbol:nil scancode:FIOS_SC_LSHIFT latching:YES]];
        _btnCtrl    = [self addFloat:[FIOSActionButton keyButton:@"^" symbol:nil scancode:FIOS_SC_LCTRL latching:YES]];

        // Floating Paint toggle for Precise scheme (drag = aim vs drag = build)
        _btnPaint = [UIButton buttonWithType:UIButtonTypeCustom];
        UIImageSymbolConfiguration *paintCfg = [UIImageSymbolConfiguration configurationWithPointSize:16.0 weight:UIImageSymbolWeightSemibold];
        [_btnPaint setImage:[UIImage systemImageNamed:@"paintbrush.pointed.fill" withConfiguration:paintCfg] forState:UIControlStateNormal];
        [_btnPaint setTitle:@"Paint" forState:UIControlStateNormal];
        _btnPaint.titleLabel.font = [UIFont systemFontOfSize:9.5 weight:UIFontWeightSemibold];
        _btnPaint.layer.cornerRadius = 23.0;
        _btnPaint.layer.borderWidth = 1.0;
        _btnPaint.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.22].CGColor;
        _btnPaint.contentEdgeInsets = UIEdgeInsetsMake(4, 2, 4, 2);
        [_btnPaint addTarget:self action:@selector(togglePaintDrag) forControlEvents:UIControlEventTouchUpInside];
        _btnPaint.hidden = (_scheme != FIOSControlSchemeDirectAim);
        [self addSubview:_btnPaint];
        [self refreshPaintButton];

        // 4. Portrait solid gamepad deck
        _deck = [[FIOSGamepadDeck alloc] initWithFrame:CGRectZero];
        _deck.scheme = _scheme;
        _deck.aimStick.onAimDelta = ^(CGFloat dx, CGFloat dy) {
            [weakSelf.canvas moveReticleByDeltaX:dx deltaY:dy];
        };
        _deck.onActionScheme      = ^{ [weakSelf cycleScheme]; };
        _deck.onActionKeyboard    = ^{ [weakSelf.nativeKB toggleKeyboard]; };
        _deck.onActionSettings    = ^{ [weakSelf toggleSettings]; };
        _deck.onActionHide        = ^{ [weakSelf toggleHidden]; };
        _deck.onActionPaintToggle = ^{ [weakSelf togglePaintDrag]; };
        [self addSubview:_deck];

        // 5. Compact top control pill (always accessible in landscape & when deck hidden)
        _topPill = [UIView new];
        _topPill.backgroundColor = FIOSPanelColor(0.76);
        _topPill.layer.cornerRadius = 17.0;
        _topPill.layer.borderWidth = 1.0;
        _topPill.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.18].CGColor;
        [self addSubview:_topPill];

        _schemePillBtn = [self pillButtonWithSymbol:nil title:FIOSSchemeTitle(_scheme) action:@selector(cycleScheme)];
        _kbPillBtn     = [self pillButtonWithSymbol:@"keyboard" title:nil action:@selector(toggleKB)];
        _perfPillBtn   = [self pillButtonWithSymbol:@"gauge.with.dots.needle.67percent" title:@"60" action:@selector(toggleSettings)];
        _escPillBtn    = [self pillButtonWithSymbol:nil title:@"Esc" action:@selector(tapPillEsc)];
        _eyePillBtn    = [self pillButtonWithSymbol:@"eye" title:nil action:@selector(toggleHidden)];
        for (UIView *v in @[_schemePillBtn, _kbPillBtn, _perfPillBtn, _escPillBtn, _eyePillBtn]) {
            [_topPill addSubview:v];
        }

        // 6. Toast banner
        _toastLabel = [UILabel new];
        _toastLabel.font = [UIFont systemFontOfSize:12.0 weight:UIFontWeightSemibold];
        _toastLabel.textColor = UIColor.whiteColor;
        _toastLabel.backgroundColor = FIOSPanelColor(0.86);
        _toastLabel.textAlignment = NSTextAlignmentCenter;
        _toastLabel.layer.cornerRadius = 12.0;
        _toastLabel.clipsToBounds = YES;
        _toastLabel.alpha = 0.0;
        [self addSubview:_toastLabel];

        // 7. Quick settings & perf drawer
        _perfOverlay = [[FIOSPerfOverlay alloc] initWithFrame:frame];
        _perfOverlay.activeScheme = _scheme;
        _perfOverlay.onSchemeChanged = ^(FIOSControlScheme s) { [weakSelf applyScheme:s showToast:YES]; };
        _perfOverlay.onMineLockChanged = ^(BOOL on) { weakSelf.canvas.mineLock = on; };
        _perfOverlay.onOpenKeyboard = ^{ [weakSelf.nativeKB openKeyboard]; };
        _perfOverlay.onHideControls = ^{ [weakSelf toggleHidden]; };
        [self addSubview:_perfOverlay];

        // 8. Hardware input observers
        NSNotificationCenter *nc = NSNotificationCenter.defaultCenter;
        for (NSString *name in @[GCKeyboardDidConnectNotification, GCKeyboardDidDisconnectNotification,
                                 GCMouseDidConnectNotification, GCMouseDidDisconnectNotification,
                                 GCControllerDidConnectNotification, GCControllerDidDisconnectNotification]) {
            [nc addObserver:self selector:@selector(hardwareChanged:) name:name object:nil];
        }
        [nc addObserver:self selector:@selector(hardwareInputActivity:) name:@"FIOSHardwareInputDetected" object:nil];
        [nc addObserver:self selector:@selector(appBackgrounded) name:UIApplicationWillResignActiveNotification object:nil];

        if (@available(iOS 13.4, *)) {
            UIHoverGestureRecognizer *hover = [[UIHoverGestureRecognizer alloc] initWithTarget:self action:@selector(indirectPointerHoverDetected:)];
            hover.allowedTouchTypes = @[@(UITouchTypeIndirectPointer)];
            [_canvas addGestureRecognizer:hover];
        }

#if FIOS_HAS_HINGE_API
        if (@available(iOS 27.1, *)) {
            [self addInteraction:[[UIHingeInteraction alloc] initWithUpdateHandler:^(UIHingeInteraction *interaction, UIHingeInteractionUpdate *update) {
                (void)interaction;
                NSInteger status = update.hinge ? update.hinge.status : 0;
                if (weakSelf.hingeStatus != status) {
                    weakSelf.hingeStatus = status;
                    [weakSelf setNeedsLayout];
                }
            }]];
        }
#endif

        // Telemetry refresh timer (updates FPS pill & drawer once/sec)
        _telemetryTimer = [NSTimer scheduledTimerWithTimeInterval:1.0 repeats:YES block:^(NSTimer *t) {
            (void)t;
            FIOSTouchOverlayView *s = weakSelf;
            if (!s) return;
            double fps = FIOSGetMeasuredFPS();
            NSString *fpsText = fps > 1.0 ? [NSString stringWithFormat:@"%.0f", fps] : @"--";
            [s.perfPillBtn setTitle:fpsText forState:UIControlStateNormal];
            if (s.perfOverlay.isDrawerOpen) {
                [s.perfOverlay refreshTelemetry];
            }
        }];

        /* Auto-hide touch controls at launch if a real external mouse/trackpad
         * or extended controller is already attached (e.g. iPad Magic Keyboard).
         * Otherwise show touch controls and auto-hide on first hardware event. */
        if (FIOSHasConnectedHardware()) {
            self.hardwareSuppressed = YES;
            fprintf(stderr, "FIOS: external hardware already connected at launch — hiding touch overlay\n");
        }
        [self wakeControls];
    }
    return self;
}

- (void)dealloc {
    [_fadeTimer invalidate];
    [_telemetryTimer invalidate];
    [NSNotificationCenter.defaultCenter removeObserver:self];
}

- (void)hardwareChanged:(NSNotification *)note {
    BOOL connected = FIOSHasConnectedHardware();
    if (note && [note.name isEqualToString:GCKeyboardDidConnectNotification]) {
        connected = YES;
    }
    if (note && [note.name isEqualToString:GCKeyboardDidDisconnectNotification]) {
        connected = FIOSHasConnectedHardware();
    }
    if (connected && !self.hardwareSuppressed) {
        self.hardwareSuppressed = YES;
        fprintf(stderr, "FIOS: hardware input detected (%s) — hiding touch overlay\n",
                note ? note.name.UTF8String : "initial");
        if (!self.userOverrodeHardware) {
            [self releaseAllInputs];
            [self showToast:@"Hardware input connected — touch hidden"];
        }
    } else if (!connected && self.hardwareSuppressed) {
        self.hardwareSuppressed = NO;
        self.userOverrodeHardware = NO;
        [self showToast:@"Touch controls restored"];
    }
    [self setNeedsLayout];
}

- (void)hardwareInputActivity:(NSNotification *)note {
    (void)note;
    if (!self.hardwareSuppressed) {
        self.hardwareSuppressed = YES;
        fprintf(stderr, "FIOS: hardware input activity detected — hiding touch overlay\n");
        if (!self.userOverrodeHardware) {
            [self releaseAllInputs];
            [self showToast:@"Hardware input connected — touch hidden"];
        }
        [self setNeedsLayout];
    }
}

- (void)indirectPointerHoverDetected:(UIHoverGestureRecognizer *)recognizer API_AVAILABLE(ios(13.4)) {
    if (recognizer.state == UIGestureRecognizerStateBegan || recognizer.state == UIGestureRecognizerStateChanged) {
        [self hardwareInputActivity:nil];
    }
}

- (void)tapPillEsc {
    FIOSHapticLight();
    FIOSKeyboard(FIOS_SC_ESCAPE, 1);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.035 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        FIOSKeyboard(FIOS_SC_ESCAPE, 0);
    });
}

- (void)appBackgrounded {
    [self releaseAllInputs];
}

- (void)releaseAllInputs {
    [self.moveStick resetInput];
    [self.aimStick resetInput];
    [self.canvas resetInput];
    [self.deck releaseAllInputs];
    for (FIOSActionButton *b in self.floatingButtons) {
        [b releaseInput];
    }
}

- (void)showToast:(NSString *)text {
    self.toastLabel.text = text;
    self.toastLabel.alpha = 1.0;
    [self setNeedsLayout];
    [UIView animateWithDuration:0.35 delay:1.8 options:UIViewAnimationOptionBeginFromCurrentState animations:^{
        self.toastLabel.alpha = 0.0;
    } completion:nil];
}

- (void)applyScheme:(FIOSControlScheme)scheme showToast:(BOOL)toast {
    _scheme = scheme;
    [NSUserDefaults.standardUserDefaults setInteger:(NSInteger)scheme forKey:@"fios_control_scheme"];
    self.canvas.scheme = scheme;
    self.deck.scheme = scheme;
    self.perfOverlay.activeScheme = scheme;
    [self.schemePillBtn setTitle:FIOSSchemeTitle(scheme) forState:UIControlStateNormal];
    if (toast) {
        NSString *desc = (scheme == FIOSControlSchemeDirectTouch) ? @"Direct Touch (tap, hold=mine, pinch=zoom)"
                       : (scheme == FIOSControlSchemeDirectAim)   ? @"Precise (drag=aim, tap/Use=place, Paint=drag build)"
                       : (scheme == FIOSControlSchemeTwinStick)   ? @"Twin-Stick (walk + cursor aim stick)"
                                                                  : @"Trackpad (glide cursor + Use/Mine)";
        [self showToast:desc];
    }
    [self wakeControls];
    [self setNeedsLayout];
}

- (void)refreshPaintButton {
    BOOL on = self.canvas.paintDrag;
    self.btnPaint.backgroundColor = FIOSButtonFill(on);
    UIColor *fg = on ? UIColor.blackColor : [UIColor colorWithWhite:0.95 alpha:0.96];
    self.btnPaint.tintColor = fg;
    [self.btnPaint setTitleColor:fg forState:UIControlStateNormal];
    self.deck.paintDrag = on;
}

- (void)togglePaintDrag {
    FIOSHapticLight();
    self.canvas.paintDrag = !self.canvas.paintDrag;
    [self refreshPaintButton];
    [self showToast:self.canvas.paintDrag ? @"Paint drag ON (slide to build)" : @"Aim drag ON (slide to hover)"];
    [self wakeControls];
}

- (void)cycleScheme {
    FIOSHapticLight();
    FIOSControlScheme next;
    switch (self.scheme) {
        case FIOSControlSchemeDirectTouch: next = FIOSControlSchemeDirectAim; break;
        case FIOSControlSchemeDirectAim:   next = FIOSControlSchemeTwinStick; break;
        case FIOSControlSchemeTwinStick:   next = FIOSControlSchemeTrackpad;  break;
        case FIOSControlSchemeTrackpad:    next = FIOSControlSchemeDirectTouch; break;
    }
    [self applyScheme:next showToast:YES];
}

- (void)toggleKB       { FIOSHapticLight(); [self.nativeKB toggleKeyboard]; }
- (void)toggleSettings { FIOSHapticLight(); [self.perfOverlay setDrawerOpen:!self.perfOverlay.isDrawerOpen]; }

- (void)toggleHidden {
    FIOSHapticLight();
    if (self.hardwareSuppressed && !self.userOverrodeHardware) {
        self.userOverrodeHardware = YES;
        self.controlsHidden = NO;
    } else {
        self.controlsHidden = !self.controlsHidden;
    }
    if (self.controlsHidden) {
        [self releaseAllInputs];
        [self.perfOverlay setDrawerOpen:NO];
    }
    UIImageSymbolConfiguration *cfg = [UIImageSymbolConfiguration configurationWithPointSize:13.0 weight:UIImageSymbolWeightSemibold];
    [self.eyePillBtn setImage:[UIImage systemImageNamed:(self.controlsHidden ? @"eye.slash" : @"eye") withConfiguration:cfg]
                     forState:UIControlStateNormal];
    [self wakeControls];
    [self setNeedsLayout];
}

- (BOOL)effectivelyHidden {
    return self.controlsHidden || (self.hardwareSuppressed && !self.userOverrodeHardware);
}

- (void)wakeControls {
    [self.fadeTimer invalidate];
    for (UIView *v in [self fadingLandscapeViews]) {
        v.alpha = 1.0;
    }
    __weak typeof(self) weakSelf = self;
    self.fadeTimer = [NSTimer scheduledTimerWithTimeInterval:5.0 repeats:NO block:^(NSTimer *t) {
        (void)t;
        FIOSTouchOverlayView *s = weakSelf;
        if (!s || s.bounds.size.height > s.bounds.size.width || s.perfOverlay.isDrawerOpen) return;
        [UIView animateWithDuration:0.5 animations:^{
            for (UIView *v in [s fadingLandscapeViews]) {
                v.alpha = 0.34;
            }
        }];
    }];
}

- (NSArray<UIView *> *)fadingLandscapeViews {
    NSMutableArray *arr = [NSMutableArray arrayWithObject:self.moveStick];
    [arr addObject:self.aimStick];
    [arr addObject:self.btnPaint];
    [arr addObjectsFromArray:self.floatingButtons];
    return arr;
}

- (CGFloat)detectPortraitReserveForBounds:(CGRect)b {
    if (b.size.height <= b.size.width || self.effectivelyHidden) {
        return 0.0;
    }
#if FIOS_HAS_HINGE_API
    if (@available(iOS 27.1, *)) {
        /* Only snap to the Duo's physical hinge crease when actually bent (partially open)
         * and the division region is active — otherwise stay compact so the game gets ~71%. */
        if (self.hingeStatus == UIHingeStatusPartiallyOpen) {
            for (UIViewReservedRegion *region in [self reservedRegionsOfKind:UIViewReservedRegionKind.divisionRegionKind
                                                                     options:UIViewReservedRegionQueryOptionsIncludeInactive]) {
                if (!region.isActive) continue;
                CGRect r = region.frame;
                if (r.size.width >= b.size.width * 0.7 && r.origin.y > b.size.height * 0.3 && r.origin.y < b.size.height * 0.7) {
                    return MAX(220.0, b.size.height - r.origin.y);
                }
            }
        }
    }
#endif
    // Compact portrait deck (~285pt on Duo 951pt portrait -> ~666pt / 70% for Factorio!)
    return MIN(286.0, MAX(235.0, round(b.size.height * 0.30)));
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGRect b = self.bounds;
    if (b.size.width < 10 || b.size.height < 10) return;

    if (!CGSizeEqualToSize(self.lastBoundsSize, b.size)) {
        self.lastBoundsSize = b.size;
        [self releaseAllInputs];
    }

    self.canvas.frame = b;
    self.perfOverlay.frame = b;

    BOOL hidden = self.effectivelyHidden;
    BOOL isPortrait = b.size.height > b.size.width;
    UIEdgeInsets safe = self.safeAreaInsets;

    // Pass 100% of trackpad/mouse/pencil/direct touches straight to SDL3 when overlay is hidden.
    self.canvas.hidden = hidden;
    self.canvas.userInteractionEnabled = !hidden;

    // Reserve lower portion for GamepadDeck in portrait mode (0 in landscape or hidden).
    CGFloat reserve = [self detectPortraitReserveForBounds:b];
    if (fabs(reserve - self.lastReserve) > 0.5) {
        self.lastReserve = reserve;
        FIOSSetReservedBottom((float)reserve);
        FIOSRequestLayoutUpdate();
    }

    // Show/hide portrait deck vs floating landscape controls
    self.deck.hidden = hidden || !isPortrait;
    if (!self.deck.hidden) {
        self.deck.frame = CGRectMake(0, b.size.height - reserve, b.size.width, reserve);
    }

    BOOL showFloating = !hidden && !isPortrait;
    self.moveStick.hidden = !showFloating;
    self.aimStick.hidden = !(showFloating && self.scheme == FIOSControlSchemeTwinStick);
    self.btnPaint.hidden = !(showFloating && self.scheme == FIOSControlSchemeDirectAim);
    for (FIOSActionButton *btn in self.floatingButtons) {
        btn.hidden = !showFloating;
    }

    // Top pill: always visible in landscape (or when controls are hidden in portrait so user can restore)
    self.topPill.hidden = (!hidden && isPortrait);
    if (!self.topPill.hidden) {
        CGFloat pillH = 34.0;
        if (hidden) {
            CGFloat pillW = 86.0;
            self.topPill.alpha = 0.58;
            self.topPill.frame = CGRectMake((b.size.width - pillW) * 0.5, MAX(safe.top, 8.0), pillW, pillH);
            self.schemePillBtn.hidden = YES;
            self.kbPillBtn.hidden = YES;
            self.perfPillBtn.hidden = YES;
            self.escPillBtn.hidden = NO;
            self.escPillBtn.frame = CGRectMake(6, 2, 38, 30);
            self.eyePillBtn.frame = CGRectMake(46, 2, 36, 30);
        } else {
            self.topPill.alpha = 1.0;
            self.schemePillBtn.hidden = NO;
            self.kbPillBtn.hidden = NO;
            self.perfPillBtn.hidden = NO;
            self.escPillBtn.hidden = YES;
            CGFloat pillW = 204.0;
            self.topPill.frame = CGRectMake((b.size.width - pillW) * 0.5, MAX(safe.top, 8.0), pillW, pillH);
            self.schemePillBtn.frame = CGRectMake(6, 2, 64, 30);
            self.kbPillBtn.frame     = CGRectMake(72, 2, 38, 30);
            self.perfPillBtn.frame   = CGRectMake(112, 2, 48, 30);
            self.eyePillBtn.frame    = CGRectMake(162, 2, 36, 30);
        }
    }

    // Toast right below top pill
    CGFloat toastW = MIN(320.0, b.size.width - 40.0);
    CGFloat toastY = CGRectGetMaxY(self.topPill.hidden ? CGRectMake(0, safe.top, 0, 8) : self.topPill.frame) + 8.0;
    self.toastLabel.frame = CGRectMake((b.size.width - toastW) * 0.5, toastY, toastW, 26.0);

    if (!showFloating) return;

    // Landscape floating layout (pulled comfortably inward from Duo rounded bezels)
    CGFloat left = MAX(safe.left + 20.0, 36.0);
    CGFloat right = b.size.width - MAX(safe.right + 20.0, 36.0);
    CGFloat bottom = b.size.height - MAX(safe.bottom + 12.0, 30.0);

    // Left stick (generous size for fast, accurate direction changes)
    CGFloat stickSz = MIN(168.0, MAX(144.0, b.size.height * 0.25));
    self.moveStick.frame = CGRectMake(left, bottom - stickSz, stickSz, stickSz);

    // Quick rail above left stick (Esc, E, M, T, Alt)
    NSArray<UIView *> *rail = @[_btnEsc, _btnInv, _btnMap, _btnTech, _btnAlt];
    CGFloat rBtn = 38.0;
    CGFloat rGap = 6.0;
    CGFloat railY = CGRectGetMinY(self.moveStick.frame) - rBtn - 12.0;
    for (NSUInteger i = 0; i < rail.count; i++) {
        rail[i].frame = CGRectMake(left + i * (rBtn + rGap), railY, rBtn, rBtn);
    }

    // Shift / Ctrl latches directly above rail
    CGFloat modY = railY - rBtn - 8.0;
    self.btnShift.frame = CGRectMake(left, modY, 44.0, 34.0);
    self.btnCtrl.frame  = CGRectMake(left + 50.0, modY, 44.0, 34.0);

    // Right-hand thumb cluster (Use big circle + Mine/Rot/Pick arc + outer F/Fire/Tab)
    CGFloat useSz = 64.0;
    self.btnUse.frame = CGRectMake(right - useSz, bottom - useSz, useSz, useSz);
    CGPoint uC = CGPointMake(CGRectGetMidX(self.btnUse.frame), CGRectGetMidY(self.btnUse.frame));
    CGFloat sBtn = 46.0;
    CGFloat innerR = 74.0;
    self.btnMine.frame    = CGRectMake(uC.x - innerR - sBtn * 0.5, uC.y - sBtn * 0.5, sBtn, sBtn);
    self.btnRotate.frame  = CGRectMake(uC.x - innerR * 0.72 - sBtn * 0.5, uC.y - innerR * 0.72 - sBtn * 0.5, sBtn, sBtn);
    self.btnPipette.frame = CGRectMake(uC.x - sBtn * 0.5, uC.y - innerR - sBtn * 0.5, sBtn, sBtn);

    CGFloat oBtn = 40.0;
    CGFloat outerY = CGRectGetMinY(self.btnPipette.frame) - oBtn - 10.0;
    self.btnPickup.frame = CGRectMake(right - (oBtn * 3 + 12), outerY, oBtn, oBtn);
    self.btnShoot.frame  = CGRectMake(right - (oBtn * 2 + 6),  outerY, oBtn, oBtn);
    self.btnWeapon.frame = CGRectMake(right - oBtn,            outerY, oBtn, oBtn);

    // Twin-Stick right aim pad beside the action cluster
    if (!self.aimStick.hidden) {
        CGFloat aimSz = 108.0;
        self.aimStick.frame = CGRectMake(CGRectGetMinX(self.btnMine.frame) - aimSz - 16.0, bottom - aimSz, aimSz, aimSz);
    }
    // Precise scheme Paint toggle beside Mine button
    if (!self.btnPaint.hidden) {
        self.btnPaint.frame = CGRectMake(CGRectGetMinX(self.btnMine.frame) - sBtn - 12.0, uC.y - sBtn * 0.5, sBtn, sBtn);
    }
}

@end

static void FIOSAttachOverlayIfReady(void) {
    if (g_overlay) return;
    UIWindow *target = nil;
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class]) continue;
        UIWindowScene *ws = (UIWindowScene *)scene;
        if (ws.activationState == UISceneActivationStateForegroundActive || !target) {
            for (UIWindow *w in ws.windows) {
                if (w.rootViewController && !w.hidden) {
                    target = w;
                    break;
                }
            }
        }
    }
    if (!target) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            FIOSAttachOverlayIfReady();
        });
        return;
    }
    FIOSTouchOverlayView *overlay = [[FIOSTouchOverlayView alloc] initWithFrame:target.bounds];
    overlay.hostWindow = target;
    [target addSubview:overlay];
    g_overlay = overlay;
    fprintf(stderr, "FIOS: touch overlay attached to window %.0fx%.0f\n", target.bounds.size.width, target.bounds.size.height);
}

void FIOSInstallTouchControls(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        FIOSAttachOverlayIfReady();
    });
    [NSNotificationCenter.defaultCenter addObserverForName:UISceneDidActivateNotification
                                                    object:nil
                                                     queue:NSOperationQueue.mainQueue
                                                usingBlock:^(NSNotification *n) {
        (void)n;
        FIOSAttachOverlayIfReady();
    }];
}

UIViewController *FIOSActiveViewController(void) {
    return g_overlay.hostWindow.rootViewController;
}

void FIOSSetOverlayHiddenForModal(BOOL hidden) {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!g_overlay) return;
        if (hidden) {
            [g_overlay releaseAllInputs];
        }
        g_overlay.hidden = hidden;
    });
}
