//
//  ConnectionShortcutRecorderView.m
//  Chicken Fork
//

#import "ConnectionShortcutRecorderView.h"
#import "KeyEquivalent.h"
#import <Carbon/Carbon.h>

@interface ConnectionShortcutRecorderView ()
{
    BOOL _isRecording;
    BOOL _hoveringClear;
    NSTrackingArea *_trackingArea;
}
@end

@implementation ConnectionShortcutRecorderView

- (instancetype)initWithFrame:(NSRect)frameRect
{
    self = [super initWithFrame:frameRect];
    if (self) {
        [self commonInit];
    }
    return self;
}

- (instancetype)initWithCoder:(NSCoder *)coder
{
    self = [super initWithCoder:coder];
    if (self) {
        [self commonInit];
    }
    return self;
}

- (void)commonInit
{
    self.enabled = NO;
    self.focusRingType = NSFocusRingTypeExterior;
}

- (BOOL)acceptsFirstResponder
{
    return self.enabled;
}

- (BOOL)canBecomeKeyView
{
    return self.enabled;
}

- (void)setEnabled:(BOOL)enabled
{
    [super setEnabled:enabled];
    if (!enabled && _isRecording) {
        [self stopRecording];
    }
    if (!enabled) {
        _hoveringClear = NO;
    }
    [self setNeedsDisplay:YES];
}

- (void)setHasConflict:(BOOL)hasConflict
{
    if (_hasConflict != hasConflict) {
        _hasConflict = hasConflict;
        [self setNeedsDisplay:YES];
    }
}

- (void)setShortcutCharacters:(nullable NSString *)characters modifiers:(NSEventModifierFlags)modifiers
{
    NSEventModifierFlags normMods = 0;
    NSString *normChars = [KeyEquivalent canonicalCharacters:characters
                                                   modifiers:modifiers
                                         normalizedModifiers:&normMods];
    _shortcutCharacters = [normChars copy];
    _shortcutModifiers = normChars ? normMods : 0;
    [self setNeedsDisplay:YES];
}

- (void)startRecording
{
    if (!self.enabled) {
        return;
    }
    if (self.window && [self.window firstResponder] != self) {
        [self.window makeFirstResponder:self];
    }
    if (!_isRecording) {
        _isRecording = YES;
        _hoveringClear = NO;
        [self setNeedsDisplay:YES];
    }
}

- (void)stopRecording
{
    if (_isRecording) {
        _isRecording = NO;
        [self setNeedsDisplay:YES];
    }
}

- (BOOL)resignFirstResponder
{
    _isRecording = NO;
    [self setNeedsDisplay:YES];
    return [super resignFirstResponder];
}

#pragma mark - Layout & Drawing

- (BOOL)showsClearButton
{
    return self.enabled && !_isRecording && _shortcutCharacters && [_shortcutCharacters length] > 0;
}

- (NSRect)clearButtonRect
{
    if (![self showsClearButton]) {
        return NSZeroRect;
    }
    NSRect bounds = self.bounds;
    CGFloat size = 14.0;
    return NSMakeRect(NSMaxX(bounds) - size - 4.0,
                      floor((NSHeight(bounds) - size) * 0.5),
                      size,
                      size);
}

- (void)drawFocusRingMask
{
    NSBezierPath *path = [NSBezierPath bezierPathWithRoundedRect:NSInsetRect(self.bounds, 0.5, 0.5)
                                                         xRadius:5.0
                                                         yRadius:5.0];
    [path fill];
}

- (NSRect)focusRingMaskBounds
{
    return self.bounds;
}

