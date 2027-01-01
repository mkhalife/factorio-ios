#import "FIOSControls.h"

@interface FIOSGamepadDeck ()
@property(nonatomic, strong, readwrite) FIOSVirtualStick *moveStick;
@property(nonatomic, strong, readwrite) FIOSVirtualStick *aimStick;
@property(nonatomic, strong) NSMutableArray<FIOSActionButton *> *allButtons;
@property(nonatomic, strong) NSArray<UIView *> *topBarItems;
@property(nonatomic, strong) UIButton *schemeBtn;
@property(nonatomic, strong) UIButton *kbBtn;
@property(nonatomic, strong) UIButton *settingsBtn;
@property(nonatomic, strong) UIButton *hideBtn;
@property(nonatomic, strong) UIButton *paintBtn;
@property(nonatomic, strong) FIOSActionButton *btnUse;
@property(nonatomic, strong) FIOSActionButton *btnMine;
@property(nonatomic, strong) FIOSActionButton *btnRotate;
@property(nonatomic, strong) FIOSActionButton *btnPipette;
@property(nonatomic, strong) FIOSActionButton *btnPickup;
@property(nonatomic, strong) FIOSActionButton *btnShoot;
@property(nonatomic, strong) FIOSActionButton *btnWeapon;
@property(nonatomic, strong) FIOSActionButton *btnShift;
@property(nonatomic, strong) FIOSActionButton *btnCtrl;
@property(nonatomic, strong) FIOSActionButton *btnEsc;
@property(nonatomic, strong) FIOSActionButton *btnInv;
@property(nonatomic, strong) FIOSActionButton *btnMap;
@property(nonatomic, strong) FIOSActionButton *btnTech;
@property(nonatomic, strong) FIOSActionButton *btnAlt;
@property(nonatomic, strong) UIView *dividerLine;
@end

@implementation FIOSGamepadDeck

- (UIButton *)utilButton:(NSString *)symbol action:(SEL)sel {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
    UIImageSymbolConfiguration *cfg = [UIImageSymbolConfiguration configurationWithPointSize:15.0 weight:UIImageSymbolWeightSemibold];
    [b setImage:[UIImage systemImageNamed:symbol withConfiguration:cfg] forState:UIControlStateNormal];
    b.tintColor = [UIColor colorWithWhite:0.92 alpha:0.95];
    b.backgroundColor = [UIColor colorWithRed:0.17 green:0.18 blue:0.20 alpha:0.92];
    b.layer.cornerRadius = 10.0;
    b.layer.borderWidth = 1.0;
    b.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.14].CGColor;
    [b addTarget:self action:sel forControlEvents:UIControlEventTouchUpInside];
    return b;
}

