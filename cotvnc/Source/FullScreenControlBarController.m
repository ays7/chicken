//
//  FullScreenControlBarController.m
//  Chicken of the VNC
//

#import "FullScreenControlBarController.h"
#import <QuartzCore/QuartzCore.h>
#import "PrefController.h"
#import "RFBConnectionManager.h"
#import "ServerDataManager.h"
#import "Session.h"
#import "TouchBarController.h"

static const CGFloat kBarExpandedHeight = 42.0;
static const CGFloat kBarCollapsedHeight = 28.0;
static const CGFloat kBarMinExpandedWidth = 260.0;
static const CGFloat kBarMaxExpandedWidth = 860.0;
static const CGFloat kBarVerticalExpandedWidth = 148.0;
static const CGFloat kBarVerticalMinHeight = 220.0;
static const CGFloat kBarVerticalMaxHeight = 640.0;
static const CGFloat kBarVerticalCollapsedWidth = 28.0;
static const CGFloat kBarVerticalCollapsedHeight = 58.0;
static const CGFloat kBarScreenMargin = 24.0;
static const CGFloat kBarTopBottomMargin = 8.0;
static const CGFloat kBarSideMargin = 8.0;
static const CGFloat kBarPillHeight = 30.0;
static const CGFloat kBarDragThreshold = 5.0;
static const CGFloat kBarScrollDragThreshold = 6.0;
static const NSTimeInterval kAutoCollapseDelay = 4.0;

@class FullScreenControlBarController;

#pragma mark - Helper Classes

@interface FullScreenBarPanel : NSPanel
@end

@implementation FullScreenBarPanel

- (BOOL)canBecomeKeyWindow
{
    return NO;
}

- (BOOL)canBecomeMainWindow
{
    return NO;
}

@end

@interface FullScreenBarFlippedView : NSView
@end

@implementation FullScreenBarFlippedView

- (BOOL)isFlipped
{
    return YES;
}

@end

@interface FullScreenBarDragGripView : NSView
@property (nonatomic, assign) BOOL isHorizontalDots;
@end

@implementation FullScreenBarDragGripView

- (NSView *)hitTest:(NSPoint)point
{
    return nil;
}

- (void)drawRect:(NSRect)dirtyRect
{
    [[NSColor colorWithWhite:1.0 alpha:0.35] setFill];
    NSRect bounds = self.bounds;
    CGFloat centerX = floor(NSWidth(bounds) * 0.5);
    CGFloat centerY = floor(NSHeight(bounds) * 0.5);
    if (self.isHorizontalDots) {
        for (CGFloat dx = -5.0; dx <= 5.0; dx += 5.0) {
            NSRect dotTop = NSMakeRect(centerX + dx - 1.0, centerY + 1.0, 2.0, 2.0);
            NSRect dotBottom = NSMakeRect(centerX + dx - 1.0, centerY - 3.0, 2.0, 2.0);
            [[NSBezierPath bezierPathWithOvalInRect:dotTop] fill];
            [[NSBezierPath bezierPathWithOvalInRect:dotBottom] fill];
        }
    } else {
        for (CGFloat dy = -5.0; dy <= 5.0; dy += 5.0) {
            NSRect dotLeft = NSMakeRect(centerX - 3.0, centerY + dy - 1.0, 2.0, 2.0);
            NSRect dotRight = NSMakeRect(centerX + 1.0, centerY + dy - 1.0, 2.0, 2.0);
            [[NSBezierPath bezierPathWithOvalInRect:dotLeft] fill];
            [[NSBezierPath bezierPathWithOvalInRect:dotRight] fill];
        }
    }
}

@end

@interface FullScreenBarInteractiveView : NSVisualEffectView
@property (nonatomic, weak) FullScreenControlBarController *controller;
@property (nonatomic, assign) BOOL isHovering;
@end

@interface FullScreenBarScrollView : NSScrollView
@property (nonatomic, assign) BOOL isVertical;
@end

@interface FullScreenBarActionButton : NSView
@property (nonatomic, copy) NSString *titleText;
@property (nonatomic, strong, nullable) NSImage *iconImage;
@property (nonatomic, assign) BOOL isCurrentSession;
@property (nonatomic, assign) BOOL isActiveSession;
@property (nonatomic, assign) BOOL isHighlightedState;
@property (nonatomic, assign) BOOL isCollapsedPill;
@property (nonatomic, assign) BOOL isVerticalCollapsedPill;
@property (nonatomic, assign) BOOL isCompactButton;
@property (nonatomic, assign) BOOL allowHorizontalScrollDrag;
@property (nonatomic, assign) BOOL isVerticalScrollDrag;
@property (nonatomic, assign) BOOL allowPanelDrag;
@property (nonatomic, weak) FullScreenControlBarController *controller;
@property (nonatomic, weak, nullable) NSScrollView *parentScrollView;
@property (nonatomic, copy, nullable) void (^actionHandler)(void);

- (NSSize)preferredSize;
@end

#pragma mark - Controller Private Interface

@interface FullScreenControlBarController ()
{
    __weak Session *_session;
    __weak NSWindow *_targetWindow;
    FullScreenBarPanel *_panel;
    FullScreenBarInteractiveView *_hudView;

    // Expanded view hierarchy
    NSView *_expandedContainer;
    FullScreenBarDragGripView *_dragGripView;
    FullScreenBarActionButton *_connectionsButton;
    NSView *_verticalUtilitySeparator;
    FullScreenBarScrollView *_scrollView;
    FullScreenBarFlippedView *_sessionStripView;
    FullScreenBarActionButton *_pinButton;
    FullScreenBarActionButton *_exitFullScreenButton;
    FullScreenBarActionButton *_collapseButton;

    // Collapsed view hierarchy
    FullScreenBarActionButton *_collapsedPillButton;

    // State
    BOOL _isAttached;
    BOOL _isCollapsed;
    BOOL _isDraggingPanel;
    BOOL _suppressPrefsNotification;
    NSPoint _dragStartScreenPoint;
    NSRect _dragStartFrame;
    NSTimer *_autoCollapseTimer;
}

- (void)beginPanelDragAtScreenPoint:(NSPoint)screenPoint;
- (void)continuePanelDragAtScreenPoint:(NSPoint)screenPoint;
- (void)endPanelDragAtScreenPoint:(NSPoint)screenPoint;
- (void)mouseEnteredBar;
- (void)mouseExitedBar;
- (void)expandIfCollapsed;
- (void)toggleCollapsed:(BOOL)collapsed animated:(BOOL)animated;
- (void)restartAutoCollapseTimerIfNeeded;

@end

#pragma mark - FullScreenBarInteractiveView

@interface FullScreenBarInteractiveView ()
{
    BOOL _trackingMouse;
    BOOL _didDrag;
    NSPoint _pressScreenPoint;
}
@end

@implementation FullScreenBarInteractiveView

- (BOOL)acceptsFirstMouse:(NSEvent *)event
{
    return YES;
}

- (void)updateTrackingAreas
{
    [super updateTrackingAreas];
    for (NSTrackingArea *area in [self.trackingAreas copy]) {
        [self removeTrackingArea:area];
    }
    NSTrackingArea *area = [[NSTrackingArea alloc] initWithRect:self.bounds
                                                        options:(NSTrackingMouseEnteredAndExited |
                                                                 NSTrackingActiveAlways |
                                                                 NSTrackingInVisibleRect)
                                                          owner:self
                                                       userInfo:nil];
    [self addTrackingArea:area];
}

- (void)mouseEntered:(NSEvent *)event
{
    self.isHovering = YES;
    [self.controller mouseEnteredBar];
}

- (void)mouseExited:(NSEvent *)event
{
    self.isHovering = NO;
    [self.controller mouseExitedBar];
}

- (void)mouseDown:(NSEvent *)event
{
    _trackingMouse = YES;
    _didDrag = NO;
    _pressScreenPoint = [self.window convertPointToScreen:event.locationInWindow];
}