- (void)drawRect:(NSRect)dirtyRect
{
    NSRect bounds = self.bounds;
    NSBezierPath *bgPath = [NSBezierPath bezierPathWithRoundedRect:NSInsetRect(bounds, 0.75, 0.75)
                                                           xRadius:5.0
                                                           yRadius:5.0];

    NSColor *fillColor = nil;
    NSColor *borderColor = nil;
    CGFloat borderWidth = 1.0;

    if (!self.enabled) {
        fillColor = [[NSColor controlBackgroundColor] colorWithAlphaComponent:0.5];
        borderColor = [[NSColor separatorColor] colorWithAlphaComponent:0.6];
    } else if (_isRecording) {
        fillColor = [NSColor textBackgroundColor];
        borderColor = [NSColor controlAccentColor];
        borderWidth = 1.5;
    } else if (_hasConflict) {
        fillColor = [[NSColor systemRedColor] colorWithAlphaComponent:0.12];
        borderColor = [NSColor systemRedColor];
        borderWidth = 1.5;
    } else {
        fillColor = [NSColor textBackgroundColor];
        borderColor = [NSColor separatorColor];
    }

    [fillColor setFill];
    [bgPath fill];

    [borderColor setStroke];
    [bgPath setLineWidth:borderWidth];
    [bgPath stroke];

    NSString *displayText = nil;
    NSColor *textColor = nil;
    NSFont *font = [NSFont systemFontOfSize:12.0];

    if (_isRecording) {
        displayText = NSLocalizedString(@"ConnectionShortcutTypePrompt", nil);
        textColor = [NSColor secondaryLabelColor];
    } else if (_shortcutCharacters && [_shortcutCharacters length] > 0) {
        KeyEquivalent *ke = [[KeyEquivalent alloc] initWithCharacters:_shortcutCharacters
                                                            modifiers:_shortcutModifiers];
        displayText = [ke userString].string;
        if (!self.enabled) {
            textColor = [NSColor disabledControlTextColor];
        } else if (_hasConflict) {
            textColor = [NSColor systemRedColor];
            font = [NSFont systemFontOfSize:12.0 weight:NSFontWeightSemibold];
        } else {
            textColor = [NSColor labelColor];
        }
    } else {
        displayText = NSLocalizedString(@"ConnectionShortcutBlankPlaceholder", nil);
        textColor = self.enabled ? [NSColor placeholderTextColor] : [NSColor disabledControlTextColor];
    }

    BOOL showClear = [self showsClearButton];
    CGFloat leftPad = 6.0;
    CGFloat rightPad = showClear ? 20.0 : 6.0;
    NSRect textRect = NSMakeRect(leftPad, 0.0, MAX(0.0, NSWidth(bounds) - leftPad - rightPad), NSHeight(bounds));

    NSMutableParagraphStyle *para = [[NSMutableParagraphStyle alloc] init];
    para.alignment = NSTextAlignmentCenter;
    para.lineBreakMode = NSLineBreakByTruncatingTail;

    NSDictionary *attrs = @{
        NSFontAttributeName: font,
        NSForegroundColorAttributeName: textColor,
        NSParagraphStyleAttributeName: para
    };
    NSSize textSize = [displayText sizeWithAttributes:attrs];
    textRect.origin.y = floor((NSHeight(bounds) - textSize.height) * 0.5);
    textRect.size.height = ceil(textSize.height);
    [displayText drawInRect:textRect withAttributes:attrs];

    if (showClear) {
        NSRect clearRect = [self clearButtonRect];
        if (_hoveringClear) {
            [[[NSColor labelColor] colorWithAlphaComponent:0.14] setFill];
            [[NSBezierPath bezierPathWithOvalInRect:clearRect] fill];
        }
        NSDictionary *xAttrs = @{
            NSFontAttributeName: [NSFont systemFontOfSize:11.0 weight:NSFontWeightMedium],
            NSForegroundColorAttributeName: (_hoveringClear ? [NSColor labelColor] : [NSColor secondaryLabelColor])
        };
        NSString *xStr = @"×";
        NSSize xSz = [xStr sizeWithAttributes:xAttrs];
        NSPoint xPt = NSMakePoint(NSMidX(clearRect) - xSz.width * 0.5,
                                  NSMidY(clearRect) - xSz.height * 0.5 - 0.5);
        [xStr drawAtPoint:xPt withAttributes:xAttrs];
    }
}

#pragma mark - Tracking & Mouse

