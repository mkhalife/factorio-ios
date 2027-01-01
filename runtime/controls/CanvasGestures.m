#import "FIOSControls.h"

@interface FIOSCanvasGestures ()
@property(nonatomic, assign) CGPoint cursorNorm;       /* normalized [0..1] inside game frame */
@property(nonatomic, assign) CGPoint touchStartPos;
@property(nonatomic, assign) CGPoint lastPanPos;
@property(nonatomic, assign) CFTimeInterval touchStartTime;
@property(nonatomic, assign) BOOL trackingSingle;
@property(nonatomic, assign) BOOL singleDragging;
@property(nonatomic, assign) BOOL singleAiming;
@property(nonatomic, assign) BOOL singleMining;
@property(nonatomic, assign) BOOL doubleTapPending;
@property(nonatomic, assign) CFTimeInterval lastTapTime;
@property(nonatomic, assign) CGPoint lastTapPos;
@property(nonatomic, assign) BOOL pinchActive;
@property(nonatomic, assign) CGFloat lastPinchScale;
@property(nonatomic, assign) CGPoint lastTwoFingerMid;
@property(nonatomic, assign) CGFloat wheelAccum;
@property(nonatomic, strong) NSTimer *longPressTimer;
@property(nonatomic, assign) BOOL hwCursorActive;
@end

@implementation FIOSCanvasGestures

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.backgroundColor = UIColor.clearColor;
        self.multipleTouchEnabled = YES;
        self.userInteractionEnabled = YES;
        _cursorNorm = CGPointMake(0.5, 0.5);
    }
    return self;
}

- (void)dealloc {
    [_longPressTimer invalidate];
}

- (CGRect)effectiveGameFrame {
    if (self.gameFrameProvider) {
        CGRect f = self.gameFrameProvider();
        if (!CGRectIsEmpty(f)) return f;
    }
    return self.bounds;
}

- (CGPoint)normalizedPointFromViewPoint:(CGPoint)p {
    CGRect gf = [self effectiveGameFrame];
    if (gf.size.width <= 1.0 || gf.size.height <= 1.0) return CGPointMake(0.5, 0.5);
    CGFloat nx = (p.x - gf.origin.x) / gf.size.width;
    CGFloat ny = (p.y - gf.origin.y) / gf.size.height;
    nx = MAX(0.0, MIN(1.0, nx));
    ny = MAX(0.0, MIN(1.0, ny));
    return CGPointMake(nx, ny);
}

- (void)sendCursorNorm:(CGPoint)n {
    _cursorNorm = CGPointMake(MAX(0.0, MIN(1.0, n.x)), MAX(0.0, MIN(1.0, n.y)));
    FIOSMouseMoveAbs((float)_cursorNorm.x, (float)_cursorNorm.y);
    if (self.scheme == FIOSControlSchemeTwinStick || self.scheme == FIOSControlSchemeTrackpad || self.scheme == FIOSControlSchemeDirectAim || self.hwCursorActive) {
        [self setNeedsDisplay];
    }
}

- (void)moveReticleByDeltaX:(CGFloat)dx deltaY:(CGFloat)dy {
    CGRect gf = [self effectiveGameFrame];
    if (gf.size.width <= 1.0 || gf.size.height <= 1.0) return;
    CGPoint next = CGPointMake(_cursorNorm.x + dx / gf.size.width, _cursorNorm.y + dy / gf.size.height);
    [self sendCursorNorm:next];
}

- (void)setHardwareCursorNormalized:(CGPoint)norm visible:(BOOL)visible {
    _cursorNorm = CGPointMake(MAX(0.0, MIN(1.0, norm.x)), MAX(0.0, MIN(1.0, norm.y)));
    _hwCursorActive = visible;
    [self setNeedsDisplay];
}

- (void)setScheme:(FIOSControlScheme)scheme {
    if (_scheme == scheme) return;
    [self resetInput];
    _scheme = scheme;
    [self setNeedsDisplay];
}

- (void)cancelLongPress {
    [self.longPressTimer invalidate];
    self.longPressTimer = nil;
}

- (UITouch *)firstDirectTouchFromSet:(NSSet<UITouch *> *)touches {
    for (UITouch *t in touches) {
        if (t.type == UITouchTypeIndirectPointer) continue;
        return t;
    }
    return nil;
}

- (NSArray<UITouch *> *)liveTouchesFromEvent:(UIEvent *)event excluding:(NSSet<UITouch *> *)excluded {
    NSMutableArray<UITouch *> *live = [NSMutableArray array];
    for (UITouch *t in event.allTouches) {
        if (t.view != self) continue;
        if (t.type == UITouchTypeIndirectPointer) continue;
        if (excluded && [excluded containsObject:t]) continue;
        if (t.phase == UITouchPhaseBegan || t.phase == UITouchPhaseMoved || t.phase == UITouchPhaseStationary) {
            [live addObject:t];
        }
    }
    return live;
}

