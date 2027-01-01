#import "FIOSControls.h"

@interface FIOSPerfOverlay ()
@property(nonatomic, strong) UILabel *telemetryLabel;
@property(nonatomic, strong) UIView *drawer;
@property(nonatomic, strong) UISegmentedControl *schemeSeg;
@property(nonatomic, strong) UISegmentedControl *scaleSeg;
@property(nonatomic, strong) UISegmentedControl *fpsSeg;
@property(nonatomic, strong) UISegmentedControl *aimSeg;
@property(nonatomic, strong) UISwitch *thermalSwitch;
@property(nonatomic, strong) UISwitch *marginSwitch;
@property(nonatomic, strong) UISwitch *mineLockSwitch;
@property(nonatomic, strong) UILabel *syncStatusLabel;
@property(nonatomic, strong) UIButton *syncNowBtn;
@property(nonatomic, strong) UIButton *pickFolderBtn;
@property(nonatomic, assign, readwrite) BOOL drawerOpen;
@end

@implementation FIOSPerfOverlay

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.backgroundColor = UIColor.clearColor;
        [self buildDrawer];
    }
    return self;
}

- (UILabel *)rowLabel:(NSString *)text {
    UILabel *l = [UILabel new];
    l.text = text;
    l.font = [UIFont systemFontOfSize:13.0 weight:UIFontWeightMedium];
    l.textColor = [UIColor colorWithWhite:0.90 alpha:1.0];
    return l;
}

