#import "FIOSControls.h"

@implementation FIOSActionButton

+ (instancetype)keyButton:(NSString *)title symbol:(NSString *)symbol scancode:(int)scancode latching:(BOOL)latching {
    FIOSActionButton *b = [self buttonWithType:UIButtonTypeCustom];
    b.scancode = scancode;
    b.latching = latching;
    b.caption = title;
    [b configureTitle:title symbol:symbol];
    return b;
}

+ (instancetype)mouseButton:(NSString *)title symbol:(NSString *)symbol button:(int)mouseBtn {
    FIOSActionButton *b = [self buttonWithType:UIButtonTypeCustom];
    b.mouseButton = mouseBtn;
    b.caption = title;
    [b configureTitle:title symbol:symbol];
    return b;
}

- (void)configureTitle:(NSString *)title symbol:(NSString *)symbol {
    self.clipsToBounds = YES;
    self.layer.borderWidth = 1.0;
    self.adjustsImageWhenHighlighted = NO;
    self.titleLabel.font = [UIFont systemFontOfSize:11.0 weight:UIFontWeightSemibold];
    self.titleLabel.textAlignment = NSTextAlignmentCenter;
    self.titleLabel.adjustsFontSizeToFitWidth = YES;
    self.titleLabel.minimumScaleFactor = 0.7;

    if (symbol.length > 0) {
        UIImageSymbolConfiguration *cfg = [UIImageSymbolConfiguration configurationWithPointSize:16.0 weight:UIImageSymbolWeightSemibold];
        UIImage *img = [UIImage systemImageNamed:symbol withConfiguration:cfg];
        [self setImage:img forState:UIControlStateNormal];
        self.imageView.contentMode = UIViewContentModeScaleAspectFit;
    }
    if (title.length > 0) {
        [self setTitle:title forState:UIControlStateNormal];
    }

    [self addTarget:self action:@selector(handleDown) forControlEvents:UIControlEventTouchDown];
    [self addTarget:self action:@selector(handleUp) forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside | UIControlEventTouchCancel];
    [self refreshStyle];
}

- (void)setInputHeld:(BOOL)inputHeld {
    if (_inputHeld == inputHeld) return;
    _inputHeld = inputHeld;
    if (self.mouseButton > 0) {
        FIOSMouseButton(self.mouseButton, inputHeld ? 1 : 0);
    } else if (self.scancode > 0) {
        FIOSKeyboard(self.scancode, inputHeld ? 1 : 0);
    }
    [self refreshStyle];
}

- (void)handleDown {
    if (self.onWake) self.onWake();
    FIOSHapticLight();
    if (self.latching) {
        self.inputHeld = !self.inputHeld;
    } else {
        self.inputHeld = YES;
    }
}

- (void)handleUp {
    if (!self.latching) {
        self.inputHeld = NO;
    }
}

- (void)releaseInput {
    self.inputHeld = NO;
}

- (void)refreshStyle {
    BOOL h = self.inputHeld;
    self.backgroundColor = FIOSButtonFill(h);
    UIColor *fg = h ? [UIColor colorWithWhite:0.06 alpha:1.0] : [UIColor colorWithWhite:0.95 alpha:0.96];
    self.tintColor = fg;
    [self setTitleColor:fg forState:UIControlStateNormal];
    self.layer.borderColor = h
        ? [UIColor colorWithWhite:1.0 alpha:0.45].CGColor
        : [UIColor colorWithWhite:1.0 alpha:0.20].CGColor;
}

- (void)setHighlighted:(BOOL)highlighted {
    (void)highlighted;
    [super setHighlighted:NO];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGSize sz = self.bounds.size;
    self.layer.cornerRadius = MIN(sz.width, sz.height) * (sz.height > 44.0 ? 0.5 : 0.28);
    if (self.imageView.image && self.titleLabel.text.length > 0 && sz.height >= 44.0) {
        CGFloat iconSz = MIN(22.0, sz.height * 0.40);
        self.imageView.frame = CGRectMake((sz.width - iconSz) * 0.5, sz.height * 0.16, iconSz, iconSz);
        self.titleLabel.frame = CGRectMake(2.0, sz.height * 0.58, sz.width - 4.0, sz.height * 0.30);
    } else if (self.imageView.image && !self.titleLabel.text.length) {
        CGFloat iconSz = MIN(20.0, MIN(sz.width, sz.height) * 0.52);
        self.imageView.frame = CGRectMake((sz.width - iconSz) * 0.5, (sz.height - iconSz) * 0.5, iconSz, iconSz);
    }
}

@end

static NSString *const kAimSensKey = @"fios_aim_sensitivity";

float FIOSGetAimSensitivity(void) {
    NSUserDefaults *ud = NSUserDefaults.standardUserDefaults;
    if ([ud objectForKey:kAimSensKey]) {
        return [ud floatForKey:kAimSensKey];
    }
    return 0.75f;
}