- (void)resetInput {
    [self cancelLongPress];
    if (self.singleDragging) {
        FIOSMouseButton(FIOS_MOUSE_LEFT, 0);
        self.singleDragging = NO;
    }
    if (self.singleMining) {
        FIOSMouseButton(FIOS_MOUSE_RIGHT, 0);
        self.singleMining = NO;
    }
    self.trackingSingle = NO;
    self.singleAiming = NO;
    self.doubleTapPending = NO;
    self.pinchActive = NO;
    self.lastPinchScale = 0.0;
    [self setNeedsDisplay];
}

- (void)beginLongPressMine {
    if (!self.trackingSingle || self.singleDragging || self.singleAiming || self.pinchActive) return;
    if (self.scheme != FIOSControlSchemeDirectTouch && self.scheme != FIOSControlSchemeDirectAim) return;
    self.singleMining = YES;
    FIOSHapticMedium();
    FIOSMouseButton(FIOS_MOUSE_RIGHT, 1);
    [self setNeedsDisplay];
}

- (CGFloat)distanceBetween:(UITouch *)a and:(UITouch *)b {
    CGPoint pa = [a locationInView:self];
    CGPoint pb = [b locationInView:self];
    return hypot(pa.x - pb.x, pa.y - pb.y);
}

- (CGPoint)midpointBetween:(UITouch *)a and:(UITouch *)b {
    CGPoint pa = [a locationInView:self];
    CGPoint pb = [b locationInView:self];
    return CGPointMake((pa.x + pb.x) * 0.5, (pa.y + pb.y) * 0.5);
}

- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    if (self.onWake) self.onWake();
    NSArray<UITouch *> *live = [self liveTouchesFromEvent:event excluding:nil];

    if (live.count >= 2) {
        [self cancelLongPress];
        if (self.singleDragging) {
            FIOSMouseButton(FIOS_MOUSE_LEFT, 0);
            self.singleDragging = NO;
        }
        if (self.singleMining) {
            FIOSMouseButton(FIOS_MOUSE_RIGHT, 0);
            self.singleMining = NO;
        }
        self.trackingSingle = NO;
        self.singleAiming = NO;
        self.doubleTapPending = NO;
        self.pinchActive = YES;
        self.lastPinchScale = [self distanceBetween:live[0] and:live[1]];
        self.lastTwoFingerMid = [self midpointBetween:live[0] and:live[1]];
        self.wheelAccum = 0.0;
        return;
    }

    // Single live touch — always clear any stale pinch flag first.
    UITouch *t = [self firstDirectTouchFromSet:touches];
    if (!t) return;
    self.pinchActive = NO;
    CGPoint p = [t locationInView:self];
    self.touchStartPos = p;
    self.lastPanPos = p;
    self.touchStartTime = t.timestamp;
    self.trackingSingle = YES;
    self.singleDragging = NO;
    self.singleAiming = NO;
    self.singleMining = NO;

    if (self.scheme == FIOSControlSchemeDirectTouch || self.scheme == FIOSControlSchemeDirectAim) {
        CGPoint norm = [self normalizedPointFromViewPoint:p];
        [self sendCursorNorm:norm];
        if (self.scheme == FIOSControlSchemeDirectAim) {
            self.doubleTapPending = (!self.mineLock && !self.paintDrag &&
                                     (t.timestamp - self.lastTapTime) < 0.28 &&
                                     hypot(p.x - self.lastTapPos.x, p.y - self.lastTapPos.y) < 28.0);
        } else {
            self.doubleTapPending = NO;
        }
        if (self.mineLock) {
            self.singleMining = YES;
            FIOSHapticLight();
            FIOSMouseButton(FIOS_MOUSE_RIGHT, 1);
        } else {
            [self cancelLongPress];
            __weak typeof(self) weakSelf = self;
            self.longPressTimer = [NSTimer scheduledTimerWithTimeInterval:0.32 repeats:NO block:^(NSTimer *timer) {
                (void)timer;
                [weakSelf beginLongPressMine];
            }];
        }
    } else if (self.scheme == FIOSControlSchemeTwinStick) {
        // Direct taps still click UI/menus naturally!
        CGPoint norm = [self normalizedPointFromViewPoint:p];
        [self sendCursorNorm:norm];
    }
    // Trackpad scheme: wait to see if user drags (relative glide) or taps (click at reticle).
}