- (void)mouseDragged:(NSEvent *)event
{
    if (!_trackingMouse) {
        return;
    }
    NSPoint screenPt = [self.window convertPointToScreen:event.locationInWindow];
    if (!_didDrag && hypot(screenPt.x - _pressScreenPoint.x, screenPt.y - _pressScreenPoint.y) >= kBarDragThreshold) {
        _didDrag = YES;
        [self.controller beginPanelDragAtScreenPoint:_pressScreenPoint];
    }
    if (_didDrag) {
        [self.controller continuePanelDragAtScreenPoint:screenPt];
    }
}

- (void)mouseUp:(NSEvent *)event
{
    if (!_trackingMouse) {
        return;
    }
    _trackingMouse = NO;
    NSPoint screenPt = [self.window convertPointToScreen:event.locationInWindow];
    if (_didDrag) {
        [self.controller endPanelDragAtScreenPoint:screenPt];
    } else {
        [self.controller expandIfCollapsed];
    }
}

@end

#pragma mark - FullScreenBarScrollView

@implementation FullScreenBarScrollView

- (BOOL)acceptsFirstMouse:(NSEvent *)event
{
    return YES;
}

- (void)scrollWheel:(NSEvent *)event
{
    NSClipView *clipView = self.contentView;
    NSView *docView = self.documentView;
    if (!clipView || !docView) {
        return;
    }

    if (self.isVertical) {
        CGFloat delta = event.scrollingDeltaY;
        if (fabs(delta) < 0.01) {
            [super scrollWheel:event];
            return;
        }
        CGFloat maxScrollY = MAX(0.0, NSHeight(docView.bounds) - NSHeight(clipView.bounds));
        NSPoint origin = clipView.bounds.origin;
        CGFloat multiplier = event.hasPreciseScrollingDeltas ? 1.0 : 12.0;
        origin.y -= delta * multiplier;
        origin.y = MAX(0.0, MIN(maxScrollY, origin.y));
        [clipView scrollToPoint:origin];
        [self reflectScrolledClipView:clipView];
        return;
    }

    CGFloat delta = event.scrollingDeltaX;
    if (fabs(delta) < 0.1) {
        delta = event.scrollingDeltaY;
    }
    if (fabs(delta) < 0.01) {
        [super scrollWheel:event];
        return;
    }

    CGFloat maxScrollX = MAX(0.0, NSWidth(docView.bounds) - NSWidth(clipView.bounds));
    NSPoint origin = clipView.bounds.origin;
    CGFloat multiplier = event.hasPreciseScrollingDeltas ? 1.0 : 12.0;
    origin.x -= delta * multiplier;
    origin.x = MAX(0.0, MIN(maxScrollX, origin.x));
    [clipView scrollToPoint:origin];
    [self reflectScrolledClipView:clipView];
}

@end

#pragma mark - FullScreenBarActionButton

@interface FullScreenBarActionButton ()
{
    BOOL _trackingPress;
    BOOL _didDrag;
    BOOL _isPressed;
    BOOL _isHovered;
    NSPoint _pressScreenPoint;
    CGFloat _initialScrollX;
    CGFloat _initialScrollY;
}
@end

@implementation FullScreenBarActionButton

- (instancetype)initWithFrame:(NSRect)frameRect
{
    self = [super initWithFrame:frameRect];
    if (self) {
        self.wantsLayer = YES;
        self.layer.cornerRadius = 8.0;
        self.layer.masksToBounds = YES;
    }
    return self;
}

- (BOOL)acceptsFirstMouse:(NSEvent *)event
{
    return YES;
}

- (BOOL)acceptsFirstResponder
{
    return NO;
}

- (void)updateTrackingAreas
{
    [super updateTrackingAreas];
    for (NSTrackingArea *area in [self.trackingAreas copy]) {
        [self removeTrackingArea:area];
    }
    NSTrackingArea *area = [[NSTrackingArea alloc] initWithRect:self.bounds
                                                        options:(NSTrackingMouseEnteredAndExited |
                                                                 NSTrackingActiveAlways |
                                                                 NSTrackingInVisibleRect)
                                                          owner:self
                                                       userInfo:nil];
    [self addTrackingArea:area];
}

- (void)mouseEntered:(NSEvent *)event
{
    _isHovered = YES;
    [self setNeedsDisplay:YES];
}

- (void)mouseExited:(NSEvent *)event
{
    _isHovered = NO;
    [self setNeedsDisplay:YES];
}

- (NSSize)preferredSize
{
    if (self.isCompactButton) {
        return NSMakeSize(30.0, kBarPillHeight);
    }

    CGFloat height = self.isCollapsedPill ? 22.0 : kBarPillHeight;
    CGFloat fontSize = self.isCollapsedPill ? 12.0 : 13.0;
    NSDictionary *attrs = @{ NSFontAttributeName: [NSFont systemFontOfSize:fontSize weight:NSFontWeightMedium] };
    NSString *text = self.titleText ?: @"";
    NSSize textSize = [text sizeWithAttributes:attrs];
    CGFloat maxTextWidth = self.isCollapsedPill ? 180.0 : 190.0;
    CGFloat clampedTextW = MIN(ceil(textSize.width), maxTextWidth);
    CGFloat iconW = self.iconImage ? 18.0 : 0.0;
    CGFloat hPad = self.isCollapsedPill ? 18.0 : 22.0;
    CGFloat width = MAX(self.isCollapsedPill ? 96.0 : 72.0, clampedTextW + iconW + hPad);
    return NSMakeSize(width, height);
}

