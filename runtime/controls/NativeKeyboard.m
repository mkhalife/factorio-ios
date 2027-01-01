#import "FIOSControls.h"

@interface FIOSKeyInputProxy : UITextField <UITextFieldDelegate>
@property(nonatomic, copy) void (^onReturn)(void);
@property(nonatomic, copy) void (^onBackspace)(void);
@end

@implementation FIOSKeyInputProxy
- (void)deleteBackward {
    [super deleteBackward];
    if (self.onBackspace) self.onBackspace();
}
@end

@interface FIOSNativeKeyboard () <UITextFieldDelegate>
@property(nonatomic, strong) FIOSKeyInputProxy *field;
@end

@implementation FIOSNativeKeyboard

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.backgroundColor = UIColor.clearColor;
        self.userInteractionEnabled = NO;

        _field = [[FIOSKeyInputProxy alloc] initWithFrame:CGRectMake(-100, -100, 10, 10)];
        _field.autocorrectionType = UITextAutocorrectionTypeNo;
        _field.autocapitalizationType = UITextAutocapitalizationTypeNone;
        _field.spellCheckingType = UITextSpellCheckingTypeNo;
        _field.smartQuotesType = UITextSmartQuotesTypeNo;
        _field.smartDashesType = UITextSmartDashesTypeNo;
        _field.keyboardAppearance = UIKeyboardAppearanceDark;
        _field.returnKeyType = UIReturnKeyDone;
        _field.delegate = self;
        _field.text = @" "; /* sentinel so deleteBackward always fires */
        [_field addTarget:self action:@selector(textChanged:) forControlEvents:UIControlEventEditingChanged];

        __weak typeof(self) weakSelf = self;
        _field.onBackspace = ^{
            (void)weakSelf;
            FIOSKeyboard(FIOS_SC_BACKSPACE, 1);
            FIOSKeyboard(FIOS_SC_BACKSPACE, 0);
        };

        _field.inputAccessoryView = [self buildAccessoryBar];
        [self addSubview:_field];
    }
    return self;
}

- (UIView *)buildAccessoryBar {
    UIToolbar *bar = [[UIToolbar alloc] initWithFrame:CGRectMake(0, 0, 320, 40)];
    bar.barStyle = UIBarStyleBlack;
    bar.translucent = YES;
    bar.tintColor = FIOSAccentColor();

    NSArray<NSDictionary *> *items = @[
        @{@"t": @"Esc", @"sc": @(FIOS_SC_ESCAPE)},
        @{@"t": @"Tab", @"sc": @(FIOS_SC_TAB)},
        @{@"t": @"←",   @"sc": @(FIOS_SC_LEFT)},
        @{@"t": @"↑",   @"sc": @(FIOS_SC_UP)},
        @{@"t": @"↓",   @"sc": @(FIOS_SC_DOWN)},
        @{@"t": @"→",   @"sc": @(FIOS_SC_RIGHT)},
        @{@"t": @"^C",  @"sc": @(FIOS_SC_C), @"ctrl": @YES},
        @{@"t": @"^V",  @"sc": @(FIOS_SC_V), @"ctrl": @YES},
        @{@"t": @"^Z",  @"sc": @(FIOS_SC_Z), @"ctrl": @YES},
        @{@"t": @"F5",  @"sc": @(FIOS_SC_F5)},
    ];

    NSMutableArray<UIBarButtonItem *> *barItems = [NSMutableArray array];
    for (NSDictionary *info in items) {
        UIBarButtonItem *btn = [[UIBarButtonItem alloc] initWithTitle:info[@"t"]
                                                                style:UIBarButtonItemStylePlain
                                                               target:self
                                                               action:@selector(accessoryTapped:)];
        btn.tag = [info[@"sc"] integerValue] | ([info[@"ctrl"] boolValue] ? (1 << 16) : 0);
        [barItems addObject:btn];
    }
    [barItems addObject:[[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemFlexibleSpace target:nil action:nil]];
    [barItems addObject:[[UIBarButtonItem alloc] initWithTitle:@"Done" style:UIBarButtonItemStyleDone target:self action:@selector(closeKeyboard)]];
    bar.items = barItems;
    return bar;
}

- (void)accessoryTapped:(UIBarButtonItem *)sender {
    FIOSHapticLight();
    int raw = (int)sender.tag;
    BOOL ctrl = (raw & (1 << 16)) != 0;
    int sc = raw & 0xFFFF;
    if (ctrl) FIOSKeyboard(FIOS_SC_LCTRL, 1);
    FIOSKeyboard(sc, 1);
    FIOSKeyboard(sc, 0);
    if (ctrl) FIOSKeyboard(FIOS_SC_LCTRL, 0);
}

- (void)textChanged:(UITextField *)tf {
    NSString *val = tf.text ?: @"";
    if (val.length > 1) {
        NSString *added = [val substringFromIndex:1];
        if (added.length > 0) {
            FIOSTextInput(added.UTF8String);
        }
    }
    tf.text = @" ";
}

- (BOOL)textFieldShouldReturn:(UITextField *)textField {
    (void)textField;
    FIOSKeyboard(FIOS_SC_RETURN, 1);
    FIOSKeyboard(FIOS_SC_RETURN, 0);
    return NO;
}

- (BOOL)isKeyboardOpen {
    return self.field.isFirstResponder;
}

- (void)openKeyboard {
    self.field.text = @" ";
    [self.field becomeFirstResponder];
}

- (void)closeKeyboard {
    [self.field resignFirstResponder];
}

- (void)toggleKeyboard {
    if (self.isKeyboardOpen) [self closeKeyboard];
    else [self openKeyboard];
}

@end