void FIOSSetAimSensitivity(float value) {
    float clamped = MAX(0.25f, MIN(2.0f, value));
    [NSUserDefaults.standardUserDefaults setFloat:clamped forKey:kAimSensKey];
}

@interface FIOSVirtualStick ()
@property(nonatomic, weak) UITouch *trackedTouch;
@property(nonatomic, assign) CGPoint originOffset; /* clamped follow-origin offset around home center */
@property(nonatomic, assign) CGPoint knobOffset;
@property(nonatomic, assign) BOOL active;
@property(nonatomic, assign) int lastDir; /* -1 idle, 0..7 eight directions */
@property(nonatomic, assign) BOOL keyW;
@property(nonatomic, assign) BOOL keyS;
@property(nonatomic, assign) BOOL keyA;
@property(nonatomic, assign) BOOL keyD;
@property(nonatomic, assign) CFTimeInterval lastAimTime;
@property(nonatomic, strong) CADisplayLink *aimLink;
@end

@implementation FIOSVirtualStick

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.backgroundColor = UIColor.clearColor;
        self.multipleTouchEnabled = YES;
        _lastDir = -1;
    }
    return self;
}

- (void)dealloc {
    [_aimLink invalidate];
}

- (BOOL)pointInside:(CGPoint)point withEvent:(UIEvent *)event {
    (void)event;
    CGPoint c = CGPointMake(CGRectGetMidX(self.bounds), CGRectGetMidY(self.bounds));
    CGFloat r = MIN(self.bounds.size.width, self.bounds.size.height) * 0.66;
    return hypot(point.x - c.x, point.y - c.y) <= r;
}

/* State-diffed WASD emission: always send RELEASES before PRESSES so
 * fast direction changes never send opposing keys or get confused. */
- (void)applyDirection:(int)dir {
    BOOL up    = (dir == 5 || dir == 6 || dir == 7);
    BOOL down  = (dir == 1 || dir == 2 || dir == 3);
    BOOL left  = (dir == 3 || dir == 4 || dir == 5);
    BOOL right = (dir == 7 || dir == 0 || dir == 1);

    if (dir != _lastDir) {
        if (_lastDir < 0 && dir >= 0) FIOSHapticLight();
        _lastDir = dir;
    }

    // 1. Releases first
    if (_keyW && !up)    { FIOSKeyboard(FIOS_SC_W, 0); _keyW = NO; }
    if (_keyS && !down)  { FIOSKeyboard(FIOS_SC_S, 0); _keyS = NO; }
    if (_keyA && !left)  { FIOSKeyboard(FIOS_SC_A, 0); _keyA = NO; }
    if (_keyD && !right) { FIOSKeyboard(FIOS_SC_D, 0); _keyD = NO; }

    // 2. Presses second
    if (!_keyW && up)    { FIOSKeyboard(FIOS_SC_W, 1); _keyW = YES; }
    if (!_keyS && down)  { FIOSKeyboard(FIOS_SC_S, 1); _keyS = YES; }
    if (!_keyA && left)  { FIOSKeyboard(FIOS_SC_A, 1); _keyA = YES; }
    if (!_keyD && right) { FIOSKeyboard(FIOS_SC_D, 1); _keyD = YES; }
}

- (void)aimTick:(CADisplayLink *)link {
    CFTimeInterval now = CACurrentMediaTime();
    CFTimeInterval dt = (self.lastAimTime > 0.0) ? (now - self.lastAimTime) : (link.targetTimestamp - link.timestamp);
    self.lastAimTime = now;
    dt = MAX(0.004, MIN(0.05, dt));

    if (!self.active || !self.cursorAimMode) return;
    CGFloat maxR = MIN(self.bounds.size.width, self.bounds.size.height) * 0.40;
    if (maxR <= 1.0) return;
    CGFloat nx = self.knobOffset.x / maxR;
    CGFloat ny = self.knobOffset.y / maxR;
    CGFloat mag = hypot(nx, ny);
    const CGFloat deadzone = 0.14;
    if (mag < deadzone) return;

    /* Smooth zero-jump curve in pt/s (independent of 60Hz vs 120Hz ProMotion):
     * small nudges ~15-45 pt/s for tile precision, full tilt ~260 pt/s * sens. */
    CGFloat t = MIN(1.0, (mag - deadzone) / (1.0 - deadzone));
    CGFloat speedPtPerSec = 260.0 * (CGFloat)FIOSGetAimSensitivity() * pow(t, 2.3);
    CGFloat step = speedPtPerSec * dt;
    CGFloat dx = (nx / mag) * step;
    CGFloat dy = (ny / mag) * step;
    if (self.onAimDelta) self.onAimDelta(dx, dy);
}