- (void)drawRect:(NSRect)dirtyRect
{
    NSRect bounds = self.bounds;
    CGFloat radius = self.isCollapsedPill ? 11.0 : 8.0;
    NSBezierPath *path = [NSBezierPath bezierPathWithRoundedRect:NSInsetRect(bounds, 0.5, 0.5) xRadius:radius yRadius:radius];

    NSColor *fillColor = [NSColor clearColor];
    NSColor *strokeColor = nil;

    if (self.isCollapsedPill) {
        if (_isPressed) {
            fillColor = [NSColor colorWithWhite:1.0 alpha:0.20];
        } else if (_isHovered) {
            fillColor = [NSColor colorWithWhite:1.0 alpha:0.10];
        }
    } else if (self.isCurrentSession) {
        fillColor = [NSColor colorWithWhite:1.0 alpha:(_isPressed ? 0.30 : 0.24)];
        strokeColor = [NSColor colorWithWhite:1.0 alpha:0.42];
    } else if (self.isActiveSession) {
        fillColor = [NSColor colorWithWhite:1.0 alpha:(_isPressed ? 0.24 : (_isHovered ? 0.18 : 0.12))];
        strokeColor = [NSColor colorWithWhite:1.0 alpha:0.16];
    } else if (self.isHighlightedState) {
        fillColor = [NSColor colorWithRed:0.20 green:0.55 blue:1.0 alpha:(_isPressed ? 0.45 : 0.32)];
        strokeColor = [NSColor colorWithRed:0.45 green:0.72 blue:1.0 alpha:0.55];
    } else if (self.isCompactButton) {
        fillColor = [NSColor colorWithWhite:1.0 alpha:(_isPressed ? 0.22 : (_isHovered ? 0.15 : 0.08))];
    } else {
        fillColor = [NSColor colorWithWhite:1.0 alpha:(_isPressed ? 0.18 : (_isHovered ? 0.12 : 0.07))];
    }

    [fillColor setFill];
    [path fill];

    if (strokeColor) {
        [strokeColor setStroke];
        path.lineWidth = 1.0;
        [path stroke];
    }

    if (self.iconImage && (!self.titleText || [self.titleText length] == 0)) {
        NSImage *srcImage = self.iconImage;
        NSSize srcSize = srcImage.size;
        NSSize imgSize = NSMakeSize(15.0, 15.0);
        if (srcSize.width > 0.0 && srcSize.height > 0.0) {
            CGFloat maxDim = 16.0;
            CGFloat scale = MIN(maxDim / srcSize.width, maxDim / srcSize.height);
            imgSize = NSMakeSize(MAX(1.0, floor(srcSize.width * scale)),
                                 MAX(1.0, floor(srcSize.height * scale)));
        }
        NSRect imgRect = NSMakeRect(floor((NSWidth(bounds) - imgSize.width) * 0.5),
                                    floor((NSHeight(bounds) - imgSize.height) * 0.5),
                                    imgSize.width,
                                    imgSize.height);
        NSImage *whiteIcon = [NSImage imageWithSize:imgSize flipped:NO drawingHandler:^BOOL(NSRect dstRect) {
            [srcImage drawInRect:dstRect fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1.0];
            [[NSColor colorWithWhite:1.0 alpha:0.95] setFill];
            NSRectFillUsingOperation(dstRect, NSCompositingOperationSourceIn);
            return YES;
        }];
        [whiteIcon drawInRect:imgRect fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1.0];
        return;
    }

    if (self.isVerticalCollapsedPill) {
        NSMutableParagraphStyle *vPara = [[NSMutableParagraphStyle alloc] init];
        vPara.alignment = NSTextAlignmentCenter;

        NSDictionary *dotAttrs = @{
            NSFontAttributeName: [NSFont systemFontOfSize:11.0],
            NSParagraphStyleAttributeName: vPara
        };
        NSDictionary *chevAttrs = @{
            NSFontAttributeName: [NSFont systemFontOfSize:12.0 weight:NSFontWeightSemibold],
            NSForegroundColorAttributeName: [NSColor colorWithWhite:1.0 alpha:0.95],
            NSParagraphStyleAttributeName: vPara
        };

        NSString *dot = @"🟢";
        NSSize dotSize = [dot sizeWithAttributes:dotAttrs];
        NSRect dotRect = NSMakeRect(0.0, floor(NSHeight(bounds) * 0.5 + 1.0), NSWidth(bounds), ceil(dotSize.height));
        [dot drawInRect:dotRect withAttributes:dotAttrs];

        NSString *chev = self.titleText ?: @"▸";
        NSSize chevSize = [chev sizeWithAttributes:chevAttrs];
        NSRect chevRect = NSMakeRect(0.0, floor(NSHeight(bounds) * 0.5 - chevSize.height - 1.0), NSWidth(bounds), ceil(chevSize.height));
        [chev drawInRect:chevRect withAttributes:chevAttrs];
        return;
    }

    CGFloat fontSize = self.isCollapsedPill ? 12.0 : 13.0;
    NSMutableParagraphStyle *para = [[NSMutableParagraphStyle alloc] init];
    para.lineBreakMode = NSLineBreakByTruncatingTail;
    para.alignment = NSTextAlignmentCenter;

    NSDictionary *attrs = @{
        NSFontAttributeName: [NSFont systemFontOfSize:fontSize weight:(self.isCurrentSession ? NSFontWeightSemibold : NSFontWeightMedium)],
        NSForegroundColorAttributeName: [NSColor colorWithWhite:1.0 alpha:(self.isActiveSession || self.isCollapsedPill ? 0.96 : 0.85)],
        NSParagraphStyleAttributeName: para
    };

    NSString *text = self.titleText ?: @"";
    NSRect textRect = NSInsetRect(bounds, 9.0, 0.0);
    NSSize textSize = [text sizeWithAttributes:attrs];
    textRect.origin.y = floor((NSHeight(bounds) - textSize.height) * 0.5);
    textRect.size.height = ceil(textSize.height);
    [text drawInRect:textRect withAttributes:attrs];
}

- (void)mouseDown:(NSEvent *)event
{
    _trackingPress = YES;
    _didDrag = NO;
    _isPressed = YES;
    _pressScreenPoint = [self.window convertPointToScreen:event.locationInWindow];
    if (self.parentScrollView) {
        _initialScrollX = self.parentScrollView.contentView.bounds.origin.x;
        _initialScrollY = self.parentScrollView.contentView.bounds.origin.y;
    }
    [self setNeedsDisplay:YES];
}

- (void)mouseDragged:(NSEvent *)event
{
    if (!_trackingPress) {
        return;
    }
    NSPoint screenPt = [self.window convertPointToScreen:event.locationInWindow];
    CGFloat dx = screenPt.x - _pressScreenPoint.x;
    CGFloat dy = screenPt.y - _pressScreenPoint.y;

    if (self.allowPanelDrag) {
        if (!_didDrag && hypot(dx, dy) >= kBarDragThreshold) {
            _didDrag = YES;
            _isPressed = NO;
            [self setNeedsDisplay:YES];
            [self.controller beginPanelDragAtScreenPoint:_pressScreenPoint];
        }
        if (_didDrag) {
            [self.controller continuePanelDragAtScreenPoint:screenPt];
        }
        return;
    }

    if (self.allowHorizontalScrollDrag && self.parentScrollView) {
        CGFloat primaryDelta = self.isVerticalScrollDrag ? dy : dx;
        if (!_didDrag && fabs(primaryDelta) >= kBarScrollDragThreshold) {
            _didDrag = YES;
            _isPressed = NO;
            [self setNeedsDisplay:YES];
        }
        if (_didDrag) {
            NSClipView *clipView = self.parentScrollView.contentView;
            NSView *docView = self.parentScrollView.documentView;
            if (clipView && docView) {
                if (self.isVerticalScrollDrag) {
                    CGFloat maxScrollY = MAX(0.0, NSHeight(docView.bounds) - NSHeight(clipView.bounds));
                    CGFloat targetY = MAX(0.0, MIN(maxScrollY, _initialScrollY + dy));
                    [clipView scrollToPoint:NSMakePoint(0.0, targetY)];
                } else {
                    CGFloat maxScrollX = MAX(0.0, NSWidth(docView.bounds) - NSWidth(clipView.bounds));
                    CGFloat targetX = MAX(0.0, MIN(maxScrollX, _initialScrollX - dx));
                    [clipView scrollToPoint:NSMakePoint(targetX, 0.0)];
                }
                [self.parentScrollView reflectScrolledClipView:clipView];
            }
        }
    }
}

- (void)mouseUp:(NSEvent *)event
{
    if (!_trackingPress) {
        return;
    }
    _trackingPress = NO;
    _isPressed = NO;
    [self setNeedsDisplay:YES];

    NSPoint screenPt = [self.window convertPointToScreen:event.locationInWindow];
    if (self.allowPanelDrag && _didDrag) {
        [self.controller endPanelDragAtScreenPoint:screenPt];
        return;
    }

    if (!_didDrag) {
        NSPoint localPt = [self convertPoint:event.locationInWindow fromView:nil];
        if (NSPointInRect(localPt, self.bounds) && self.actionHandler) {
            self.actionHandler();
            [self.controller restartAutoCollapseTimerIfNeeded];
        }
    }
}

@end

#pragma mark - FullScreenControlBarController

@implementation FullScreenControlBarController

- (instancetype)initWithSession:(Session *)session
{
    return [self initWithSession:session targetWindow:nil];
}

- (instancetype)initWithSession:(Session *)session targetWindow:(NSWindow *)targetWindow
{
    self = [super init];
    if (self) {
        _session = session;
        _targetWindow = targetWindow;
        _isCollapsed = NO;

        NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
        [nc addObserver:self selector:@selector(handleDataChanged:) name:cotvncTouchBarNeedsUpdateNotification object:nil];
        [nc addObserver:self selector:@selector(handleDataChanged:) name:ServerListChangeMsg object:nil];
        [nc addObserver:self selector:@selector(handlePrefsChanged:) name:cotvncFullScreenBarPrefsDidChangeNotification object:nil];
        [nc addObserver:self selector:@selector(handleScreenParamsChanged:) name:NSApplicationDidChangeScreenParametersNotification object:nil];
        [nc addObserver:self selector:@selector(handleWindowChangedKey:) name:NSWindowDidBecomeKeyNotification object:nil];
        [nc addObserver:self selector:@selector(handleAppActivationChanged:) name:NSApplicationDidBecomeActiveNotification object:nil];
        [nc addObserver:self selector:@selector(handleAppActivationChanged:) name:NSApplicationDidResignActiveNotification object:nil];
    }
    return self;
}

- (void)dealloc
{
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [self invalidateAutoCollapseTimer];
    [self tearDownPanel];
}

#pragma mark - Visibility Helpers

- (BOOL)isCompanionBar
{
    NSWindow *primaryWin = [_session window];
    return (_targetWindow != nil && _targetWindow != primaryWin);
}