- (FIOSActionButton *)track:(FIOSActionButton *)b {
    [self.allButtons addObject:b];
    [self addSubview:b];
    return b;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.backgroundColor = [UIColor colorWithRed:0.075 green:0.08 blue:0.09 alpha:1.0];
        _allButtons = [NSMutableArray array];

        _dividerLine = [UIView new];
        _dividerLine.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.12];
        [self addSubview:_dividerLine];

        // Top utility bar
        _btnEsc  = [self track:[FIOSActionButton keyButton:@"Esc" symbol:nil scancode:FIOS_SC_ESCAPE latching:NO]];
        _btnInv  = [self track:[FIOSActionButton keyButton:@"Inv" symbol:nil scancode:FIOS_SC_E latching:NO]];
        _btnMap  = [self track:[FIOSActionButton keyButton:@"Map" symbol:nil scancode:FIOS_SC_M latching:NO]];
        _btnTech = [self track:[FIOSActionButton keyButton:@"Tech" symbol:nil scancode:FIOS_SC_T latching:NO]];
        _btnAlt  = [self track:[FIOSActionButton keyButton:@"Alt" symbol:nil scancode:FIOS_SC_LALT latching:YES]];

        _schemeBtn   = [self utilButton:@"hand.tap" action:@selector(tapScheme)];
        _kbBtn       = [self utilButton:@"keyboard" action:@selector(tapKeyboard)];
        _settingsBtn = [self utilButton:@"slider.horizontal.3" action:@selector(tapSettings)];
        _hideBtn     = [self utilButton:@"chevron.down.circle" action:@selector(tapHide)];
        for (UIView *v in @[_schemeBtn, _kbBtn, _settingsBtn, _hideBtn]) [self addSubview:v];

        // Left zone: WASD stick + Shift/Ctrl latches
        _moveStick = [FIOSVirtualStick new];
        [self addSubview:_moveStick];
        _btnShift = [self track:[FIOSActionButton keyButton:@"Shift" symbol:nil scancode:FIOS_SC_LSHIFT latching:YES]];
        _btnCtrl  = [self track:[FIOSActionButton keyButton:@"Ctrl"  symbol:nil scancode:FIOS_SC_LCTRL  latching:YES]];

        // Optional aim stick (shown in Twin-Stick scheme)
        _aimStick = [FIOSVirtualStick new];
        _aimStick.cursorAimMode = YES;
        [self addSubview:_aimStick];

        // Optional Paint drag toggle (shown in Precise scheme)
        _paintBtn = [UIButton buttonWithType:UIButtonTypeCustom];
        UIImageSymbolConfiguration *pCfg = [UIImageSymbolConfiguration configurationWithPointSize:15.0 weight:UIImageSymbolWeightSemibold];
        [_paintBtn setImage:[UIImage systemImageNamed:@"paintbrush.pointed.fill" withConfiguration:pCfg] forState:UIControlStateNormal];
        [_paintBtn setTitle:@"Paint" forState:UIControlStateNormal];
        _paintBtn.titleLabel.font = [UIFont systemFontOfSize:10.0 weight:UIFontWeightSemibold];
        _paintBtn.layer.cornerRadius = 12.0;
        _paintBtn.layer.borderWidth = 1.0;
        _paintBtn.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.18].CGColor;
        _paintBtn.hidden = YES;
        [_paintBtn addTarget:self action:@selector(tapPaint) forControlEvents:UIControlEventTouchUpInside];
        [self addSubview:_paintBtn];
        [self refreshPaintStyle];

        // Right zone: diamond (Use/Mine/Rotate/Pipette) + secondary row (Pickup/Shoot/Tab)
        _btnUse     = [self track:[FIOSActionButton mouseButton:@"Use" symbol:@"hand.tap.fill" button:FIOS_MOUSE_LEFT]];
        _btnMine    = [self track:[FIOSActionButton mouseButton:@"Mine" symbol:@"hammer.fill" button:FIOS_MOUSE_RIGHT]];
        _btnRotate  = [self track:[FIOSActionButton keyButton:@"Rot" symbol:@"rotate.right" scancode:FIOS_SC_R latching:NO]];
        _btnPipette = [self track:[FIOSActionButton keyButton:@"Pick" symbol:@"eyedropper" scancode:FIOS_SC_Q latching:NO]];
        _btnPickup  = [self track:[FIOSActionButton keyButton:@"Grab" symbol:nil scancode:FIOS_SC_F latching:NO]];
        _btnShoot   = [self track:[FIOSActionButton keyButton:@"Fire" symbol:nil scancode:FIOS_SC_SPACE latching:NO]];
        _btnWeapon  = [self track:[FIOSActionButton keyButton:@"Gun"  symbol:nil scancode:FIOS_SC_TAB latching:NO]];
    }
    return self;
}

- (void)tapScheme   { FIOSHapticLight(); if (self.onActionScheme) self.onActionScheme(); }
- (void)tapKeyboard { FIOSHapticLight(); if (self.onActionKeyboard) self.onActionKeyboard(); }
- (void)tapSettings { FIOSHapticLight(); if (self.onActionSettings) self.onActionSettings(); }
- (void)tapHide     { FIOSHapticLight(); if (self.onActionHide) self.onActionHide(); }
- (void)tapPaint    { FIOSHapticLight(); if (self.onActionPaintToggle) self.onActionPaintToggle(); }

- (void)refreshPaintStyle {
    BOOL on = self.paintDrag;
    self.paintBtn.backgroundColor = on ? FIOSAccentColor() : [UIColor colorWithRed:0.15 green:0.16 blue:0.18 alpha:0.88];
    UIColor *fg = on ? UIColor.blackColor : [UIColor colorWithWhite:0.95 alpha:0.96];
    self.paintBtn.tintColor = fg;
    [self.paintBtn setTitleColor:fg forState:UIControlStateNormal];
}

- (void)setPaintDrag:(BOOL)paintDrag {
    _paintDrag = paintDrag;
    [self refreshPaintStyle];
}

- (void)setScheme:(FIOSControlScheme)scheme {
    _scheme = scheme;
    NSString *sym = (scheme == FIOSControlSchemeDirectTouch) ? @"hand.tap"
                  : (scheme == FIOSControlSchemeDirectAim)   ? @"scope"
                  : (scheme == FIOSControlSchemeTwinStick)   ? @"gamecontroller"
                                                             : @"cursorarrow.motionlines";
    UIImageSymbolConfiguration *cfg = [UIImageSymbolConfiguration configurationWithPointSize:15.0 weight:UIImageSymbolWeightSemibold];
    [self.schemeBtn setImage:[UIImage systemImageNamed:sym withConfiguration:cfg] forState:UIControlStateNormal];
    self.aimStick.hidden = (scheme != FIOSControlSchemeTwinStick);
    self.paintBtn.hidden = (scheme != FIOSControlSchemeDirectAim);
    [self setNeedsLayout];
}