- (void)buildDrawer {
    _drawer = [UIView new];
    _drawer.backgroundColor = FIOSPanelColor(0.95);
    _drawer.layer.cornerRadius = 16.0;
    _drawer.layer.borderWidth = 1.0;
    _drawer.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.16].CGColor;
    _drawer.hidden = YES;
    [self addSubview:_drawer];

    _telemetryLabel = [UILabel new];
    _telemetryLabel.font = [UIFont monospacedSystemFontOfSize:11.5 weight:UIFontWeightSemibold];
    _telemetryLabel.textColor = FIOSAccentColor();
    _telemetryLabel.textAlignment = NSTextAlignmentCenter;
    _telemetryLabel.text = @"-- FPS • --×-- • -- MB • Nominal";
    [_drawer addSubview:_telemetryLabel];

    _schemeSeg = [[UISegmentedControl alloc] initWithItems:@[@"Direct", @"Precise", @"Twin", @"Pad"]];
    _schemeSeg.selectedSegmentTintColor = FIOSAccentColor();
    [_schemeSeg setTitleTextAttributes:@{NSForegroundColorAttributeName: UIColor.blackColor} forState:UIControlStateSelected];
    [_schemeSeg setTitleTextAttributes:@{NSForegroundColorAttributeName: UIColor.whiteColor} forState:UIControlStateNormal];
    [_schemeSeg addTarget:self action:@selector(schemeChanged:) forControlEvents:UIControlEventValueChanged];

    _scaleSeg = [[UISegmentedControl alloc] initWithItems:@[@"1.5×", @"2.0×", @"2.5×", @"3.0×"]];
    _scaleSeg.selectedSegmentTintColor = FIOSAccentColor();
    [_scaleSeg setTitleTextAttributes:@{NSForegroundColorAttributeName: UIColor.blackColor} forState:UIControlStateSelected];
    [_scaleSeg setTitleTextAttributes:@{NSForegroundColorAttributeName: UIColor.whiteColor} forState:UIControlStateNormal];
    [_scaleSeg addTarget:self action:@selector(scaleChanged:) forControlEvents:UIControlEventValueChanged];

    _fpsSeg = [[UISegmentedControl alloc] initWithItems:@[@"30", @"60", @"Uncap"]];
    _fpsSeg.selectedSegmentTintColor = FIOSAccentColor();
    [_fpsSeg setTitleTextAttributes:@{NSForegroundColorAttributeName: UIColor.blackColor} forState:UIControlStateSelected];
    [_fpsSeg setTitleTextAttributes:@{NSForegroundColorAttributeName: UIColor.whiteColor} forState:UIControlStateNormal];
    [_fpsSeg addTarget:self action:@selector(fpsChanged:) forControlEvents:UIControlEventValueChanged];

    _aimSeg = [[UISegmentedControl alloc] initWithItems:@[@"Slow", @"Med", @"Fast"]];
    _aimSeg.selectedSegmentTintColor = FIOSAccentColor();
    [_aimSeg setTitleTextAttributes:@{NSForegroundColorAttributeName: UIColor.blackColor} forState:UIControlStateSelected];
    [_aimSeg setTitleTextAttributes:@{NSForegroundColorAttributeName: UIColor.whiteColor} forState:UIControlStateNormal];
    [_aimSeg addTarget:self action:@selector(aimChanged:) forControlEvents:UIControlEventValueChanged];

    _thermalSwitch = [UISwitch new];
    _thermalSwitch.onTintColor = FIOSAccentColor();
    [_thermalSwitch addTarget:self action:@selector(thermalToggled:) forControlEvents:UIControlEventValueChanged];

    _marginSwitch = [UISwitch new];
    _marginSwitch.onTintColor = FIOSAccentColor();
    [_marginSwitch addTarget:self action:@selector(marginToggled:) forControlEvents:UIControlEventValueChanged];

    _mineLockSwitch = [UISwitch new];
    _mineLockSwitch.onTintColor = FIOSAccentColor();
    [_mineLockSwitch addTarget:self action:@selector(mineLockToggled:) forControlEvents:UIControlEventValueChanged];

    _syncStatusLabel = [UILabel new];
    _syncStatusLabel.font = [UIFont systemFontOfSize:11.5 weight:UIFontWeightRegular];
    _syncStatusLabel.textColor = [UIColor colorWithWhite:0.75 alpha:1.0];

    _pickFolderBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    [_pickFolderBtn setTitle:@"iCloud Folder" forState:UIControlStateNormal];
    _pickFolderBtn.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.12];
    _pickFolderBtn.tintColor = UIColor.whiteColor;
    _pickFolderBtn.layer.cornerRadius = 8.0;
    [_pickFolderBtn addTarget:self action:@selector(tapPickFolder) forControlEvents:UIControlEventTouchUpInside];

    _syncNowBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    [_syncNowBtn setTitle:@"Sync Now" forState:UIControlStateNormal];
    _syncNowBtn.backgroundColor = FIOSAccentColor();
    _syncNowBtn.tintColor = UIColor.blackColor;
    _syncNowBtn.layer.cornerRadius = 8.0;
    _syncNowBtn.titleLabel.font = [UIFont systemFontOfSize:13.0 weight:UIFontWeightSemibold];
    [_syncNowBtn addTarget:self action:@selector(tapSyncNow) forControlEvents:UIControlEventTouchUpInside];

    UIButton *kbBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    [kbBtn setTitle:@"Keyboard" forState:UIControlStateNormal];
    kbBtn.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.12];
    kbBtn.tintColor = UIColor.whiteColor;
    kbBtn.layer.cornerRadius = 8.0;
    [kbBtn addTarget:self action:@selector(tapKB) forControlEvents:UIControlEventTouchUpInside];

    UIButton *closeBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    [closeBtn setTitle:@"Close" forState:UIControlStateNormal];
    closeBtn.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.16];
    closeBtn.tintColor = UIColor.whiteColor;
    closeBtn.layer.cornerRadius = 8.0;
    [closeBtn addTarget:self action:@selector(tapClose) forControlEvents:UIControlEventTouchUpInside];

    UIStackView *stack = [UIStackView new];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = 10.0;
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [_drawer addSubview:stack];

    [stack addArrangedSubview:_telemetryLabel];
    [stack addArrangedSubview:[self labeledRow:@"Controls" view:_schemeSeg]];
    [stack addArrangedSubview:[self labeledRow:@"Resolution" view:_scaleSeg]];
    [stack addArrangedSubview:[self labeledRow:@"FPS Cap" view:_fpsSeg]];
    [stack addArrangedSubview:[self labeledRow:@"Aim Speed" view:_aimSeg]];
    [stack addArrangedSubview:[self labeledRow:@"Auto Thermal Guard" view:_thermalSwitch]];
    [stack addArrangedSubview:[self labeledRow:@"Duo Corner Inset (10pt)" view:_marginSwitch]];
    [stack addArrangedSubview:[self labeledRow:@"Direct Mine-Lock (RMB)" view:_mineLockSwitch]];

    UIStackView *syncRow = [[UIStackView alloc] initWithArrangedSubviews:@[_pickFolderBtn, _syncNowBtn]];
    syncRow.axis = UILayoutConstraintAxisHorizontal;
    syncRow.spacing = 8.0;
    syncRow.distribution = UIStackViewDistributionFillEqually;
    [stack addArrangedSubview:syncRow];
    [stack addArrangedSubview:_syncStatusLabel];

    UIStackView *footer = [[UIStackView alloc] initWithArrangedSubviews:@[kbBtn, closeBtn]];
    footer.axis = UILayoutConstraintAxisHorizontal;
    footer.spacing = 8.0;
    footer.distribution = UIStackViewDistributionFillEqually;
    [stack addArrangedSubview:footer];

    [NSLayoutConstraint activateConstraints:@[
        [stack.topAnchor constraintEqualToAnchor:_drawer.topAnchor constant:14.0],
        [stack.leadingAnchor constraintEqualToAnchor:_drawer.leadingAnchor constant:14.0],
        [stack.trailingAnchor constraintEqualToAnchor:_drawer.trailingAnchor constant:-14.0],
        [stack.bottomAnchor constraintEqualToAnchor:_drawer.bottomAnchor constant:-14.0],
        [_pickFolderBtn.heightAnchor constraintEqualToConstant:34.0],
        [_syncNowBtn.heightAnchor constraintEqualToConstant:34.0],
        [kbBtn.heightAnchor constraintEqualToConstant:34.0],
        [closeBtn.heightAnchor constraintEqualToConstant:34.0],
    ]];
}