- (NSString *)screenStorageKeyForScreen:(NSScreen *)screen
{
    if (!screen) {
        return @"default";
    }
    NSNumber *screenNumber = screen.deviceDescription[@"NSScreenNumber"];
    if (screenNumber && [screenNumber unsignedIntValue] != 0) {
        return [NSString stringWithFormat:@"display_%u", [screenNumber unsignedIntValue]];
    }
    NSString *name = screen.localizedName ?: @"screen";
    NSSize sz = screen.frame.size;
    return [NSString stringWithFormat:@"%@_%dx%d", name, (int)sz.width, (int)sz.height];
}

- (BOOL)shouldBeVisibleOnScreen
{
    if (![[PrefController sharedController] showFullScreenControlBar]) {
        return NO;
    }
    Session *sess = _session;
    NSWindow *primaryWin = [sess window];
    if (!sess || !primaryWin || (([primaryWin styleMask] & NSWindowStyleMaskFullScreen) == 0)) {
        return NO;
    }
    BOOL primaryVisible = (([primaryWin occlusionState] & NSWindowOcclusionStateVisible) != 0) || [primaryWin isKeyWindow];
    if ([self isCompanionBar]) {
        NSWindow *compWin = _targetWindow;
        return [NSApp isActive] && [sess isInMultiMonitorFullScreen] && compWin != nil && [compWin isVisible] && primaryVisible;
    }
    return primaryVisible;
}

#pragma mark - Public Lifecycle

- (void)attachToFullScreenWindow
{
    Session *sess = _session;
    NSWindow *parentWin = [sess window];
    if (!parentWin) {
        return;
    }

    if (![[PrefController sharedController] showFullScreenControlBar]) {
        [self detachFromWindow];
        return;
    }

    [self buildPanelIfNeeded];
    _isAttached = YES;
    _isCollapsed = NO;
    [self reloadItems];
    [self updateSubtreeVisibility];
    [self applyLayoutFrameAnimated:NO];

    _panel.level = NSMainMenuWindowLevel + 2;
    if ([self shouldBeVisibleOnScreen]) {
        [_panel orderFrontRegardless];
        [self restartAutoCollapseTimerIfNeeded];
    } else {
        [_panel orderOut:nil];
    }

    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf || !strongSelf->_isAttached || !strongSelf->_panel) {
            return;
        }
        if ([strongSelf shouldBeVisibleOnScreen]) {
            strongSelf->_panel.level = NSMainMenuWindowLevel + 2;
            [strongSelf applyLayoutFrameAnimated:NO];
            [strongSelf->_panel orderFrontRegardless];
            [strongSelf restartAutoCollapseTimerIfNeeded];
        } else {
            [strongSelf->_panel orderOut:nil];
        }
    });
}

- (void)syncVisibility
{
    if (![[PrefController sharedController] showFullScreenControlBar]) {
        [self detachFromWindow];
        return;
    }

    Session *sess = _session;
    NSWindow *primaryWin = [sess window];
    if (!primaryWin || (([primaryWin styleMask] & NSWindowStyleMaskFullScreen) == 0)) {
        [self detachFromWindow];
        return;
    }

    if ([self shouldBeVisibleOnScreen]) {
        if (!_isAttached) {
            [self attachToFullScreenWindow];
            return;
        }
        [self reloadItems];
        _panel.level = NSMainMenuWindowLevel + 2;
        [self applyLayoutFrameAnimated:NO];
        [_panel orderFrontRegardless];
        [self restartAutoCollapseTimerIfNeeded];
    } else if (_isAttached) {
        [self hideTemporarily];
    }
}

- (void)hideTemporarily
{
    [self invalidateAutoCollapseTimer];
    if (_panel) {
        [_panel orderOut:nil];
    }
}

- (void)detachFromWindow
{
    _isAttached = NO;
    [self invalidateAutoCollapseTimer];
    [self tearDownPanel];
}

- (void)repositionIfNeeded
{
    if (!_isAttached || !_panel || _isDraggingPanel) {
        return;
    }
    [self applyLayoutFrameAnimated:NO];
}

#pragma mark - Panel Construction

- (NSImage *)symbolNamed:(NSString *)symbolName fallback:(NSString *)fallbackName accessibility:(NSString *)desc
{
    if (@available(macOS 11.0, *)) {
        NSImage *img = [NSImage imageWithSystemSymbolName:symbolName accessibilityDescription:desc];
        if (img) {
            return img;
        }
    }
    return fallbackName ? [NSImage imageNamed:fallbackName] : nil;
}