- (void)touchesMoved:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    NSArray<UITouch *> *live = [self liveTouchesFromEvent:event excluding:nil];
    if (self.pinchActive) {
        if (live.count >= 2) {
            CGFloat dist = [self distanceBetween:live[0] and:live[1]];
            CGPoint mid = [self midpointBetween:live[0] and:live[1]];
            if (self.lastPinchScale > 1.0) {
                CGFloat delta = dist - self.lastPinchScale;
                self.wheelAccum += delta * 0.018;
                if (fabs(self.wheelAccum) >= 0.12) {
                    FIOSMouseWheel(0.0f, (float)self.wheelAccum);
                    self.wheelAccum = 0.0;
                }
            }
            self.lastPinchScale = dist;
            self.lastTwoFingerMid = mid;
        }
        return;
    }

    if (!self.trackingSingle) return;
    UITouch *t = [self firstDirectTouchFromSet:touches];
    if (!t) return;
    CGPoint p = [t locationInView:self];
    CGFloat moveFromStart = hypot(p.x - self.touchStartPos.x, p.y - self.touchStartPos.y);

    if (self.scheme == FIOSControlSchemeTrackpad) {
        CGFloat dx = p.x - self.lastPanPos.x;
        CGFloat dy = p.y - self.lastPanPos.y;
        self.lastPanPos = p;
        CGFloat speed = hypot(dx, dy);
        // Subtle velocity acceleration feels just like a MacBook trackpad.
        CGFloat accel = 1.0 + MIN(1.35, speed * 0.035);
        [self moveReticleByDeltaX:dx * accel deltaY:dy * accel];
        return;
    }

    if (self.scheme == FIOSControlSchemeDirectAim) {
        if (self.singleMining || self.singleDragging) {
            [self sendCursorNorm:[self normalizedPointFromViewPoint:p]];
            return;
        }
        if (self.paintDrag) {
            if (moveFromStart > 12.0) {
                [self cancelLongPress];
                self.singleDragging = YES;
                self.doubleTapPending = NO;
                FIOSMouseButton(FIOS_MOUSE_LEFT, 1);
                [self sendCursorNorm:[self normalizedPointFromViewPoint:p]];
            }
            return;
        }
        if (self.doubleTapPending && moveFromStart > 8.0) {
            [self cancelLongPress];
            self.singleDragging = YES;
            self.doubleTapPending = NO;
            FIOSMouseButton(FIOS_MOUSE_LEFT, 1);
            [self sendCursorNorm:[self normalizedPointFromViewPoint:p]];
            return;
        }
        // Default Hover-Aim: move cursor/ghost without pressing LMB, ramping a 26pt upward offset.
        if (moveFromStart > 10.0 && !self.singleAiming) {
            [self cancelLongPress];
            self.singleAiming = YES;
        }
        if (self.singleAiming) {
            CGFloat ramp = MIN(1.0, MAX(0.0, (moveFromStart - 10.0) / 24.0));
            CGFloat offY = 26.0 * ramp;
            [self sendCursorNorm:[self normalizedPointFromViewPoint:CGPointMake(p.x, p.y - offY)]];
            [self setNeedsDisplay];
        }
    } else if (self.scheme == FIOSControlSchemeDirectTouch) {
        if (self.singleMining) {
            [self sendCursorNorm:[self normalizedPointFromViewPoint:p]];
            return;
        }
        if (moveFromStart > 12.0 && !self.singleDragging) {
            [self cancelLongPress];
            self.singleDragging = YES;
            FIOSMouseButton(FIOS_MOUSE_LEFT, 1);
        }
        if (self.singleDragging) {
            [self sendCursorNorm:[self normalizedPointFromViewPoint:p]];
        }
    } else if (self.scheme == FIOSControlSchemeTwinStick) {
        if (moveFromStart > 10.0 && !self.singleDragging) {
            self.singleDragging = YES;
            FIOSMouseButton(FIOS_MOUSE_LEFT, 1);
        }
        if (self.singleDragging) {
            [self sendCursorNorm:[self normalizedPointFromViewPoint:p]];
        }
    }
}

- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    NSArray<UITouch *> *remaining = [self liveTouchesFromEvent:event excluding:touches];

    if (self.pinchActive) {
        if (remaining.count < 2) {
            self.pinchActive = NO;
            self.lastPinchScale = 0.0;
        }
        return;
    }

    UITouch *t = [self firstDirectTouchFromSet:touches];
    if (!t) return;
    CGPoint p = [t locationInView:self];
    CGFloat dist = hypot(p.x - self.touchStartPos.x, p.y - self.touchStartPos.y);
    CFTimeInterval dur = t.timestamp - self.touchStartTime;
    [self cancelLongPress];

    if (self.singleMining) {
        FIOSMouseButton(FIOS_MOUSE_RIGHT, 0);
        self.singleMining = NO;
    } else if (self.singleDragging) {
        FIOSMouseButton(FIOS_MOUSE_LEFT, 0);
        self.singleDragging = NO;
    } else if (self.singleAiming) {
        // Leave cursor parked cleanly at the aimed tile; do NOT click LMB on release.
        self.singleAiming = NO;
    } else if (self.trackingSingle && dist < 12.0 && dur < 0.32) {
        // Quick tap -> Left click!
        if (self.scheme != FIOSControlSchemeTrackpad) {
            [self sendCursorNorm:[self normalizedPointFromViewPoint:p]];
        }
        self.lastTapTime = t.timestamp;
        self.lastTapPos = p;
        FIOSHapticLight();
        FIOSMouseButton(FIOS_MOUSE_LEFT, 1);
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.035 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            FIOSMouseButton(FIOS_MOUSE_LEFT, 0);
        });
    }

    self.doubleTapPending = NO;
    self.trackingSingle = NO;
    [self setNeedsDisplay];
}

- (void)touchesCancelled:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    (void)touches; (void)event;
    [self resetInput];
}

- (void)drawRect:(CGRect)rect {
    (void)rect;
    BOOL showReticle = (self.scheme == FIOSControlSchemeTwinStick || self.scheme == FIOSControlSchemeTrackpad || self.scheme == FIOSControlSchemeDirectAim || self.hwCursorActive || self.singleMining);
    if (!showReticle) return;

    CGRect gf = [self effectiveGameFrame];
    CGPoint pt = CGPointMake(gf.origin.x + _cursorNorm.x * gf.size.width,
                             gf.origin.y + _cursorNorm.y * gf.size.height);
    CGContextRef ctx = UIGraphicsGetCurrentContext();

    if (self.singleMining) {
        // Amber mine indicator ring
        CGRect r = CGRectMake(pt.x - 22, pt.y - 22, 44, 44);
        CGContextSetStrokeColorWithColor(ctx, FIOSAccentColor().CGColor);
        CGContextSetLineWidth(ctx, 2.5);
        CGContextStrokeEllipseInRect(ctx, r);
        return;
    }

    // Crisp dark-outlined cursor arrow / crosshair
    CGContextSaveGState(ctx);
    CGContextTranslateCTM(ctx, pt.x, pt.y);
    if (self.scheme == FIOSControlSchemeTwinStick || self.scheme == FIOSControlSchemeDirectAim) {
        CGContextSetStrokeColorWithColor(ctx, [UIColor colorWithWhite:0.0 alpha:0.65].CGColor);
        CGContextSetLineWidth(ctx, 3.2);
        CGContextMoveToPoint(ctx, -10, 0); CGContextAddLineToPoint(ctx, -3, 0);
        CGContextMoveToPoint(ctx, 3, 0);   CGContextAddLineToPoint(ctx, 10, 0);
        CGContextMoveToPoint(ctx, 0, -10); CGContextAddLineToPoint(ctx, 0, -3);
        CGContextMoveToPoint(ctx, 0, 3);   CGContextAddLineToPoint(ctx, 0, 10);
        CGContextStrokePath(ctx);

        CGContextSetStrokeColorWithColor(ctx, FIOSAccentColor().CGColor);
        CGContextSetLineWidth(ctx, 1.6);
        CGContextMoveToPoint(ctx, -10, 0); CGContextAddLineToPoint(ctx, -3, 0);
        CGContextMoveToPoint(ctx, 3, 0);   CGContextAddLineToPoint(ctx, 10, 0);
        CGContextMoveToPoint(ctx, 0, -10); CGContextAddLineToPoint(ctx, 0, -3);
        CGContextMoveToPoint(ctx, 0, 3);   CGContextAddLineToPoint(ctx, 0, 10);
        CGContextStrokePath(ctx);
    } else {
        UIBezierPath *arrow = [UIBezierPath bezierPath];
        [arrow moveToPoint:CGPointMake(0, 0)];
        [arrow addLineToPoint:CGPointMake(0, 18)];
        [arrow addLineToPoint:CGPointMake(4.8, 13.8)];
        [arrow addLineToPoint:CGPointMake(8.6, 20.5)];
        [arrow addLineToPoint:CGPointMake(11.3, 19.0)];
        [arrow addLineToPoint:CGPointMake(7.5, 12.2)];
        [arrow addLineToPoint:CGPointMake(13.2, 12.2)];
        [arrow closePath];
        [[UIColor colorWithWhite:1.0 alpha:0.96] setFill];
        [[UIColor colorWithWhite:0.05 alpha:0.88] setStroke];
        arrow.lineWidth = 1.4;
        [arrow fill];
        [arrow stroke];
    }
    CGContextRestoreGState(ctx);
}

@end