static int fios_sector_with_hysteresis(double angle, int currentDir) {
    /* 8 equal 45-degree sectors centered at multiples of pi/4 (0=E, 2=S, 4=W, 6=N).
     * Apply 4.5-degree hysteresis only against adjacent sectors so 90/180-degree
     * reversals fire instantaneously. */
    const double step = M_PI / 4.0;
    int raw = (int)llround(angle / step);
    raw = ((raw % 8) + 8) % 8;
    if (currentDir < 0 || raw == currentDir) return raw;

    int diff = (raw - currentDir + 8) % 8;
    if (diff == 1 || diff == 7) {
        double center = currentDir * step;
        double delta = angle - center;
        while (delta > M_PI) delta -= 2.0 * M_PI;
        while (delta < -M_PI) delta += 2.0 * M_PI;
        double threshold = (step * 0.5) + (4.5 * M_PI / 180.0);
        if (fabs(delta) < threshold) {
            return currentDir;
        }
    }
    return raw;
}

- (void)updateWithPoint:(CGPoint)p isBegin:(BOOL)isBegin {
    if (self.onWake) self.onWake();
    CGPoint home = CGPointMake(CGRectGetMidX(self.bounds), CGRectGetMidY(self.bounds));
    CGFloat maxR = MIN(self.bounds.size.width, self.bounds.size.height) * 0.40;
    const CGFloat maxLeash = 28.0;

    if (!self.cursorAimMode && isBegin) {
        CGFloat odx = p.x - home.x;
        CGFloat ody = p.y - home.y;
        CGFloat odist = hypot(odx, ody);
        if (odist <= maxR * 0.55) {
            self.originOffset = CGPointZero;
        } else if (odist > 0.001) {
            // Shift origin partway toward an off-center touch (clamped to 22pt).
            CGFloat shift = MIN(22.0, odist - maxR * 0.35);
            self.originOffset = CGPointMake((odx / odist) * shift, (ody / odist) * shift);
        }
    }

    CGPoint origin = CGPointMake(home.x + self.originOffset.x, home.y + self.originOffset.y);
    CGFloat dx = p.x - origin.x;
    CGFloat dy = p.y - origin.y;
    CGFloat dist = hypot(dx, dy);

    if (dist > maxR && dist > 0.001) {
        if (!self.cursorAimMode) {
            // Clamped follow-origin: drag virtual center slightly toward thumb overshoot
            // so snapping back in the opposite direction reverses instantly!
            CGFloat pull = dist - maxR;
            CGFloat nx = self.originOffset.x + (dx / dist) * pull;
            CGFloat ny = self.originOffset.y + (dy / dist) * pull;
            CGFloat nd = hypot(nx, ny);
            if (nd > maxLeash && nd > 0.001) {
                nx = (nx / nd) * maxLeash;
                ny = (ny / nd) * maxLeash;
            }
            self.originOffset = CGPointMake(nx, ny);
            origin = CGPointMake(home.x + nx, home.y + ny);
            dx = p.x - origin.x;
            dy = p.y - origin.y;
            dist = hypot(dx, dy);
        }
        if (dist > maxR && dist > 0.001) {
            dx = (dx / dist) * maxR;
            dy = (dy / dist) * maxR;
        }
    }

    self.knobOffset = CGPointMake(dx, dy);

    if (self.cursorAimMode) {
        if (!self.aimLink) {
            self.lastAimTime = CACurrentMediaTime();
            self.aimLink = [CADisplayLink displayLinkWithTarget:self selector:@selector(aimTick:)];
            [self.aimLink addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
        }
    } else {
        if (dist < maxR * 0.16) {
            [self applyDirection:-1];
        } else {
            double angle = atan2(dy, dx);
            [self applyDirection:fios_sector_with_hysteresis(angle, self.lastDir)];
        }
    }
    [self setNeedsDisplay];
}

- (void)resetInput {
    self.trackedTouch = nil;
    self.active = NO;
    self.originOffset = CGPointZero;
    self.knobOffset = CGPointZero;
    if (!self.cursorAimMode) {
        [self applyDirection:-1];
    }
    [self.aimLink invalidate];
    self.aimLink = nil;
    [self setNeedsDisplay];
}

- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    (void)event;
    if (self.trackedTouch != nil) return;
    UITouch *t = touches.anyObject;
    if (!t) return;
    self.trackedTouch = t;
    self.active = YES;
    [self updateWithPoint:[t locationInView:self] isBegin:YES];
}

- (void)touchesMoved:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    (void)event;
    if (!self.trackedTouch || ![touches containsObject:self.trackedTouch]) return;
    [self updateWithPoint:[self.trackedTouch locationInView:self] isBegin:NO];
}

- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    (void)event;
    if (!self.trackedTouch || ![touches containsObject:self.trackedTouch]) return;
    [self resetInput];
}

- (void)touchesCancelled:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    (void)event;
    if (!self.trackedTouch || ![touches containsObject:self.trackedTouch]) return;
    [self resetInput];
}

- (void)drawRect:(CGRect)rect {
    (void)rect;
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    CGPoint home = CGPointMake(CGRectGetMidX(self.bounds), CGRectGetMidY(self.bounds));
    CGPoint c = CGPointMake(home.x + self.originOffset.x, home.y + self.originOffset.y);
    CGFloat outerR = MIN(self.bounds.size.width, self.bounds.size.height) * 0.45;
    CGFloat knobR = outerR * 0.38;

    // Outer translucent ring centered on live follow-origin
    CGRect outer = CGRectMake(c.x - outerR, c.y - outerR, outerR * 2.0, outerR * 2.0);
    CGContextSetFillColorWithColor(ctx, FIOSPanelColor(self.active ? 0.72 : 0.56).CGColor);
    CGContextFillEllipseInRect(ctx, outer);

    // Highlight active 8-way direction wedge for instant visual confirmation
    if (!self.cursorAimMode && self.active && self.lastDir >= 0) {
        CGFloat centerAngle = (CGFloat)self.lastDir * (CGFloat)(M_PI / 4.0);
        CGFloat half = (CGFloat)(M_PI / 8.0);
        CGContextSaveGState(ctx);
        CGContextMoveToPoint(ctx, c.x, c.y);
        CGContextAddArc(ctx, c.x, c.y, outerR - 1.5, centerAngle - half, centerAngle + half, 0);
        CGContextClosePath(ctx);
        CGContextSetFillColorWithColor(ctx, [FIOSAccentColor() colorWithAlphaComponent:0.26].CGColor);
        CGContextFillPath(ctx);
        CGContextRestoreGState(ctx);
    }

    CGContextSetStrokeColorWithColor(ctx, (self.active ? FIOSAccentColor() : [UIColor colorWithWhite:1.0 alpha:0.26]).CGColor);
    CGContextSetLineWidth(ctx, self.active ? 2.0 : 1.25);
    CGContextStrokeEllipseInRect(ctx, CGRectInset(outer, 1.0, 1.0));

    // Subtle 8-way compass ticks
    CGContextSetStrokeColorWithColor(ctx, [UIColor colorWithWhite:1.0 alpha:0.20].CGColor);
    CGContextSetLineWidth(ctx, 1.1);
    for (int i = 0; i < 8; i++) {
        CGFloat a = (CGFloat)i * (CGFloat)(M_PI / 4.0);
        CGFloat r0 = (i % 2 == 0) ? outerR * 0.72 : outerR * 0.80;
        CGFloat r1 = outerR * 0.90;
        CGContextMoveToPoint(ctx, c.x + cos(a) * r0, c.y + sin(a) * r0);
        CGContextAddLineToPoint(ctx, c.x + cos(a) * r1, c.y + sin(a) * r1);
    }
    CGContextStrokePath(ctx);

    // Inner thumb puck
    CGPoint k = CGPointMake(c.x + self.knobOffset.x, c.y + self.knobOffset.y);
    CGRect knob = CGRectMake(k.x - knobR, k.y - knobR, knobR * 2.0, knobR * 2.0);
    UIColor *knobFill = self.active
        ? FIOSAccentColor()
        : (self.cursorAimMode ? [UIColor colorWithRed:0.30 green:0.42 blue:0.55 alpha:0.78] : [UIColor colorWithWhite:0.88 alpha:0.38]);
    CGContextSetFillColorWithColor(ctx, knobFill.CGColor);
    CGContextFillEllipseInRect(ctx, knob);
    CGContextSetStrokeColorWithColor(ctx, [UIColor colorWithWhite:1.0 alpha:0.48].CGColor);
    CGContextSetLineWidth(ctx, 1.2);
    CGContextStrokeEllipseInRect(ctx, CGRectInset(knob, 0.8, 0.8));

    // Crosshair glyph inside puck for aim mode
    if (self.cursorAimMode) {
        CGContextSetStrokeColorWithColor(ctx, [UIColor colorWithWhite:1.0 alpha:self.active ? 0.95 : 0.7].CGColor);
        CGContextSetLineWidth(ctx, 1.5);
        CGFloat cr = knobR * 0.36;
        CGContextMoveToPoint(ctx, k.x - cr, k.y);
        CGContextAddLineToPoint(ctx, k.x + cr, k.y);
        CGContextMoveToPoint(ctx, k.x, k.y - cr);
        CGContextAddLineToPoint(ctx, k.x, k.y + cr);
        CGContextStrokePath(ctx);
    }
}

@end