- (void)buildPanelIfNeeded
{
    if (_panel) {
        return;
    }

    NSRect initRect = NSMakeRect(0, 0, 520.0, kBarExpandedHeight);
    _panel = [[FullScreenBarPanel alloc] initWithContentRect:initRect
                                                   styleMask:(NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel)
                                                     backing:NSBackingStoreBuffered
                                                       defer:NO];
    _panel.becomesKeyOnlyIfNeeded = YES;
    _panel.opaque = NO;
    _panel.backgroundColor = [NSColor clearColor];
    _panel.hasShadow = YES;
    _panel.hidesOnDeactivate = [self isCompanionBar];
    _panel.level = NSMainMenuWindowLevel + 2;
    _panel.collectionBehavior = NSWindowCollectionBehaviorFullScreenAuxiliary |
                                NSWindowCollectionBehaviorCanJoinAllSpaces |
                                NSWindowCollectionBehaviorStationary |
                                NSWindowCollectionBehaviorIgnoresCycle;
    _panel.releasedWhenClosed = NO;

    _hudView = [[FullScreenBarInteractiveView alloc] initWithFrame:initRect];
    _hudView.controller = self;
    _hudView.material = NSVisualEffectMaterialHUDWindow;
    _hudView.blendingMode = NSVisualEffectBlendingModeBehindWindow;
    _hudView.state = NSVisualEffectStateActive;
    _hudView.appearance = [NSAppearance appearanceNamed:NSAppearanceNameVibrantDark];
    _hudView.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    _hudView.wantsLayer = YES;
    _hudView.layer.cornerRadius = 12.0;
    _hudView.layer.masksToBounds = YES;
    _hudView.layer.borderWidth = 1.0;
    _hudView.layer.borderColor = [[NSColor colorWithWhite:1.0 alpha:0.18] CGColor];
    [_panel setContentView:_hudView];

    // Expanded container
    _expandedContainer = [[NSView alloc] initWithFrame:initRect];
    _expandedContainer.translatesAutoresizingMaskIntoConstraints = NO;
    [_hudView addSubview:_expandedContainer];
    [NSLayoutConstraint activateConstraints:@[
        [_expandedContainer.leadingAnchor constraintEqualToAnchor:_hudView.leadingAnchor],
        [_expandedContainer.trailingAnchor constraintEqualToAnchor:_hudView.trailingAnchor],
        [_expandedContainer.topAnchor constraintEqualToAnchor:_hudView.topAnchor],
        [_expandedContainer.bottomAnchor constraintEqualToAnchor:_hudView.bottomAnchor],
    ]];

    _dragGripView = [[FullScreenBarDragGripView alloc] initWithFrame:NSMakeRect(4, 6, 10, kBarPillHeight)];
    [_expandedContainer addSubview:_dragGripView];

    __weak typeof(self) weakSelf = self;

    _connectionsButton = [[FullScreenBarActionButton alloc] initWithFrame:NSMakeRect(0, 0, 30, kBarPillHeight)];
    _connectionsButton.isCompactButton = YES;
    _connectionsButton.controller = self;
    _connectionsButton.iconImage = [self symbolNamed:@"network" fallback:NSImageNameNetwork accessibility:@"Connections"];
    _connectionsButton.toolTip = NSLocalizedString(@"OpenConnectionsWindow", @"Open Connections window");
    _connectionsButton.actionHandler = ^{
        [[RFBConnectionManager sharedManager] showConnectionDialog:nil];
        [NSApp activateIgnoringOtherApps:YES];
    };
    [_expandedContainer addSubview:_connectionsButton];

    _scrollView = [[FullScreenBarScrollView alloc] initWithFrame:NSMakeRect(0, 0, 200, kBarPillHeight)];
    _scrollView.drawsBackground = NO;
    _scrollView.borderType = NSNoBorder;
    _scrollView.hasHorizontalScroller = NO;
    _scrollView.hasVerticalScroller = NO;
    _scrollView.autohidesScrollers = YES;

    _sessionStripView = [[FullScreenBarFlippedView alloc] initWithFrame:NSMakeRect(0, 0, 200, kBarPillHeight)];
    _scrollView.documentView = _sessionStripView;
    [_expandedContainer addSubview:_scrollView];

    _verticalUtilitySeparator = [[NSView alloc] initWithFrame:NSMakeRect(10, 0, 128, 1)];
    _verticalUtilitySeparator.wantsLayer = YES;
    _verticalUtilitySeparator.layer.backgroundColor = [[NSColor colorWithWhite:1.0 alpha:0.18] CGColor];
    _verticalUtilitySeparator.hidden = YES;
    [_expandedContainer addSubview:_verticalUtilitySeparator];

    _pinButton = [[FullScreenBarActionButton alloc] initWithFrame:NSMakeRect(0, 0, 30, kBarPillHeight)];
    _pinButton.isCompactButton = YES;
    _pinButton.controller = self;
    _pinButton.toolTip = NSLocalizedString(@"PinSessionBar", @"Keep session bar expanded");
    _pinButton.actionHandler = ^{
        PrefController *prefs = [PrefController sharedController];
        [prefs setAutoCollapseFullScreenControlBar:![prefs autoCollapseFullScreenControlBar]];
    };
    [_expandedContainer addSubview:_pinButton];

    _exitFullScreenButton = [[FullScreenBarActionButton alloc] initWithFrame:NSMakeRect(0, 0, 30, kBarPillHeight)];
    _exitFullScreenButton.isCompactButton = YES;
    _exitFullScreenButton.controller = self;
    _exitFullScreenButton.iconImage = [self symbolNamed:@"arrow.down.right.and.arrow.up.left"
                                               fallback:NSImageNameExitFullScreenTemplate
                                          accessibility:@"Exit Full Screen"];
    _exitFullScreenButton.toolTip = NSLocalizedString(@"ExitFullScreen", @"Exit Full Screen");
    _exitFullScreenButton.actionHandler = ^{
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf) return;
        NSWindow *win = [strongSelf->_session window];
        if (win) {
            [NSApp activateIgnoringOtherApps:YES];
            [win toggleFullScreen:nil];
        }
    };
    [_expandedContainer addSubview:_exitFullScreenButton];

    _collapseButton = [[FullScreenBarActionButton alloc] initWithFrame:NSMakeRect(0, 0, 30, kBarPillHeight)];
    _collapseButton.isCompactButton = YES;
    _collapseButton.controller = self;
    _collapseButton.toolTip = NSLocalizedString(@"CollapseSessionBar", @"Collapse session bar");
    _collapseButton.actionHandler = ^{
        [weakSelf toggleCollapsed:YES animated:YES];
    };
    [_expandedContainer addSubview:_collapseButton];

    // Collapsed pill button
    _collapsedPillButton = [[FullScreenBarActionButton alloc] initWithFrame:NSMakeRect(4, 3, 140, 22)];
    _collapsedPillButton.isCollapsedPill = YES;
    _collapsedPillButton.allowPanelDrag = YES;
    _collapsedPillButton.controller = self;
    _collapsedPillButton.translatesAutoresizingMaskIntoConstraints = NO;
    _collapsedPillButton.actionHandler = ^{
        [weakSelf toggleCollapsed:NO animated:YES];
    };
    [_hudView addSubview:_collapsedPillButton];
    [NSLayoutConstraint activateConstraints:@[
        [_collapsedPillButton.leadingAnchor constraintEqualToAnchor:_hudView.leadingAnchor constant:4.0],
        [_collapsedPillButton.trailingAnchor constraintEqualToAnchor:_hudView.trailingAnchor constant:-4.0],
        [_collapsedPillButton.topAnchor constraintEqualToAnchor:_hudView.topAnchor constant:3.0],
        [_collapsedPillButton.bottomAnchor constraintEqualToAnchor:_hudView.bottomAnchor constant:-3.0],
    ]];

    [self syncUtilityButtonStates];
}

- (void)tearDownPanel
{
    if (_panel) {
        [_panel orderOut:nil];
        [_panel close];
        _panel = nil;
        _hudView = nil;
        _expandedContainer = nil;
        _dragGripView = nil;
        _connectionsButton = nil;
        _verticalUtilitySeparator = nil;
        _scrollView = nil;
        _sessionStripView = nil;
        _pinButton = nil;
        _exitFullScreenButton = nil;
        _collapseButton = nil;
        _collapsedPillButton = nil;
    }
}

#pragma mark - Data & Items

- (FullScreenControlBarEdge)currentEdge
{
    NSString *screenKey = [self screenStorageKeyForScreen:[self targetScreen]];
    return [[PrefController sharedController] fullScreenControlBarEdgeForScreenKey:screenKey];
}

- (BOOL)isVerticalEdge
{
    FullScreenControlBarEdge edge = [self currentEdge];
    return (edge == FullScreenControlBarEdgeLeft || edge == FullScreenControlBarEdgeRight);
}

- (void)syncUtilityButtonStates
{
    if (!_panel) {
        return;
    }
    BOOL autoCollapse = [[PrefController sharedController] autoCollapseFullScreenControlBar];
    BOOL isPinned = !autoCollapse;
    _pinButton.isHighlightedState = isPinned;
    _pinButton.iconImage = [self symbolNamed:(isPinned ? @"pin.fill" : @"pin")
                                    fallback:NSImageNameLockUnlockedTemplate
                               accessibility:NSLocalizedString(@"PinSessionBar", @"Keep session bar expanded")];
    [_pinButton setNeedsDisplay:YES];

    FullScreenControlBarEdge edge = [self currentEdge];
    BOOL isVertical = (edge == FullScreenControlBarEdgeLeft || edge == FullScreenControlBarEdgeRight);
    NSString *collapseSymbol = @"chevron.up";
    NSString *pillChevron = @"▾";
    if (edge == FullScreenControlBarEdgeBottom) {
        collapseSymbol = @"chevron.down";
        pillChevron = @"▴";
    } else if (edge == FullScreenControlBarEdgeLeft) {
        collapseSymbol = @"chevron.left";
        pillChevron = @"▸";
    } else if (edge == FullScreenControlBarEdgeRight) {
        collapseSymbol = @"chevron.right";
        pillChevron = @"◂";
    }

    _collapseButton.iconImage = [self symbolNamed:collapseSymbol
                                         fallback:nil
                                    accessibility:NSLocalizedString(@"CollapseSessionBar", @"Collapse session bar")];
    [_collapseButton setNeedsDisplay:YES];

    NSString *currentTitle = [_session switcherDisplayTitle];
    if (!currentTitle || [currentTitle length] == 0) {
        currentTitle = NSLocalizedString(@"SessionBarFallbackTitle", @"Session");
    }
    _collapsedPillButton.isVerticalCollapsedPill = isVertical;
    if (isVertical) {
        _collapsedPillButton.titleText = pillChevron;
        _collapsedPillButton.toolTip = currentTitle;
    } else {
        _collapsedPillButton.titleText = [NSString stringWithFormat:@"🟢 %@  %@", currentTitle, pillChevron];
        _collapsedPillButton.toolTip = nil;
    }
    [_collapsedPillButton setNeedsDisplay:YES];
}