- (UIView *)labeledRow:(NSString *)title view:(UIView *)control {
    UIStackView *row = [[UIStackView alloc] initWithArrangedSubviews:@[[self rowLabel:title], control]];
    row.axis = UILayoutConstraintAxisHorizontal;
    row.alignment = UIStackViewAlignmentCenter;
    row.spacing = 8.0;
    return row;
}

- (void)syncControlsFromState {
    NSInteger segIdx = 0;
    switch (self.activeScheme) {
        case FIOSControlSchemeDirectTouch: segIdx = 0; break;
        case FIOSControlSchemeDirectAim:   segIdx = 1; break;
        case FIOSControlSchemeTwinStick:   segIdx = 2; break;
        case FIOSControlSchemeTrackpad:    segIdx = 3; break;
    }
    self.schemeSeg.selectedSegmentIndex = segIdx;
    float s = FIOSGetPreferredRenderScale();
    if (s <= 1.6f) self.scaleSeg.selectedSegmentIndex = 0;
    else if (s <= 2.1f) self.scaleSeg.selectedSegmentIndex = 1;
    else if (s <= 2.6f) self.scaleSeg.selectedSegmentIndex = 2;
    else self.scaleSeg.selectedSegmentIndex = 3;

    FIOSFPSCap cap = FIOSGetTargetFPS();
    self.fpsSeg.selectedSegmentIndex = (cap == FIOSFPSCap30) ? 0 : (cap == FIOSFPSCap60) ? 1 : 2;
    float aim = FIOSGetAimSensitivity();
    self.aimSeg.selectedSegmentIndex = (aim <= 0.6f) ? 0 : (aim <= 0.9f) ? 1 : 2;
    self.thermalSwitch.on = FIOSGetAutoThermalGuard();
    self.marginSwitch.on = FIOSGetCornerInsetEnabled();
    self.mineLockSwitch.on = self.mineLock;
    self.syncStatusLabel.text = [NSString stringWithFormat:@"Saves (%@): %@", FIOSSaveSyncFolderName(), FIOSSaveSyncStatusText()];
    [self refreshTelemetry];
}

- (void)setDrawerOpen:(BOOL)open {
    _drawerOpen = open;
    self.drawer.hidden = !open;
    self.userInteractionEnabled = open;
    if (open) {
        [self syncControlsFromState];
        [self setNeedsLayout];
    }
}

- (void)refreshTelemetry {
    int ww = 0, wh = 0, pw = 0, ph = 0;
    FIOSGetWindowMetrics(&ww, &wh, &pw, &ph);
    double fps = FIOSGetMeasuredFPS();
    double mem = FIOSGetResidentMemoryMB();
    NSString *therm = FIOSGetThermalStateLabel();
    self.telemetryLabel.text = [NSString stringWithFormat:@"%.0f FPS • %d×%d (%.1f×) • %.0f MB • %@",
                                fps, pw, ph, FIOSGetEffectiveRenderScale(), mem, therm];
    self.syncStatusLabel.text = [NSString stringWithFormat:@"Saves (%@): %@", FIOSSaveSyncFolderName(), FIOSSaveSyncStatusText()];
}