- (void)releaseAllInputs {
    [self.moveStick resetInput];
    [self.aimStick resetInput];
    for (FIOSActionButton *b in self.allButtons) {
        [b releaseInput];
    }
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGSize sz = self.bounds.size;
    if (sz.width < 100 || sz.height < 100) return;

    UIEdgeInsets safe = self.safeAreaInsets;
    CGFloat left = MAX(safe.left + 16.0, 24.0);
    CGFloat right = sz.width - MAX(safe.right + 16.0, 24.0);
    CGFloat usableW = right - left;
    CGFloat bottom = sz.height - MAX(safe.bottom + 8.0, 20.0);

    self.dividerLine.frame = CGRectMake(0, 0, sz.width, 1.0);

    // Compact top shoulder/utility bar
    NSArray<UIView *> *bar = @[_btnEsc, _btnInv, _btnMap, _btnTech, _btnAlt, _schemeBtn, _kbBtn, _settingsBtn, _hideBtn];
    CGFloat barH = 34.0;
    CGFloat barY = 8.0;
    CGFloat gap = 6.0;
    CGFloat itemW = (usableW - gap * (CGFloat)(bar.count - 1)) / (CGFloat)bar.count;
    for (NSUInteger i = 0; i < bar.count; i++) {
        bar[i].frame = CGRectMake(left + i * (itemW + gap), barY, itemW, barH);
    }

    // Tight modifier / secondary row directly beneath utility bar
    CGFloat modY = barY + barH + 8.0;
    CGFloat modH = 30.0;
    CGFloat stickSz = MIN(146.0, MAX(108.0, (bottom - (modY + modH + 6.0))));
    CGFloat modW = MAX(48.0, (stickSz - 6.0) * 0.5);
    self.btnShift.frame = CGRectMake(left, modY, modW, modH);
    self.btnCtrl.frame  = CGRectMake(left + modW + 6.0, modY, modW, modH);

    CGFloat secW = MIN(58.0, (usableW * 0.42 - 12.0) / 3.0);
    CGFloat secX0 = right - (secW * 3.0 + 12.0);
    self.btnPickup.frame = CGRectMake(secX0, modY, secW, modH);
    self.btnShoot.frame  = CGRectMake(secX0 + secW + 6.0, modY, secW, modH);
    self.btnWeapon.frame = CGRectMake(secX0 + (secW + 6.0) * 2.0, modY, secW, modH);

    // Main gamepad area below modifier row
    CGFloat bodyTop = modY + modH + 6.0;
    CGFloat bodyH = MAX(108.0, bottom - bodyTop);
    CGFloat midY = bodyTop + bodyH * 0.52;

    // Left stick (bigger for accurate direction switching)
    CGFloat actualStick = MIN(146.0, MIN(bodyH * 0.96, usableW * 0.34));
    self.moveStick.frame = CGRectMake(left, midY - actualStick * 0.5, actualStick, actualStick);

    // Right diamond cluster (compact 50pt buttons, 48pt spread)
    CGFloat dBtn = MIN(52.0, MAX(42.0, bodyH * 0.38));
    CGFloat dSpread = dBtn * 0.94;
    CGFloat dCenterX = right - dSpread - dBtn * 0.5;
    CGFloat dCenterY = midY;
    self.btnRotate.frame  = CGRectMake(dCenterX - dBtn * 0.5, dCenterY - dSpread - dBtn * 0.5, dBtn, dBtn);
    self.btnUse.frame     = CGRectMake(dCenterX + dSpread - dBtn * 0.5, dCenterY - dBtn * 0.5, dBtn, dBtn);
    self.btnMine.frame    = CGRectMake(dCenterX - dBtn * 0.5, dCenterY + dSpread - dBtn * 0.5, dBtn, dBtn);
    self.btnPipette.frame = CGRectMake(dCenterX - dSpread - dBtn * 0.5, dCenterY - dBtn * 0.5, dBtn, dBtn);

    // Center aim stick (visible only in Twin-Stick scheme)
    if (!self.aimStick.hidden) {
        CGFloat aimSz = MIN(104.0, MIN(bodyH * 0.80, usableW * 0.22));
        CGFloat cx = (CGRectGetMaxX(self.moveStick.frame) + CGRectGetMinX(self.btnPipette.frame)) * 0.5;
        self.aimStick.frame = CGRectMake(cx - aimSz * 0.5, midY - aimSz * 0.5, aimSz, aimSz);
    }
    // Center Paint toggle (visible only in Precise scheme)
    if (!self.paintBtn.hidden) {
        CGFloat cx = (CGRectGetMaxX(self.moveStick.frame) + CGRectGetMinX(self.btnPipette.frame)) * 0.5;
        CGFloat pW = 54.0, pH = 44.0;
        self.paintBtn.frame = CGRectMake(cx - pW * 0.5, midY - pH * 0.5, pW, pH);
    }
}

@end