- (nullable FullScreenBarActionButton *)rebuildStripItems
{
    if (!_panel || !_sessionStripView) {
        return nil;
    }

    for (NSView *sub in [_sessionStripView.subviews copy]) {
        [sub removeFromSuperview];
    }

    BOOL vertical = [self isVerticalEdge];
    _scrollView.isVertical = vertical;

    RFBConnectionManager *mgr = [RFBConnectionManager sharedManager];
    NSArray<Session *> *allSessions = [mgr sessions];
    NSMutableSet<NSString *> *activeProfileNames = [NSMutableSet set];
    NSMutableArray<Session *> *connectedSessions = [NSMutableArray array];

    for (Session *sess in allSessions) {
        if ([sess isConnected]) {
            [connectedSessions addObject:sess];
            NSString *pName = [sess serverProfileName];
            if (pName && [pName length] > 0) {
                [activeProfileNames addObject:pName];
            }
        }
    }

    const CGFloat itemSpacing = 6.0;
    const CGFloat verticalPillWidth = kBarVerticalExpandedWidth - 16.0;
    CGFloat pos = 0.0;
    FullScreenBarActionButton *currentBtn = nil;

    for (Session *sess in connectedSessions) {
        NSString *label = [sess switcherDisplayTitle];
        if (!label || [label length] == 0) {
            label = @"Session";
        }
        FullScreenBarActionButton *btn = [[FullScreenBarActionButton alloc] initWithFrame:NSMakeRect(0, 0, 120, kBarPillHeight)];
        btn.titleText = [NSString stringWithFormat:@"🟢 %@", label];
        btn.isActiveSession = YES;
        btn.isCurrentSession = (sess == _session);
        btn.allowHorizontalScrollDrag = YES;
        btn.isVerticalScrollDrag = vertical;
        btn.parentScrollView = _scrollView;
        btn.controller = self;
        if (vertical) {
            btn.frame = NSMakeRect(0.0, pos, verticalPillWidth, kBarPillHeight);
            pos += kBarPillHeight + itemSpacing;
        } else {
            NSSize sz = [btn preferredSize];
            CGFloat y = floor((kBarPillHeight - sz.height) * 0.5);
            btn.frame = NSMakeRect(pos, y, sz.width, sz.height);
            pos += sz.width + itemSpacing;
        }

        __weak Session *weakTarget = sess;
        btn.actionHandler = ^{
            Session *target = weakTarget;
            if (target) {
                [[RFBConnectionManager sharedManager] activateSession:target];
            }
        };
        [_sessionStripView addSubview:btn];
        if (sess == _session) {
            currentBtn = btn;
        }
    }

    NSArray<NSString *> *savedNames = [[ServerDataManager sharedInstance] sortedServerNames];
    NSMutableArray<NSString *> *disconnectedSaved = [NSMutableArray array];
    for (NSString *name in savedNames) {
        if (![activeProfileNames containsObject:name]) {
            [disconnectedSaved addObject:name];
        }
    }

    if ([connectedSessions count] > 0 && [disconnectedSaved count] > 0) {
        NSView *divider;
        if (vertical) {
            divider = [[NSView alloc] initWithFrame:NSMakeRect(6.0, pos, verticalPillWidth - 12.0, 1.0)];
            pos += 1.0 + itemSpacing;
        } else {
            CGFloat divY = floor((kBarPillHeight - 20.0) * 0.5);
            divider = [[NSView alloc] initWithFrame:NSMakeRect(pos, divY, 1.0, 20.0)];
            pos += 1.0 + itemSpacing;
        }
        divider.wantsLayer = YES;
        divider.layer.backgroundColor = [[NSColor colorWithWhite:1.0 alpha:0.20] CGColor];
        [_sessionStripView addSubview:divider];
    }

    for (NSString *serverName in disconnectedSaved) {
        FullScreenBarActionButton *btn = [[FullScreenBarActionButton alloc] initWithFrame:NSMakeRect(0, 0, 120, kBarPillHeight)];
        btn.titleText = [NSString stringWithFormat:@"⚡️ %@", serverName];
        btn.isActiveSession = NO;
        btn.allowHorizontalScrollDrag = YES;
        btn.isVerticalScrollDrag = vertical;
        btn.parentScrollView = _scrollView;
        btn.controller = self;
        if (vertical) {
            btn.frame = NSMakeRect(0.0, pos, verticalPillWidth, kBarPillHeight);
            pos += kBarPillHeight + itemSpacing;
        } else {
            NSSize sz = [btn preferredSize];
            CGFloat y = floor((kBarPillHeight - sz.height) * 0.5);
            btn.frame = NSMakeRect(pos, y, sz.width, sz.height);
            pos += sz.width + itemSpacing;
        }

        NSString *targetName = [serverName copy];
        btn.actionHandler = ^{
            [[RFBConnectionManager sharedManager] connectToSavedServerByName:targetName];
        };
        [_sessionStripView addSubview:btn];
    }

    CGFloat totalSpan = (pos > itemSpacing) ? (pos - itemSpacing) : 1.0;
    if (vertical) {
        [_sessionStripView setFrame:NSMakeRect(0.0, 0.0, verticalPillWidth, totalSpan)];
    } else {
        [_sessionStripView setFrame:NSMakeRect(0.0, 0.0, totalSpan, kBarPillHeight)];
    }
    return currentBtn;
}

- (void)reloadItems
{
    if (!_panel || !_sessionStripView) {
        return;
    }

    FullScreenBarActionButton *currentBtn = [self rebuildStripItems];
    [self syncUtilityButtonStates];
    [self applyLayoutFrameAnimated:NO];

    if (currentBtn && _scrollView) {
        [_sessionStripView scrollRectToVisible:currentBtn.frame];
    }
}

#pragma mark - Layout & Positioning

- (NSScreen *)targetScreen
{
    NSWindow *targetWin = _targetWindow;
    if (targetWin && [targetWin screen]) {
        return [targetWin screen];
    }
    NSWindow *parentWin = [_session window];
    if (parentWin && [parentWin screen]) {
        return [parentWin screen];
    }
    return [NSScreen mainScreen];
}

- (NSSize)desiredBarSizeForScreen:(NSScreen *)screen
{
    BOOL vertical = [self isVerticalEdge];

    if (_isCollapsed) {
        if (vertical) {
            return NSMakeSize(kBarVerticalCollapsedWidth, kBarVerticalCollapsedHeight);
        }
        NSSize pillSize = [_collapsedPillButton preferredSize];
        CGFloat w = MAX(110.0, MIN(240.0, pillSize.width + 8.0));
        return NSMakeSize(w, kBarCollapsedHeight);
    }

    if (vertical) {
        CGFloat screenH = screen ? NSHeight(screen.frame) : 900.0;
        CGFloat topInset = 0.0;
        if (@available(macOS 12.0, *)) {
            if (screen) {
                topInset = screen.safeAreaInsets.top;
            }
        }
        CGFloat maxAllowedH = MAX(kBarVerticalMinHeight, MIN(screenH - topInset - (kBarScreenMargin * 2.0), kBarVerticalMaxHeight));
        CGFloat stripH = NSHeight(_sessionStripView.frame);
        // Top grip/pad (16) + utility row (28) + separator/padding (14) + bottom pad (8) = 66
        CGFloat chromeH = 66.0;
        CGFloat idealH = chromeH + stripH;
        CGFloat finalH = MAX(kBarVerticalMinHeight, MIN(maxAllowedH, idealH));
        return NSMakeSize(kBarVerticalExpandedWidth, finalH);
    }

    CGFloat screenW = screen ? NSWidth(screen.frame) : 1440.0;
    CGFloat maxAllowedW = MAX(kBarMinExpandedWidth, MIN(screenW - (kBarScreenMargin * 2.0), kBarMaxExpandedWidth));

    CGFloat stackW = NSWidth(_sessionStripView.frame);
    // Left grip/pad (16) + conn (30) + gap (8) + scroll + gap (8) + 3 utility btns (30*3 + 6*2) + right pad (10)
    CGFloat chromeW = 16.0 + 30.0 + 8.0 + 8.0 + 102.0 + 10.0;
    CGFloat idealW = chromeW + stackW;
    CGFloat finalW = MAX(kBarMinExpandedWidth, MIN(maxAllowedW, idealW));
    return NSMakeSize(finalW, kBarExpandedHeight);
}