- (void)schemeChanged:(UISegmentedControl *)seg {
    FIOSHapticLight();
    static const FIOSControlScheme map[] = {
        FIOSControlSchemeDirectTouch,
        FIOSControlSchemeDirectAim,
        FIOSControlSchemeTwinStick,
        FIOSControlSchemeTrackpad,
    };
    NSInteger idx = MAX(0, MIN(3, seg.selectedSegmentIndex));
    self.activeScheme = map[idx];
    if (self.onSchemeChanged) self.onSchemeChanged(self.activeScheme);
}

- (void)scaleChanged:(UISegmentedControl *)seg {
    FIOSHapticLight();
    static const float scales[] = {1.5f, 2.0f, 2.5f, 3.0f};
    FIOSSetPreferredRenderScale(scales[seg.selectedSegmentIndex]);
    [self refreshTelemetry];
}

- (void)fpsChanged:(UISegmentedControl *)seg {
    FIOSHapticLight();
    FIOSFPSCap cap = (seg.selectedSegmentIndex == 0) ? FIOSFPSCap30 : (seg.selectedSegmentIndex == 1) ? FIOSFPSCap60 : FIOSFPSCapUncapped;
    FIOSSetTargetFPS(cap);
}

- (void)aimChanged:(UISegmentedControl *)seg {
    FIOSHapticLight();
    static const float speeds[] = {0.5f, 0.75f, 1.1f};
    FIOSSetAimSensitivity(speeds[seg.selectedSegmentIndex]);
}

- (void)thermalToggled:(UISwitch *)sw { FIOSSetAutoThermalGuard(sw.on); [self refreshTelemetry]; }
- (void)marginToggled:(UISwitch *)sw  { FIOSSetCornerInsetEnabled(sw.on); [self refreshTelemetry]; }
- (void)mineLockToggled:(UISwitch *)sw {
    self.mineLock = sw.on;
    if (self.onMineLockChanged) self.onMineLockChanged(sw.on);
}

- (void)tapPickFolder {
    UIViewController *vc = FIOSActiveViewController();
    // Hide the drawer and touch overlay while the system document picker is up.
    [self setDrawerOpen:NO];
    FIOSSetOverlayHiddenForModal(YES);
    __weak typeof(self) weakSelf = self;
    FIOSSaveSyncPresentFolderPicker(vc, ^(NSString *status) {
        FIOSSetOverlayHiddenForModal(NO);
        weakSelf.syncStatusLabel.text = [NSString stringWithFormat:@"Saves (%@): %@", FIOSSaveSyncFolderName(), status];
    });
}

- (void)tapSyncNow {
    self.syncStatusLabel.text = @"Syncing…";
    __weak typeof(self) weakSelf = self;
    FIOSSaveSyncNow(YES, ^(NSString *status) {
        weakSelf.syncStatusLabel.text = [NSString stringWithFormat:@"Saves (%@): %@", FIOSSaveSyncFolderName(), status];
    });
}

- (void)tapKB    { [self setDrawerOpen:NO]; if (self.onOpenKeyboard) self.onOpenKeyboard(); }
- (void)tapClose { [self setDrawerOpen:NO]; }

- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    (void)event;
    CGPoint p = [touches.anyObject locationInView:self];
    if (!CGRectContainsPoint(self.drawer.frame, p)) {
        [self setDrawerOpen:NO];
    }
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = MIN(360.0, self.bounds.size.width - 28.0);
    CGSize fit = [self.drawer systemLayoutSizeFittingSize:CGSizeMake(w, UILayoutFittingCompressedSize.height)
                            withHorizontalFittingPriority:UILayoutPriorityRequired
                                  verticalFittingPriority:UILayoutPriorityFittingSizeLevel];
    CGFloat h = MIN(fit.height, self.bounds.size.height - 40.0);
    self.drawer.frame = CGRectMake((self.bounds.size.width - w) * 0.5,
                                   MAX(24.0, (self.bounds.size.height - h) * 0.42),
                                   w, h);
}

@end