- (void)updateTrackingAreas
{
    [super updateTrackingAreas];
    if (_trackingArea) {
        [self removeTrackingArea:_trackingArea];
        _trackingArea = nil;
    }
    _trackingArea = [[NSTrackingArea alloc] initWithRect:self.bounds
                                                 options:(NSTrackingMouseMoved |
                                                          NSTrackingMouseEnteredAndExited |
                                                          NSTrackingActiveInKeyWindow |
                                                          NSTrackingInVisibleRect)
                                                   owner:self
                                                userInfo:nil];
    [self addTrackingArea:_trackingArea];
}

- (void)mouseMoved:(NSEvent *)event
{
    if (![self showsClearButton]) {
        if (_hoveringClear) {
            _hoveringClear = NO;
            [self setNeedsDisplay:YES];
        }
        return;
    }
    NSPoint pt = [self convertPoint:event.locationInWindow fromView:nil];
    BOOL inside = NSPointInRect(pt, [self clearButtonRect]);
    if (inside != _hoveringClear) {
        _hoveringClear = inside;
        [self setNeedsDisplay:YES];
    }
}

- (void)mouseExited:(NSEvent *)event
{
    if (_hoveringClear) {
        _hoveringClear = NO;
        [self setNeedsDisplay:YES];
    }
}

- (void)mouseDown:(NSEvent *)event
{
    if (!self.enabled) {
        return;
    }
    NSPoint pt = [self convertPoint:event.locationInWindow fromView:nil];
    if ([self showsClearButton] && NSPointInRect(pt, [self clearButtonRect])) {
        _hoveringClear = NO;
        [self setShortcutCharacters:nil modifiers:0];
        [self stopRecording];
        [self.delegate shortcutRecorderDidChange:self];
        return;
    }
    [self startRecording];
}

#pragma mark - Keyboard Recording

- (BOOL)handleKeyEvent:(NSEvent *)event
{
    if (!self.enabled || !_isRecording) {
        return NO;
    }

    NSString *charsIgnoring = [event charactersIgnoringModifiers];
    unichar firstChar = ([charsIgnoring length] > 0) ? [charsIgnoring characterAtIndex:0] : 0;

    if ([event keyCode] == kVK_Escape || firstChar == kEscapeCharCode) {
        [self stopRecording];
        return YES;
    }

    NSEventModifierFlags mods = [event modifierFlags] & [KeyEquivalent relevantModifierMask];
    BOOL noPrimaryMods = (mods & (NSEventModifierFlagCommand | NSEventModifierFlagControl | NSEventModifierFlagOption)) == 0;
    if (noPrimaryMods && (firstChar == kBackspaceCharCode || firstChar == 0x08 || firstChar == NSDeleteFunctionKey)) {
        [self setShortcutCharacters:nil modifiers:0];
        [self stopRecording];
        [self.delegate shortcutRecorderDidChange:self];
        return YES;
    }

    NSEventModifierFlags normMods = 0;
    NSString *normChars = [KeyEquivalent canonicalCharactersForEvent:event normalizedModifiers:&normMods];
    if ([KeyEquivalent isAcceptableShortcutCharacters:normChars modifiers:normMods]) {
        [self setShortcutCharacters:normChars modifiers:normMods];
        [self stopRecording];
        [self.delegate shortcutRecorderDidChange:self];
        return YES;
    }

    NSBeep();
    return YES;
}

- (BOOL)performKeyEquivalent:(NSEvent *)event
{
    if (_isRecording && self.window && [self.window firstResponder] == self) {
        if ([self handleKeyEvent:event]) {
            return YES;
        }
    }
    return [super performKeyEquivalent:event];
}

- (void)keyDown:(NSEvent *)event
{
    if (_isRecording) {
        [self handleKeyEvent:event];
        return;
    }

    NSString *chars = [event charactersIgnoringModifiers];
    unichar c = ([chars length] > 0) ? [chars characterAtIndex:0] : 0;
    NSEventModifierFlags mods = [event modifierFlags] & [KeyEquivalent relevantModifierMask];
    if (self.enabled && mods == 0 && (c == ' ' || c == '\r' || c == kEnterCharCode)) {
        [self startRecording];
        return;
    }
    [super keyDown:event];
}

@end