- (void)layoutExpandedSubviewsForSize:(NSSize)barSize
{
    if (!_expandedContainer) {
        return;
    }

    if ([self isVerticalEdge]) {
        _dragGripView.isHorizontalDots = YES;
        _dragGripView.frame = NSMakeRect(floor((barSize.width - 30.0) * 0.5), barSize.height - 14.0, 30.0, 10.0);
        [_dragGripView setNeedsDisplay:YES];

        CGFloat btnSize = 28.0;
        CGFloat btnSpacing = 6.0;
        CGFloat rowY = barSize.height - 16.0 - btnSize;
        CGFloat startX = floor((barSize.width - (btnSize * 4.0 + btnSpacing * 3.0)) * 0.5);
        _connectionsButton.frame = NSMakeRect(startX, rowY, btnSize, btnSize);
        _pinButton.frame = NSMakeRect(startX + (btnSize + btnSpacing) * 1.0, rowY, btnSize, btnSize);
        _exitFullScreenButton.frame = NSMakeRect(startX + (btnSize + btnSpacing) * 2.0, rowY, btnSize, btnSize);
        _collapseButton.frame = NSMakeRect(startX + (btnSize + btnSpacing) * 3.0, rowY, btnSize, btnSize);

        _verticalUtilitySeparator.hidden = NO;
        _verticalUtilitySeparator.frame = NSMakeRect(10.0, rowY - 7.0, barSize.width - 20.0, 1.0);

        CGFloat scrollH = MAX(40.0, (rowY - 14.0) - 8.0);
        _scrollView.frame = NSMakeRect(8.0, 8.0, barSize.width - 16.0, scrollH);
        return;
    }

    _verticalUtilitySeparator.hidden = YES;
    _dragGripView.isHorizontalDots = NO;
    CGFloat y = floor((kBarExpandedHeight - kBarPillHeight) * 0.5);
    _dragGripView.frame = NSMakeRect(4.0, y, 10.0, kBarPillHeight);
    [_dragGripView setNeedsDisplay:YES];

    CGFloat leftX = 16.0;
    _connectionsButton.frame = NSMakeRect(leftX, y, 30.0, kBarPillHeight);

    CGFloat rightEdge = barSize.width - 10.0;
    _collapseButton.frame = NSMakeRect(rightEdge - 30.0, y, 30.0, kBarPillHeight);
    _exitFullScreenButton.frame = NSMakeRect(NSMinX(_collapseButton.frame) - 6.0 - 30.0, y, 30.0, kBarPillHeight);
    _pinButton.frame = NSMakeRect(NSMinX(_exitFullScreenButton.frame) - 6.0 - 30.0, y, 30.0, kBarPillHeight);

    CGFloat scrollX = NSMaxX(_connectionsButton.frame) + 8.0;
    CGFloat scrollW = MAX(40.0, NSMinX(_pinButton.frame) - 8.0 - scrollX);
    _scrollView.frame = NSMakeRect(scrollX, y, scrollW, kBarPillHeight);
}

- (NSRect)panelFrameForSize:(NSSize)size onScreen:(NSScreen *)screen
{
    NSRect sf = screen ? screen.frame : NSMakeRect(0, 0, 1440, 900);
    PrefController *prefs = [PrefController sharedController];
    NSString *screenKey = [self screenStorageKeyForScreen:screen];
    double normPos = [prefs fullScreenControlBarNormalizedPositionForScreenKey:screenKey];
    FullScreenControlBarEdge edge = [prefs fullScreenControlBarEdgeForScreenKey:screenKey];

    CGFloat topInset = 0.0;
    CGFloat bottomInset = 0.0;
    CGFloat leftInset = 0.0;
    CGFloat rightInset = 0.0;
    if (@available(macOS 12.0, *)) {
        if (screen) {
            NSEdgeInsets insets = screen.safeAreaInsets;
            topInset = insets.top;
            bottomInset = insets.bottom;
            leftInset = insets.left;
            rightInset = insets.right;
        }
    }

    if (edge == FullScreenControlBarEdgeLeft || edge == FullScreenControlBarEdgeRight) {
        CGFloat x = (edge == FullScreenControlBarEdgeLeft)
            ? (NSMinX(sf) + leftInset + kBarSideMargin)
            : (NSMaxX(sf) - rightInset - kBarSideMargin - size.width);
        CGFloat minY = NSMinY(sf) + bottomInset + kBarScreenMargin;
        CGFloat maxY = MAX(minY, NSMaxY(sf) - topInset - kBarScreenMargin - size.height);
        CGFloat y = floor(minY + (maxY - minY) * normPos);
        return NSMakeRect(x, y, size.width, size.height);
    }

    CGFloat minX = NSMinX(sf) + kBarScreenMargin;
    CGFloat maxX = MAX(minX, NSMaxX(sf) - kBarScreenMargin - size.width);
    CGFloat x = floor(minX + (maxX - minX) * normPos);

    CGFloat y;
    if (edge == FullScreenControlBarEdgeBottom) {
        y = NSMinY(sf) + bottomInset + kBarTopBottomMargin + 2.0;
    } else {
        CGFloat topOffset = kBarTopBottomMargin;
        if (@available(macOS 12.0, *)) {
            if (screen && topInset > 0.0) {
                NSRect auxLeft = screen.auxiliaryTopLeftArea;
                NSRect auxRight = screen.auxiliaryTopRightArea;
                BOOL overlapsNotch = YES;
                if (!NSIsEmptyRect(auxLeft) && !NSIsEmptyRect(auxRight)) {
                    CGFloat notchMinX = NSMaxX(auxLeft);
                    CGFloat notchMaxX = NSMinX(auxRight);
                    overlapsNotch = (x + size.width > notchMinX - 4.0) && (x < notchMaxX + 4.0);
                }
                if (overlapsNotch) {
                    topOffset = topInset + 6.0;
                }
            }
        }
        y = NSMaxY(sf) - topOffset - size.height;
    }

    return NSMakeRect(x, y, size.width, size.height);
}

- (void)applyLayoutFrameAnimated:(BOOL)animated
{
    if (!_panel) {
        return;
    }
    NSScreen *screen = [self targetScreen];
    NSSize size = [self desiredBarSizeForScreen:screen];
    NSRect targetFrame = [self panelFrameForSize:size onScreen:screen];

    if (!_isCollapsed) {
        [self layoutExpandedSubviewsForSize:size];
    }

    _hudView.layer.cornerRadius = _isCollapsed ? 14.0 : 12.0;

    if (animated) {
        __weak typeof(self) weakSelf = self;
        [NSAnimationContext runAnimationGroup:^(NSAnimationContext *context) {
            context.duration = 0.18;
            context.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
            [[self->_panel animator] setFrame:targetFrame display:YES];
        } completionHandler:^{
            __strong typeof(weakSelf) strongSelf = weakSelf;
            if (!strongSelf || !strongSelf->_panel) {
                return;
            }
            if (!strongSelf->_isCollapsed && strongSelf->_hudView) {
                [strongSelf layoutExpandedSubviewsForSize:strongSelf->_hudView.bounds.size];
            }
            [strongSelf->_panel invalidateShadow];
        }];
    } else {
        [_panel setFrame:targetFrame display:YES];
        [_panel invalidateShadow];
    }
}

- (void)updateSubtreeVisibility
{
    _expandedContainer.hidden = _isCollapsed;
    _collapsedPillButton.hidden = !_isCollapsed;
}

- (void)expandIfCollapsed
{
    if (_isCollapsed) {
        [self toggleCollapsed:NO animated:YES];
    }
}

- (void)toggleCollapsed:(BOOL)collapsed animated:(BOOL)animated
{
    if (_isCollapsed == collapsed) {
        return;
    }
    _isCollapsed = collapsed;
    [self syncUtilityButtonStates];
    [self updateSubtreeVisibility];
    [self applyLayoutFrameAnimated:animated];

    if (_isCollapsed) {
        [self invalidateAutoCollapseTimer];
    } else {
        [self restartAutoCollapseTimerIfNeeded];
    }
}

#pragma mark - Auto-Collapse Timer

- (void)invalidateAutoCollapseTimer
{
    if (_autoCollapseTimer) {
        [_autoCollapseTimer invalidate];
        _autoCollapseTimer = nil;
    }
}

- (void)restartAutoCollapseTimerIfNeeded
{
    [self invalidateAutoCollapseTimer];
    if (!_isAttached || _isCollapsed || _isDraggingPanel || _hudView.isHovering) {
        return;
    }
    if (![[PrefController sharedController] autoCollapseFullScreenControlBar]) {
        return;
    }
    _autoCollapseTimer = [NSTimer scheduledTimerWithTimeInterval:kAutoCollapseDelay
                                                          target:self
                                                        selector:@selector(autoCollapseTimerFired:)
                                                        userInfo:nil
                                                         repeats:NO];
}

- (void)autoCollapseTimerFired:(NSTimer *)timer
{
    _autoCollapseTimer = nil;
    if (!_isAttached || _isCollapsed || _isDraggingPanel || _hudView.isHovering) {
        return;
    }
    if ([[PrefController sharedController] autoCollapseFullScreenControlBar]) {
        [self toggleCollapsed:YES animated:YES];
    }
}

- (void)mouseEnteredBar
{
    [self invalidateAutoCollapseTimer];
}

- (void)mouseExitedBar
{
    [self restartAutoCollapseTimerIfNeeded];
}

#pragma mark - Drag Repositioning

- (void)beginPanelDragAtScreenPoint:(NSPoint)screenPoint
{
    if (!_panel) {
        return;
    }
    _isDraggingPanel = YES;
    [self invalidateAutoCollapseTimer];
    _dragStartScreenPoint = screenPoint;
    _dragStartFrame = [_panel frame];
}

- (void)continuePanelDragAtScreenPoint:(NSPoint)screenPoint
{
    if (!_isDraggingPanel || !_panel) {
        return;
    }
    NSScreen *screen = [self targetScreen];
    NSRect sf = screen ? screen.frame : NSMakeRect(0, 0, 1440, 900);
    CGFloat dx = screenPoint.x - _dragStartScreenPoint.x;
    CGFloat dy = screenPoint.y - _dragStartScreenPoint.y;

    CGFloat minX = NSMinX(sf) + kBarSideMargin;
    CGFloat maxX = MAX(minX, NSMaxX(sf) - kBarSideMargin - NSWidth(_dragStartFrame));
    CGFloat newX = MAX(minX, MIN(maxX, _dragStartFrame.origin.x + dx));

    CGFloat minY = NSMinY(sf) + kBarTopBottomMargin;
    CGFloat maxY = MAX(minY, NSMaxY(sf) - kBarTopBottomMargin - NSHeight(_dragStartFrame));
    CGFloat newY = MAX(minY, MIN(maxY, _dragStartFrame.origin.y + dy));

    [_panel setFrameOrigin:NSMakePoint(floor(newX), floor(newY))];
}

- (void)endPanelDragAtScreenPoint:(NSPoint)screenPoint
{
    if (!_isDraggingPanel || !_panel) {
        return;
    }
    _isDraggingPanel = NO;

    NSScreen *screen = [self targetScreen];
    NSRect sf = screen ? screen.frame : NSMakeRect(0, 0, 1440, 900);
    NSRect currentFrame = [_panel frame];

    CGFloat midX = NSMidX(currentFrame);
    CGFloat midY = NSMidY(currentFrame);

    CGFloat distTop = fabs(NSMaxY(sf) - midY);
    CGFloat distBottom = fabs(midY - NSMinY(sf));
    CGFloat distLeft = fabs(midX - NSMinX(sf));
    CGFloat distRight = fabs(NSMaxX(sf) - midX);

    FullScreenControlBarEdge chosenEdge = FullScreenControlBarEdgeTop;
    CGFloat minDist = distTop;
    if (distBottom < minDist) {
        minDist = distBottom;
        chosenEdge = FullScreenControlBarEdgeBottom;
    }
    if (distLeft < minDist) {
        minDist = distLeft;
        chosenEdge = FullScreenControlBarEdgeLeft;
    }
    if (distRight < minDist) {
        chosenEdge = FullScreenControlBarEdgeRight;
    }

    double normPos = 0.5;
    if (chosenEdge == FullScreenControlBarEdgeLeft || chosenEdge == FullScreenControlBarEdgeRight) {
        CGFloat topInset = 0.0;
        CGFloat bottomInset = 0.0;
        if (@available(macOS 12.0, *)) {
            if (screen) {
                topInset = screen.safeAreaInsets.top;
                bottomInset = screen.safeAreaInsets.bottom;
            }
        }
        CGFloat minY = NSMinY(sf) + bottomInset + kBarScreenMargin;
        CGFloat maxY = MAX(minY, NSMaxY(sf) - topInset - kBarScreenMargin - NSHeight(currentFrame));
        if (maxY > minY) {
            normPos = (currentFrame.origin.y - minY) / (maxY - minY);
            if (normPos < 0.0) normPos = 0.0;
            if (normPos > 1.0) normPos = 1.0;
        }
    } else {
        CGFloat minX = NSMinX(sf) + kBarScreenMargin;
        CGFloat maxX = MAX(minX, NSMaxX(sf) - kBarScreenMargin - NSWidth(currentFrame));
        if (maxX > minX) {
            normPos = (currentFrame.origin.x - minX) / (maxX - minX);
            if (normPos < 0.0) normPos = 0.0;
            if (normPos > 1.0) normPos = 1.0;
        }
    }

    PrefController *prefs = [PrefController sharedController];
    NSString *screenKey = [self screenStorageKeyForScreen:screen];
    _suppressPrefsNotification = YES;
    [prefs setFullScreenControlBarNormalizedPosition:normPos forScreenKey:screenKey];
    [prefs setFullScreenControlBarEdge:chosenEdge forScreenKey:screenKey];
    _suppressPrefsNotification = NO;

    FullScreenBarActionButton *currentBtn = [self rebuildStripItems];
    [self syncUtilityButtonStates];
    [self applyLayoutFrameAnimated:YES];
    if (currentBtn && _scrollView) {
        [_sessionStripView scrollRectToVisible:currentBtn.frame];
    }
    [self restartAutoCollapseTimerIfNeeded];
}

#pragma mark - Notifications

- (void)handleDataChanged:(NSNotification *)notification
{
    if (!_isAttached) {
        return;
    }
    dispatch_async(dispatch_get_main_queue(), ^{
        if (self->_isAttached) {
            [self reloadItems];
        }
    });
}

- (void)handlePrefsChanged:(NSNotification *)notification
{
    if (_suppressPrefsNotification) {
        return;
    }

    NSString *changedScreenKey = notification.userInfo[@"screenKey"];
    if (changedScreenKey && [changedScreenKey length] > 0) {
        NSString *myScreenKey = [self screenStorageKeyForScreen:[self targetScreen]];
        if (![changedScreenKey isEqualToString:myScreenKey]) {
            return;
        }
    }

    BOOL shouldShowPref = [[PrefController sharedController] showFullScreenControlBar];
    if (!shouldShowPref) {
        [self detachFromWindow];
        return;
    }

    BOOL shouldBeVisible = [self shouldBeVisibleOnScreen];
    if (!_isAttached) {
        if (shouldBeVisible) {
            [self attachToFullScreenWindow];
        }
        return;
    }

    [self rebuildStripItems];
    [self syncUtilityButtonStates];
    if (shouldBeVisible) {
        [self applyLayoutFrameAnimated:YES];
        _panel.level = NSMainMenuWindowLevel + 2;
        [_panel orderFrontRegardless];
    } else {
        [self hideTemporarily];
    }

    if ([[PrefController sharedController] autoCollapseFullScreenControlBar]) {
        if (shouldBeVisible) {
            [self restartAutoCollapseTimerIfNeeded];
        }
    } else {
        [self invalidateAutoCollapseTimer];
        if (_isCollapsed) {
            [self toggleCollapsed:NO animated:shouldBeVisible];
        }
    }
}

- (void)handleScreenParamsChanged:(NSNotification *)notification
{
    [self repositionIfNeeded];
}

- (void)handleWindowChangedKey:(NSNotification *)notification
{
    if (!_isAttached || ![_panel isVisible]) {
        return;
    }
    dispatch_async(dispatch_get_main_queue(), ^{
        if (self->_isAttached && [self->_panel isVisible]) {
            [self reloadItems];
        }
    });
}

- (void)handleAppActivationChanged:(NSNotification *)notification
{
    [self syncVisibility];
}

@end
