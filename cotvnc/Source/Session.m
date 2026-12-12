/* Copyright (C) 1998-2000  Helmut Maierhofer <helmut.maierhofer@chello.at>
 *
 * This program is free software; you can redistribute it and/or modify
 * it under the terms of the GNU General Public License as published by
 * the Free Software Foundation; either version 2 of the License, or
 * (at your option) any later version.
 *
 * This program is distributed in the hope that it will be useful,
 * but WITHOUT ANY WARRANTY; without even the implied warranty of
 * MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
 * GNU General Public License for more details.
 *
 * You should have received a copy of the GNU General Public License
 * along with this program; if not, write to the Free Software
 * Foundation, Inc., 59 Temple Place, Suite 330, Boston, MA  02111-1307  USA
 *
 */

#import "Session.h"
#import "AppDelegate.h"
#import "IServerData.h"

#import "KeyEquivalent.h"
#import "KeyEquivalentManager.h"
#import "KeyEquivalentScenario.h"
#import "PrefController.h"
#import "ProfileManager.h"
#import "RDPConnection.h"
#import "RFBConnection.h"
#import "RFBConnectionManager.h"
#import "RFBView.h"
#import "ServerDataManager.h"
#import "SshWaiter.h"
#import "TouchBarController.h"
#import "FullScreenControlBarController.h"
#define XK_MISCELLANY
#include "keysymdef.h"

#if MAC_OS_X_VERSION_MAX_ALLOWED < 1050
@interface NSAlert(AvailableInLeopard)
    - (void)setShowsSuppressionButton:(BOOL)flag;
    - (NSButton *)suppressionButton;
@end
#endif

/* Ah, the joy of supporting 4 different releases of the OS */
#if MAC_OS_X_VERSION_MAX_ALLOWED < 1070
#if MAC_OS_X_VERSION_MAX_ALLOWED < 1050
#if __LP64__
typedef long NSInteger;
#else
typedef int NSInteger;
#endif
#endif

@interface NSScrollView(AvailableInLion)
    - (void)setScrollerStyle:(NSInteger)newScrollerStyle;
@end

enum {
    NSScrollerStyleLegacy = 0,
    NSScrollerStyleOverlay = 1
};
#endif

@interface RDPMultiMonitorWindow : NSWindow
@end

@implementation RDPMultiMonitorWindow
- (BOOL)canBecomeKeyWindow { return YES; }
- (BOOL)canBecomeMainWindow { return YES; }
@end

@interface SessionCenteringClipView : NSClipView
@property (nonatomic, assign) BOOL centerDocumentView;
@end

@implementation SessionCenteringClipView
- (NSRect)constrainBoundsRect:(NSRect)proposedBounds
{
    NSRect constrained = [super constrainBoundsRect:proposedBounds];
    if (!self.centerDocumentView) {
        return constrained;
    }
    NSView *docView = [self documentView];
    if (!docView) {
        return constrained;
    }
    NSRect docFrame = [docView frame];
    if (NSWidth(constrained) > NSWidth(docFrame)) {
        constrained.origin.x = floor((NSWidth(docFrame) - NSWidth(constrained)) * 0.5);
    }
    if (NSHeight(constrained) > NSHeight(docFrame)) {
        constrained.origin.y = floor((NSHeight(docFrame) - NSHeight(constrained)) * 0.5);
    }
    return constrained;
}
@end

@interface Session(Private)

- (void)startTimerForReconnectSheet;

- (void)displayPasswordSheet;
- (void)_startPasteboardPollTimer;
- (void)_stopPasteboardPollTimer;

@end

@implementation Session

+ (NSArray<NSPasteboardType> *)_supportedDragTypes
{
    return @[
        NSPasteboardTypeString,
        NSPasteboardTypeHTML,
        NSPasteboardTypePNG,
        NSPasteboardTypeTIFF,
        NSPasteboardTypeFileURL
    ];
}

- (id)initWithConnection:(id<RemoteConnection>)aConnection
{
    if ((self = [super init]) == nil)
        return nil;

    connection = aConnection;
    server_ = [connection server];
    host = [server_ host];
    sshTunnel = [connection sshTunnel];



    NSArray *tlo = nil;
    [NSBundle.mainBundle loadNibNamed:@"RFBConnection" owner:self topLevelObjects:&tlo];
    for (id obj in tlo) {
        if ([obj isKindOfClass:[NSWindow class]]) {
            NSWindow *win = (NSWindow *)obj;
            [win setReleasedWhenClosed:NO];
            if ([win respondsToSelector:@selector(setTabbingMode:)]) {
                [win setTabbingMode:NSWindowTabbingModeDisallowed];
            }
        }
    }
    _nibTopLevelObjects = tlo;
    _companionWindows = [[NSMutableArray alloc] init];
    _companionFullScreenBarControllers = [[NSMutableArray alloc] init];
    [rfbView registerForDraggedTypes:[Session _supportedDragTypes]];

    password = [connection password];

    _reconnectWaiter = nil;
    _reconnectSheetTimer = nil;



    /* On 10.7 Lion, the overlay scrollbars don't reappear properly on hover.
     * So, for now, we're going to force legacy scrollbars. */
    if ([scrollView respondsToSelector:@selector(setScrollerStyle:)])
        [scrollView setScrollerStyle:NSScrollerStyleLegacy];

    _connectionStartDate = [[NSDate alloc] init];

    [connection setSession:self];
    [connection setRfbView:rfbView];

    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(tintChanged:)
                                                 name:ProfileTintChangedMsg
                                               object:[connection profile]];

    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(windowDidChangeOcclusionState:)
                                                 name:NSWindowDidChangeOcclusionStateNotification
                                               object:nil];

    [self prepareInitialWindowFrame];

    return self;
}

- (void)dealloc
{
    [self _stopPasteboardPollTimer];
    [self _detachAllFullScreenBars];
    _fullScreenBarController = nil;
    _companionFullScreenBarControllers = nil;
    [self hideCompanionWindows];
    _companionWindows = nil;
    [rfbView setDelegate:nil];
    [rfbView setFrameBuffer:nil];
    [connection closeConnection];
    connection = nil;
    [[NSNotificationCenter defaultCenter] removeObserver:self];

    [sshTunnel close];
    [_reconnectSheetTimer invalidate];
    [_reconnectWaiter cancel];

	[newTitlePanel orderOut:self];
	[optionPanel orderOut:self];
	
	[window setDelegate:nil];
	[window close];
}

- (BOOL)viewOnly
{
    return [server_ viewOnly];
}

- (BOOL)isConnected
{
    return (connection != nil && window != nil);
}

- (NSWindow *)window
{
    return window;
}

- (id<RemoteConnection>)connection
{
    return connection;
}

- (NSString *)titleString
{
    return titleString ? titleString : [window title];
}

- (id<IServerData>)server
{
    return server_;
}

- (NSString *)serverProfileName
{
    if (server_) {
        NSString *sName = [server_ name];
        if (sName && [sName length] > 0) {
            return sName;
        }
    }
    return nil;
}

- (NSString *)switcherDisplayTitle
{
    NSString *sName = [self serverProfileName];
    NSString *untitled = NSLocalizedString(@"RFBUntitledServerName", nil);
    if (sName && [sName length] > 0 && (!untitled || ![sName isEqualToString:untitled])) {
        return sName;
    }
    if (titleString && [titleString length] > 0) {
        return titleString;
    }
    return [self displayHostForMessages];
}

- (NSString *)displayHostForMessages
{
    NSString *serverName = [server_ name];
    if (serverName && [serverName length] > 0 &&
        ![serverName isEqualToString:NSLocalizedString(@"RFBUntitledServerName", nil)]) {
        return serverName;
    }
    BOOL isLocalhost = !host || [host length] == 0 ||
                       [host isEqualToString:@"localhost"] ||
                       [host isEqualToString:@"127.0.0.1"] ||
                       [host isEqualToString:@"::1"];
    if (isLocalhost && [server_ respondsToSelector:@selector(sshHost)]) {
        NSString *sshHost = [server_ sshHost];
        if (sshHost && [sshHost length] > 0) {
            return sshHost;
        }
    }
    return (host && [host length] > 0) ? host : @"server";
}

/* Begin a reconnection attempt to the server. */
- (void)beginReconnect
{
    if (sshTunnel && [sshTunnel isAlive]) {
        /* Reuse the same SSH tunnel if we have one and it is still alive. */
        _reconnectWaiter = [[SshWaiter alloc] initWithServer:server_
                                                    delegate:self
                                                      window:window
                                                   sshTunnel:sshTunnel];
    } else {
        [sshTunnel close];
        sshTunnel = nil;
        _reconnectWaiter = [ConnectionWaiter waiterForServer:server_
                                                    delegate:self
                                                      window:window];
    }
    NSString *templ = NSLocalizedString(@"NoReconnection", nil);
    NSString *err = [NSString stringWithFormat:templ, [self displayHostForMessages]];
    [_reconnectWaiter setErrorStr:err];
    [self startTimerForReconnectSheet];
}

- (void)startTimerForReconnectSheet
{
    _reconnectSheetTimer = [NSTimer scheduledTimerWithTimeInterval:0.5
            target:self selector:@selector(createReconnectSheet:)
            userInfo:nil repeats:NO];
}

static inline NSSize FrameSizeForContentSize(NSSize cSize, BOOL hasH, BOOL hasV)
{
    return [NSScrollView frameSizeForContentSize:cSize
                          horizontalScrollerClass:hasH ? [NSScroller class] : nil
                            verticalScrollerClass:hasV ? [NSScroller class] : nil
                                       borderType:NSNoBorder
                                      controlSize:NSControlSizeRegular
                                    scrollerStyle:NSScrollerStyleLegacy];
}

- (void)connectionTerminatedSheetDidEnd:(NSWindow *)sheet returnCode:(int)returnCode contextInfo:(void *)contextInfo
{
	/* One might reasonably argue that this should be handled by the connection manager. */
	switch (returnCode) {
		case NSAlertFirstButtonReturn:
			break;
		case NSAlertSecondButtonReturn:
            [self beginReconnect];
            return;
		default:
			NSLog(@"Unknown alert returnvalue: %d", returnCode);
			break;
	}
    [[RFBConnectionManager sharedManager] removeConnection:self];
}

- (void)connectionProblem
{
    [self _stopPasteboardPollTimer];
    [self _detachAllFullScreenBars];
    [self hideCompanionWindows];
    [rfbView setDelegate:nil];
    [rfbView setFrameBuffer:nil];
    [connection closeConnection];
    connection = nil;
}

- (void)endSession
{
    [self _stopPasteboardPollTimer];
    [self _detachAllFullScreenBars];
    [self hideCompanionWindows];
    [sshTunnel close];
    sshTunnel = nil;
    [[RFBConnectionManager sharedManager] removeConnection:self];
}

/* Some kind of connection failure. Decide whether to try to reconnect. */
- (void)terminateConnection:(NSString*)aReason
{
    if (!connection)
        return;

    [self connectionProblem];

    if ([passwordSheet isVisible]) {
        /* User is in middle of entering password. */
        if ([server_ doYouSupport:CONNECT]) {
            NSLog(@"Will reconnect to server when password entered. Reason for disconnect was: %@", aReason);
            return;
        } else {
            /* Server doesn't support reconnect, so we have to interrupt the
             * password sheet to show an error*/
            [passwordSheet.sheetParent endSheet:passwordSheet];

            NSAlert *alert = [[NSAlert alloc] init];
            [alert setMessageText:NSLocalizedString(@"ConnectionTerminated", nil)];
            [alert setInformativeText:aReason ? aReason : @""];
            [alert addButtonWithTitle:NSLocalizedString(@"Okay", nil)];
            [alert beginSheetModalForWindow:window completionHandler:^(NSModalResponse returnCode) {
                [self connectionTerminatedSheetDidEnd:window returnCode:(int)returnCode contextInfo:nil];
            }];
        }
    } else {
        if(aReason) {
            NSTimeInterval timeout = [[PrefController sharedController] intervalBeforeReconnect];
            BOOL supportReconnect = [server_ doYouSupport:CONNECT];

            [_reconnectReason setStringValue:aReason];
			if (supportReconnect
                    && -[_connectionStartDate timeIntervalSinceNow] > timeout) {
                NSLog(@"Automatically reconnecting to server.  The connection was closed because: \"%@\".", aReason);
				// begin reconnect
                [self beginReconnect];
			}
			else {
				// Ask what to do
				NSString *header = NSLocalizedString( @"ConnectionTerminated", nil );
				NSString *okayButton = NSLocalizedString( @"Okay", nil );
				NSString *reconnectButton =  NSLocalizedString( @"Reconnect", nil );
				NSAlert *alert = [[NSAlert alloc] init];
				[alert setMessageText:header];
				[alert setInformativeText:aReason];
				[alert addButtonWithTitle:okayButton];
				if (supportReconnect) {
					[alert addButtonWithTitle:reconnectButton];
				}
				if ([window isVisible]) {
					[alert beginSheetModalForWindow:window completionHandler:^(NSModalResponse returnCode) {
						[self connectionTerminatedSheetDidEnd:window returnCode:(int)returnCode contextInfo:nil];
					}];
				} else {
					NSModalResponse returnCode = [alert runModal];
					[self connectionTerminatedSheetDidEnd:window returnCode:(int)returnCode contextInfo:nil];
				}
			}
        } else {
            [[RFBConnectionManager sharedManager] removeConnection:self];
        }
    }
}

/* Authentication failed: give the user a chance to re-enter password. */
- (void)authenticationFailed:(NSString *)aReason
{
    if (connection == nil)
        return;

    if (![server_ doYouSupport:CONNECT])
        [self terminateConnection:NSLocalizedString(@"AuthenticationFailed", nil)];

    [self connectionProblem];
    [authHeader setStringValue:NSLocalizedString(@"AuthenticationFailed", nil)];
    [authMessage setStringValue: aReason];
    [[passwordSheet defaultButtonCell] setTitle:NSLocalizedString(@"Reconnect",
            nil)];
    [self displayPasswordSheet];
}

- (BOOL)promptForRDPCredentialsWithTitle:(NSString *)title
                                 message:(NSString *)message
                         defaultUsername:(NSString *)defaultUser
                             outUsername:(NSString **)outUser
                             outPassword:(NSString **)outPassword
                             outRemember:(BOOL *)outRemember
{
    BOOL canRemember = [server_ respondsToSelector:@selector(setRememberPassword:)];
    CGFloat accessoryHeight = canRemember ? 82.0 : 58.0;
    NSView *accessoryView = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 300, accessoryHeight)];

    CGFloat topY = accessoryHeight - 24.0;
    NSTextField *userLabel = [NSTextField labelWithString:NSLocalizedString(@"Username:", nil)];
    [userLabel setAlignment:NSTextAlignmentRight];
    [userLabel setFrame:NSMakeRect(0, topY + 2.0, 76, 17)];
    [accessoryView addSubview:userLabel];

    NSTextField *userField = [[NSTextField alloc] initWithFrame:NSMakeRect(84, topY, 216, 22)];
    [userField setPlaceholderString:@"user name"];
    [[userField cell] setUsesSingleLineMode:YES];
    [[userField cell] setScrollable:YES];
    if (defaultUser && [defaultUser length] > 0) {
        [userField setStringValue:defaultUser];
    }
    [accessoryView addSubview:userField];

    CGFloat pwdY = topY - 30.0;
    NSTextField *pwdLabel = [NSTextField labelWithString:NSLocalizedString(@"Password:", nil)];
    [pwdLabel setAlignment:NSTextAlignmentRight];
    [pwdLabel setFrame:NSMakeRect(0, pwdY + 2.0, 76, 17)];
    [accessoryView addSubview:pwdLabel];

    NSSecureTextField *pwdField = [[NSSecureTextField alloc] initWithFrame:NSMakeRect(84, pwdY, 216, 22)];
    [[pwdField cell] setUsesSingleLineMode:YES];
    [[pwdField cell] setScrollable:YES];
    [accessoryView addSubview:pwdField];

    [userField setNextKeyView:pwdField];

    NSButton *rememberCheckbox = nil;
    if (canRemember) {
        rememberCheckbox = [NSButton checkboxWithTitle:NSLocalizedString(@"Remember Password", nil)
                                                target:nil
                                                action:nil];
        [rememberCheckbox setFrame:NSMakeRect(84, pwdY - 26.0, 216, 18)];
        [rememberCheckbox setState:[server_ rememberPassword] ? NSControlStateValueOn : NSControlStateValueOff];
        [accessoryView addSubview:rememberCheckbox];
        [pwdField setNextKeyView:rememberCheckbox];
    }

    NSAlert *alert = [[NSAlert alloc] init];
    [alert setAlertStyle:NSAlertStyleInformational];
    [alert setMessageText:title ? title : NSLocalizedString(@"AuthenticationRequired", nil)];
    [alert setInformativeText:message ? message : @""];
    [alert addButtonWithTitle:NSLocalizedString(@"Connect", nil)];
    [alert addButtonWithTitle:NSLocalizedString(@"Cancel", nil)];
    [alert setAccessoryView:accessoryView];
    [alert layout];

    NSView *initialFocus = (defaultUser && [defaultUser length] > 0) ? (NSView *)pwdField : (NSView *)userField;
    [[alert window] setInitialFirstResponder:initialFocus];

    [NSApp activateIgnoringOtherApps:YES];
    NSModalResponse response = [alert runModal];
    if (response == NSAlertFirstButtonReturn) {
        if (outUser) *outUser = [[userField stringValue] copy];
        if (outPassword) *outPassword = [[pwdField stringValue] copy];
        if (outRemember) *outRemember = (rememberCheckbox != nil && [rememberCheckbox state] == NSControlStateValueOn);
        return YES;
    }
    return NO;
}

- (void)applyRDPCredentialsUsername:(NSString *)user
                           password:(NSString *)pwd
                           remember:(BOOL)remember
{
    username = [user copy];
    password = [pwd copy];

    if ([server_ respondsToSelector:@selector(setRememberPassword:)]) {
        BOOL changed = NO;
        if (user && [user length] > 0 && ![user isEqualToString:[server_ username]]) {
            [server_ setUsername:user];
            changed = YES;
        }
        if (remember) {
            [server_ setPassword:pwd];
            [server_ setRememberPassword:YES];
            changed = YES;
        } else if ([server_ rememberPassword]) {
            [server_ setRememberPassword:NO];
            changed = YES;
        }
        if (changed) {
            [[ServerDataManager sharedInstance] save];
            [[NSNotificationCenter defaultCenter] postNotificationName:ServerChangeMsg
                                                                object:server_];
        }
    }
}

- (void)rdpAuthenticationFailed:(NSString *)aReason lastUsername:(NSString *)lastUser
{
    if (connection == nil)
        return;

    if (![server_ doYouSupport:CONNECT]) {
        [self terminateConnection:aReason ? aReason : NSLocalizedString(@"AuthenticationFailed", nil)];
        return;
    }

    [self connectionProblem];

    NSString *prefillUser = (lastUser && [lastUser length] > 0)
        ? lastUser
        : ((username && [username length] > 0) ? username : [server_ username]);
    NSString *enteredUser = nil;
    NSString *enteredPassword = nil;
    BOOL remember = NO;

    BOOL accepted = [self promptForRDPCredentialsWithTitle:NSLocalizedString(@"AuthenticationFailed", nil)
                                                   message:aReason
                                           defaultUsername:prefillUser
                                               outUsername:&enteredUser
                                               outPassword:&enteredPassword
                                               outRemember:&remember];
    if (accepted) {
        [self applyRDPCredentialsUsername:enteredUser password:enteredPassword remember:remember];
        [_reconnectReason setStringValue:@""];
        [self beginReconnect];
    } else {
        [self endSession];
    }
}

- (void)rdpAuthenticationCancelled
{
    if (connection == nil)
        return;

    [self connectionProblem];
    [self endSession];
}

- (void)promptForPassword
{
    NSTextField *usernameField = [[passwordSheet contentView] viewWithTag:9999];
    NSTextField *usernameLabel = [[passwordSheet contentView] viewWithTag:9998];
    if (usernameField) {
        [usernameField setHidden:YES];
        [usernameLabel setHidden:YES];
    }

    [authHeader setStringValue:NSLocalizedString(@"AuthenticationRequired",
            nil)];
    [authMessage setStringValue:@""];
    [[passwordSheet defaultButtonCell] setTitle:NSLocalizedString(@"Connect",
            nil)];
    [self displayPasswordSheet];
}

- (void)promptForUsernameAndPassword
{
    NSTextField *usernameField = [[passwordSheet contentView] viewWithTag:9999];
    NSTextField *usernameLabel = [[passwordSheet contentView] viewWithTag:9998];
    if (!usernameField) {
        usernameLabel = [[NSTextField alloc] initWithFrame:NSMakeRect(17, 120, 156, 17)];
        [usernameLabel setTag:9998];
        [usernameLabel setStringValue:NSLocalizedString(@"Username:", nil)];
        [usernameLabel setEditable:NO];
        [usernameLabel setBordered:NO];
        [usernameLabel setDrawsBackground:NO];
        [[usernameLabel cell] setFont:[NSFont systemFontOfSize:[NSFont systemFontSize]]];
        [[passwordSheet contentView] addSubview:usernameLabel];

        usernameField = [[NSTextField alloc] initWithFrame:NSMakeRect(185, 117, 205, 22)];
        [usernameField setTag:9999];
        [[usernameField cell] setFont:[NSFont systemFontOfSize:[NSFont systemFontSize]]];
        [[usernameField cell] setScrollable:YES];
        [[usernameField cell] setUsesSingleLineMode:YES];
        [[passwordSheet contentView] addSubview:usernameField];
    }

    [usernameField setHidden:NO];
    [usernameLabel setHidden:NO];

    NSString *defaultUser = [server_ respondsToSelector:@selector(sshUser)] ? [server_ sshUser] : nil;
    if (!defaultUser || [defaultUser length] == 0) {
        defaultUser = NSUserName();
    }
    [usernameField setStringValue:defaultUser];

    [authHeader setStringValue:NSLocalizedString(@"AuthenticationRequired", nil)];
    [authMessage setStringValue:@""];
    [[passwordSheet defaultButtonCell] setTitle:NSLocalizedString(@"Connect", nil)];
    [self displayPasswordSheet];
}

- (void)displayPasswordSheet
{
    if ([server_ respondsToSelector:@selector(setRememberPassword:)])
        [rememberNewPassword setState: [server_ rememberPassword]];
    else
        [rememberNewPassword setHidden:YES];
    [window beginSheet:passwordSheet completionHandler:^(NSModalResponse returnCode) {
        [passwordSheet orderOut:self];
    }];
}

/* User entered new password */
- (IBAction)reconnectWithNewPassword:(id)sender
{
    password = [passwordField stringValue];
    if ([rememberNewPassword state])
        [server_ setPassword: password];
    if ([server_ respondsToSelector:@selector(setRememberPassword:)]) {
        [server_ setRememberPassword: [rememberNewPassword state]];
        [[NSNotificationCenter defaultCenter] postNotificationName:ServerChangeMsg
                                                            object:server_];
    }

    NSTextField *usernameField = [[passwordSheet contentView] viewWithTag:9999];
    if (usernameField && ![usernameField isHidden]) {
        NSString *enteredUsername = [usernameField stringValue];
        username = [enteredUsername copy];
        if (connection) {
            [connection setUsername:username];
        }
        if ([rememberNewPassword state] && [server_ respondsToSelector:@selector(setUsername:)]) {
            [server_ setUsername:username];
        }
    }

    [_reconnectReason setStringValue:@""];
    if (connection)
        [connection setPassword:password];
    else
        [self beginReconnect];
    [passwordSheet.sheetParent endSheet:passwordSheet];
}

/* User cancelled chance to enter new password */
- (IBAction)dontReconnect:(id)sender
{
    [passwordSheet.sheetParent endSheet:passwordSheet];
    [self connectionProblem];
    [self endSession];
}

- (void)passwordEnteredFor:(NSWindow *)wind returnCode:(int)retCode
            contextInfo:(void *)info
{
    [passwordSheet orderOut:self];
}

/* Close the connection and then reconnect */
- (IBAction)forceReconnect:(id)sender
{
    if (connection == nil)
        return;

    [self connectionProblem];
    [_reconnectReason setStringValue:@""];

    // Force ourselves to use a new SSH tunnel
    [sshTunnel close];
    sshTunnel = nil;

    [self beginReconnect];
}

- (BOOL)validateUserInterfaceItem:(id <NSValidatedUserInterfaceItem>)item
{
    SEL action = [item action];
    if (action == @selector(forceReconnect:)) {
        // we only enable Force Reconnect menu item if server supports it
        return [server_ doYouSupport:CONNECT];
    } else if (action == @selector(setScaleFitToWindow:)) {
        if ([(id)item isKindOfClass:[NSMenuItem class]]) {
            [(NSMenuItem *)item setState:(_scaleMode == SessionScaleModeFitToWindow) ? NSControlStateValueOn : NSControlStateValueOff];
        }
        return [self _supportsScalingModes];
    } else if (action == @selector(setScaleActualSize:)) {
        if ([(id)item isKindOfClass:[NSMenuItem class]]) {
            [(NSMenuItem *)item setState:(_scaleMode == SessionScaleModeActualSize) ? NSControlStateValueOn : NSControlStateValueOff];
        }
        return [self _supportsScalingModes];
    } else if (action == @selector(paste:)) {
        return ![self viewOnly] && connection != nil;
    } else {
        return [self respondsToSelector:action];
    }
}

- (BOOL)_supportsScalingModes
{
    return ![connection serverSupportsSetDesktopSize];
}

- (NSString *)_scaleModeDefaultsKey
{
    NSString *keyHost = (host && [host length] > 0) ? host : @"default";
    return [NSString stringWithFormat:@"RFBScaleMode_%@", keyHost];
}

- (void)_loadScaleMode
{
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    NSString *key = [self _scaleModeDefaultsKey];
    if ([defaults objectForKey:key] != nil) {
        NSInteger val = [defaults integerForKey:key];
        _scaleMode = (val == SessionScaleModeActualSize) ? SessionScaleModeActualSize : SessionScaleModeFitToWindow;
    } else {
        _scaleMode = SessionScaleModeFitToWindow;
    }
}

- (void)_saveScaleMode
{
    [[NSUserDefaults standardUserDefaults] setInteger:_scaleMode forKey:[self _scaleModeDefaultsKey]];
}

- (void)_installScaleTitlebarAccessoryIfNeeded
{
    if (![self _supportsScalingModes] || _scaleTitlebarAccessory != nil || !window) {
        return;
    }
    NSSegmentedControl *seg = [NSSegmentedControl segmentedControlWithLabels:@[@"Fit", @"1:1"]
                                                               trackingMode:NSSegmentSwitchTrackingSelectOne
                                                                     target:self
                                                                     action:@selector(scaleSegmentChanged:)];
    [seg setSegmentStyle:NSSegmentStyleTexturedRounded];
    [seg setControlSize:NSControlSizeSmall];
    [seg sizeToFit];
    [seg setSelectedSegment:_scaleMode];

    NSRect segFrame = [seg frame];
    NSView *container = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, NSWidth(segFrame) + 8.0, 26.0)];
    segFrame.origin.x = 4.0;
    segFrame.origin.y = floor((NSHeight(container.frame) - NSHeight(segFrame)) * 0.5);
    [seg setFrame:segFrame];
    [container addSubview:seg];

    NSTitlebarAccessoryViewController *accessory = [[NSTitlebarAccessoryViewController alloc] init];
    [accessory setView:container];
    [accessory setLayoutAttribute:NSLayoutAttributeRight];
    [window addTitlebarAccessoryViewController:accessory];

    _scaleTitlebarAccessory = accessory;
    _scaleSegmentedControl = seg;
}

- (void)_installCenteringClipViewIfNeeded
{
    if (!scrollView || !rfbView) {
        return;
    }
    NSClipView *existingClip = (NSClipView *)[scrollView contentView];
    if ([existingClip isKindOfClass:[SessionCenteringClipView class]]) {
        return;
    }
    SessionCenteringClipView *centeringClip = [[SessionCenteringClipView alloc] initWithFrame:[existingClip frame]];
    [centeringClip setDrawsBackground:[existingClip drawsBackground]];
    [centeringClip setBackgroundColor:[existingClip backgroundColor]];
    [scrollView setContentView:centeringClip];
    [scrollView setDocumentView:rfbView];
}

- (BOOL)_shouldConstrainWindowAspectRatio
{
    return window != nil &&
           [self _supportsScalingModes] &&
           _scaleMode == SessionScaleModeFitToWindow &&
           _maxSize.width > 0 && _maxSize.height > 0 &&
           !_enteringInitialFullscreen &&
           (([window styleMask] & NSWindowStyleMaskFullScreen) == 0);
}

- (NSSize)_aspectConstrainedMinContentSize
{
    if (_maxSize.width <= 0 || _maxSize.height <= 0) {
        return NSMakeSize(200.0, 200.0);
    }
    CGFloat minDim = 200.0;
    CGFloat scale = MAX(minDim / _maxSize.width, minDim / _maxSize.height);
    NSSize minContent = NSMakeSize(ceil(_maxSize.width * scale), ceil(_maxSize.height * scale));

    NSScreen *screen = [window screen] ? [window screen] : [NSScreen mainScreen];
    if (screen) {
        NSRect vis = [screen visibleFrame];
        NSRect chrome = [window frameRectForContentRect:NSMakeRect(0, 0, 100.0, 100.0)];
        CGFloat maxW = MAX(100.0, NSWidth(vis) - (NSWidth(chrome) - 100.0));
        CGFloat maxH = MAX(100.0, NSHeight(vis) - (NSHeight(chrome) - 100.0));
        if (minContent.width > maxW || minContent.height > maxH) {
            CGFloat clampScale = MIN(maxW / _maxSize.width, maxH / _maxSize.height);
            minContent = NSMakeSize(MAX(1.0, floor(_maxSize.width * clampScale)),
                                    MAX(1.0, floor(_maxSize.height * clampScale)));
        }
    }
    return minContent;
}

- (void)_updateWindowAspectRatioConstraint
{
    if (!window) {
        return;
    }
    if ([self _shouldConstrainWindowAspectRatio]) {
        [window setContentAspectRatio:_maxSize];
        [window setContentMinSize:[self _aspectConstrainedMinContentSize]];
    } else {
        // Setting contentResizeIncrements clears contentAspectRatio in AppKit.
        [window setContentResizeIncrements:NSMakeSize(1.0, 1.0)];
        [window setContentMinSize:NSMakeSize(200.0, 200.0)];
    }
}

- (void)_snapWindowFrameToRemoteAspectRatio:(BOOL)display
{
    if (![self _shouldConstrainWindowAspectRatio]) {
        return;
    }

    NSRect oldFrame = [window frame];
    NSSize oldContent = [window contentRectForFrameRect:oldFrame].size;
    if (oldContent.width <= 0 || oldContent.height <= 0) {
        return;
    }

    CGFloat scale = MIN(oldContent.width / _maxSize.width, oldContent.height / _maxSize.height);
    NSSize targetContent = NSMakeSize(MAX(1.0, round(_maxSize.width * scale)),
                                      MAX(1.0, round(_maxSize.height * scale)));

    NSSize minContent = [self _aspectConstrainedMinContentSize];
    if (targetContent.width < minContent.width || targetContent.height < minContent.height) {
        CGFloat minScale = MAX(minContent.width / _maxSize.width, minContent.height / _maxSize.height);
        targetContent = NSMakeSize(MAX(1.0, round(_maxSize.width * minScale)),
                                   MAX(1.0, round(_maxSize.height * minScale)));
    }

    NSScreen *screen = [window screen] ? [window screen] : [NSScreen mainScreen];
    NSRect vis = screen ? [screen visibleFrame] : NSZeroRect;
    if (!NSIsEmptyRect(vis)) {
        NSRect chrome = [window frameRectForContentRect:NSMakeRect(0, 0, 100.0, 100.0)];
        CGFloat maxW = MAX(1.0, NSWidth(vis) - (NSWidth(chrome) - 100.0));
        CGFloat maxH = MAX(1.0, NSHeight(vis) - (NSHeight(chrome) - 100.0));
        if (targetContent.width > maxW || targetContent.height > maxH) {
            CGFloat maxScale = MIN(maxW / _maxSize.width, maxH / _maxSize.height);
            targetContent = NSMakeSize(MAX(1.0, floor(_maxSize.width * maxScale)),
                                       MAX(1.0, floor(_maxSize.height * maxScale)));
        }
    }

    if (fabs(targetContent.width - oldContent.width) <= 1.0 &&
        fabs(targetContent.height - oldContent.height) <= 1.0) {
        return;
    }

    NSRect newFrame = [window frameRectForContentRect:NSMakeRect(0, 0, targetContent.width, targetContent.height)];
    newFrame.origin.x = oldFrame.origin.x;
    // Keep top-left corner anchored so the titlebar stays put
    newFrame.origin.y = NSMaxY(oldFrame) - NSHeight(newFrame);

    if (!NSIsEmptyRect(vis)) {
        if (NSMaxX(newFrame) > NSMaxX(vis)) {
            newFrame.origin.x = NSMaxX(vis) - NSWidth(newFrame);
        }
        if (NSMinX(newFrame) < NSMinX(vis)) {
            newFrame.origin.x = NSMinX(vis);
        }
        if (NSMinY(newFrame) < NSMinY(vis)) {
            newFrame.origin.y = NSMinY(vis);
        }
        if (NSMaxY(newFrame) > NSMaxY(vis)) {
            newFrame.origin.y = NSMaxY(vis) - NSHeight(newFrame);
        }
    }

    [window setFrame:newFrame display:display];
}

- (void)_applyScaleModeLayout
{
    if (![self _supportsScalingModes] || _maxSize.width <= 0 || _maxSize.height <= 0) {
        return;
    }

    NSClipView *clipView = (NSClipView *)[scrollView contentView];
    SessionCenteringClipView *centeringClip = [clipView isKindOfClass:[SessionCenteringClipView class]]
        ? (SessionCenteringClipView *)clipView : nil;

    if (_scaleMode == SessionScaleModeFitToWindow) {
        horizontalScroll = NO;
        verticalScroll = NO;
        [scrollView setHasHorizontalScroller:NO];
        [scrollView setHasVerticalScroller:NO];
        [scrollView setBackgroundColor:[NSColor blackColor]];
        [scrollView setDrawsBackground:YES];
        [centeringClip setCenterDocumentView:YES];

        NSSize avail = [scrollView contentSize];
        if (avail.width > 0 && avail.height > 0) {
            CGFloat scale = MIN(avail.width / _maxSize.width, avail.height / _maxSize.height);
            NSSize fittedSize = NSMakeSize(MIN(avail.width, MAX(1.0, round(_maxSize.width * scale))),
                                           MIN(avail.height, MAX(1.0, round(_maxSize.height * scale))));
            CGFloat displayScale;
            if (fabs(avail.width - fittedSize.width) <= 1.0 &&
                fabs(avail.height - fittedSize.height) <= 1.0) {
                fittedSize = avail;
                displayScale = MAX(_maxSize.width / avail.width, _maxSize.height / avail.height);
            } else {
                displayScale = _maxSize.width / fittedSize.width;
            }
            [rfbView setDisplayScale:displayScale];
            [rfbView setFrame:NSMakeRect(0, 0, fittedSize.width, fittedSize.height)];
            if (clipView) {
                [clipView scrollToPoint:[clipView constrainBoundsRect:[clipView bounds]].origin];
                [scrollView reflectScrolledClipView:clipView];
            }
        }
    } else {
        [centeringClip setCenterDocumentView:NO];
        CGFloat backingScale = (window && [window backingScaleFactor] > 0.0) ? [window backingScaleFactor] : 1.0;
        NSSize actualPointSize = NSMakeSize(floor(_maxSize.width / backingScale),
                                            floor(_maxSize.height / backingScale));
        [rfbView setDisplayScale:backingScale];
        [rfbView setFrame:NSMakeRect(0, 0, actualPointSize.width, actualPointSize.height)];
        [self _maxSizeForWindowSize:[[window contentView] frame].size];
        [scrollView setHasHorizontalScroller:horizontalScroll];
        [scrollView setHasVerticalScroller:verticalScroll];
    }

    if (_scaleSegmentedControl) {
        [_scaleSegmentedControl setSelectedSegment:_scaleMode];
    }
    [rfbView setNeedsDisplay:YES];
}

- (IBAction)scaleSegmentChanged:(NSSegmentedControl *)sender
{
    NSInteger seg = [sender selectedSegment];
    if (seg == SessionScaleModeActualSize) {
        [self setScaleActualSize:sender];
    } else {
        [self setScaleFitToWindow:sender];
    }
}

- (IBAction)setScaleFitToWindow:(id)sender
{
    if (![self _supportsScalingModes]) return;
    _scaleMode = SessionScaleModeFitToWindow;
    [self _saveScaleMode];
    [self _updateWindowAspectRatioConstraint];
    [self _snapWindowFrameToRemoteAspectRatio:YES];
    [self _applyScaleModeLayout];
}

- (IBAction)setScaleActualSize:(id)sender
{
    if (![self _supportsScalingModes]) return;
    _scaleMode = SessionScaleModeActualSize;
    [self _saveScaleMode];
    [self _updateWindowAspectRatioConstraint];
    [self _applyScaleModeLayout];
}

- (void)setSize:(NSSize)aSize
{
    _maxSize = aSize;
}

/* Returns the maximum possible size for the window. Also, determines whether or
 * not the scrollbars are necessary. */
- (NSSize)_maxSizeForWindowSize:(NSSize)aSize;
{
    NSRect  winframe;
    NSSize	maxviewsize;
    BOOL serverSupportsResize = [connection serverSupportsSetDesktopSize];

    horizontalScroll = verticalScroll = NO;

    // If server supports SetDesktopSize, or Fit-to-Window scaling is active, allow any window size without scrollbars
    if ((serverSupportsResize && ![self viewOnly]) ||
        ([self _supportsScalingModes] && _scaleMode == SessionScaleModeFitToWindow)) {
        return aSize;
    }

    NSSize targetSize = [rfbView frame].size;
    maxviewsize = FrameSizeForContentSize(targetSize, horizontalScroll, verticalScroll);
    if(aSize.width < maxviewsize.width) {
        horizontalScroll = YES;
    }
    if(aSize.height < maxviewsize.height) {
        verticalScroll = YES;
    }
    maxviewsize = FrameSizeForContentSize(targetSize, horizontalScroll, verticalScroll);
    winframe = [window frame];
    winframe.size = maxviewsize;
    winframe = [NSWindow frameRectForContentRect:winframe styleMask:[window styleMask]];
    return winframe.size;
}

- (NSString *)baseFrameAutosaveName
{
    NSString *serverName = [server_ name];
    if (!serverName || [serverName length] == 0 ||
        [serverName isEqualToString:NSLocalizedString(@"RFBUntitledServerName", nil)]) {
        if (host && [host length] > 0) {
            return host;
        }
    }
    return serverName;
}

- (NSString *)frameAutosaveNameForScreen:(NSScreen *)screen
{
    NSString *baseName = [self baseFrameAutosaveName];
    if (!baseName || [baseName length] == 0) {
        return @"";
    }
    if (!screen) {
        screen = [window screen] ? [window screen] : [NSScreen mainScreen];
    }
    if (!screen) {
        return baseName;
    }
    NSSize screenSize = [screen frame].size;
    return [NSString stringWithFormat:@"%@ (%dx%d)", baseName, (int)screenSize.width, (int)screenSize.height];
}

- (BOOL)restoreWindowFrameForScreen:(NSScreen *)screen
{
    NSString *perScreenName = [self frameAutosaveNameForScreen:screen];
    if ([perScreenName length] > 0 && [window setFrameUsingName:perScreenName]) {
        return YES;
    }
    NSString *baseName = [self baseFrameAutosaveName];
    if ([baseName length] > 0 && [window setFrameUsingName:baseName]) {
        return YES;
    }
    return NO;
}

- (NSRect)defaultWindowFrameForScreen:(NSScreen *)screen
{
    NSRect screenRect = screen ? [screen visibleFrame] : NSMakeRect(0, 0, 1440, 900);
    CGFloat targetW = floor(NSWidth(screenRect) * 0.8);
    CGFloat targetH = floor(NSHeight(screenRect) * 0.8);
    if (targetW < 1440.0) targetW = MIN(1440.0, NSWidth(screenRect));
    if (targetH < 900.0) targetH = MIN(900.0, NSHeight(screenRect));

    NSRect contentRect = NSMakeRect(0, 0, ((int)targetW) & ~1, (int)targetH);
    NSRect wf = [NSWindow frameRectForContentRect:contentRect styleMask:[window styleMask]];
    if (NSWidth(wf) > NSWidth(screenRect)) wf.size.width = NSWidth(screenRect);
    if (NSHeight(wf) > NSHeight(screenRect)) wf.size.height = NSHeight(screenRect);
    wf.origin.x = floor((NSWidth(screenRect) - NSWidth(wf)) / 2 + NSMinX(screenRect));
    wf.origin.y = floor((NSHeight(screenRect) - NSHeight(wf)) * 2 / 3 + NSMinY(screenRect));
    return wf;
}

- (void)prepareInitialWindowFrame
{
    if (!window || _hasRestoredFrame) {
        return;
    }
    NSScreen *screen = [NSScreen mainScreen] ? [NSScreen mainScreen] : [window screen];
    if ([self restoreWindowFrameForScreen:screen]) {
        _hasRestoredFrame = YES;
    } else {
        // Avoid leaving the window at the XIB's tiny bottom-left frame if a sheet
        // (e.g. password/SSH prompt) orders it front before setupWindow runs.
        [window setFrame:[self defaultWindowFrameForScreen:screen] display:NO];
    }
}

- (void)saveCurrentWindowFrame
{
    if (!window || !_hasSetupWindow || ([window styleMask] & NSWindowStyleMaskFullScreen) != 0 || _enteringInitialFullscreen) {
        return;
    }
    NSScreen *screen = [window screen];
    if (screen) {
        NSString *autoSaveName = [self frameAutosaveNameForScreen:screen];
        if ([autoSaveName length] > 0) {
            [window saveFrameUsingName:autoSaveName];
        }
        NSString *baseName = [self baseFrameAutosaveName];
        if ([baseName length] > 0) {
            [window saveFrameUsingName:baseName];
        }
    }
}

- (BOOL)useAllScreensActive
{
    return ([server_ remoteProtocol] == RemoteProtocolRDP) &&
           [server_ fullscreen] &&
           [server_ useAllScreens] &&
           ([[NSScreen screens] count] > 1);
}

- (BOOL)isInMultiMonitorFullScreen
{
    return [self useAllScreensActive] &&
           ((([window styleMask] & NSWindowStyleMaskFullScreen) != 0) || _enteringInitialFullscreen);
}

- (NSArray *)multiMonitorDescriptors
{
    NSArray *screens = [NSScreen screens];
    if ([screens count] <= 1) {
        return nil;
    }

    BOOL useRetina = [server_ respondsToSelector:@selector(useRetina)] && [server_ useRetina];
    int configuredScale = [server_ respondsToSelector:@selector(rdpScaleFactor)] ? [server_ rdpScaleFactor] : 0;
    NSScreen *primaryScreen = [window screen] ? [window screen] : [screens objectAtIndex:0];
    if (![screens containsObject:primaryScreen]) {
        primaryScreen = [screens objectAtIndex:0];
    }
    NSRect primaryFrame = [primaryScreen frame];
    CGFloat primaryTop = primaryFrame.origin.y + primaryFrame.size.height;
    CGFloat primaryScale = (useRetina && [primaryScreen backingScaleFactor] > 0.0) ? [primaryScreen backingScaleFactor] : 1.0;
    int primaryPixelW = ((int)(primaryFrame.size.width * primaryScale)) & ~1;
    int primaryPixelH = (int)(primaryFrame.size.height * primaryScale);

    NSMutableArray *descriptors = [NSMutableArray arrayWithCapacity:[screens count]];

    int minRdpX = 0;
    int maxRdpX = 0;
    int minRdpY = 0;
    int maxRdpY = 0;

    for (NSUInteger i = 0; i < [screens count]; i++) {
        NSScreen *s = [screens objectAtIndex:i];
        NSRect sf = [s frame];
        BOOL isPrimary = (s == primaryScreen);
        CGFloat scale = (useRetina && [s backingScaleFactor] > 0.0) ? [s backingScaleFactor] : 1.0;
        int w = ((int)(sf.size.width * scale)) & ~1;
        int h = (int)(sf.size.height * scale);
        CGFloat sTop = sf.origin.y + sf.size.height;
        int rdpLeft = 0;
        int rdpTop = 0;

        if (!isPrimary) {
            if (sf.origin.x >= NSMaxX(primaryFrame)) {
                rdpLeft = primaryPixelW + (int)((sf.origin.x - NSMaxX(primaryFrame)) * scale);
            } else if (NSMaxX(sf) <= primaryFrame.origin.x) {
                rdpLeft = -w - (int)((primaryFrame.origin.x - NSMaxX(sf)) * scale);
            } else {
                rdpLeft = (int)((sf.origin.x - primaryFrame.origin.x) * primaryScale);
            }

            if (sTop <= primaryFrame.origin.y) {
                rdpTop = primaryPixelH + (int)((primaryFrame.origin.y - sTop) * scale);
            } else if (sf.origin.y >= primaryTop) {
                rdpTop = -h - (int)((sf.origin.y - primaryTop) * scale);
            } else {
                rdpTop = (int)((primaryTop - sTop) * primaryScale);
            }
        }

        int desktopScale = useRetina ? (configuredScale > 0 ? configuredScale : (int)llround(scale * 100.0)) : 100;
        if (desktopScale < 100) desktopScale = 100;
        if (desktopScale > 500) desktopScale = 500;
        int deviceScale = (desktopScale >= 180) ? 180 : ((desktopScale >= 140) ? 140 : 100);

        if (i == 0) {
            minRdpX = rdpLeft;
            maxRdpX = rdpLeft + w;
            minRdpY = rdpTop;
            maxRdpY = rdpTop + h;
        } else {
            minRdpX = MIN(minRdpX, rdpLeft);
            maxRdpX = MAX(maxRdpX, rdpLeft + w);
            minRdpY = MIN(minRdpY, rdpTop);
            maxRdpY = MAX(maxRdpY, rdpTop + h);
        }

        [descriptors addObject:[NSMutableDictionary dictionaryWithObjectsAndKeys:
            s, @"screen",
            [NSNumber numberWithBool:isPrimary], @"isPrimary",
            [NSNumber numberWithInt:rdpLeft], @"rdpLeft",
            [NSNumber numberWithInt:rdpTop], @"rdpTop",
            [NSNumber numberWithInt:w], @"width",
            [NSNumber numberWithInt:h], @"height",
            [NSNumber numberWithDouble:scale], @"scaleFactor",
            [NSNumber numberWithInt:desktopScale], @"desktopScaleFactor",
            [NSNumber numberWithInt:deviceScale], @"deviceScaleFactor",
            nil]];
    }

    int totalWidth = (maxRdpX - minRdpX) & ~1;
    int totalHeight = maxRdpY - minRdpY;
    NSSize boundingBoxSize = NSMakeSize(totalWidth, totalHeight);

    for (NSMutableDictionary *dict in descriptors) {
        int rdpLeft = [[dict objectForKey:@"rdpLeft"] intValue];
        int rdpTop = [[dict objectForKey:@"rdpTop"] intValue];
        int bufX = rdpLeft - minRdpX;
        int bufY = rdpTop - minRdpY;
        [dict setObject:[NSValue valueWithPoint:NSMakePoint(bufX, bufY)] forKey:@"bufferOrigin"];
        [dict setObject:[NSValue valueWithSize:boundingBoxSize] forKey:@"boundingBoxSize"];
    }

    return descriptors;
}

- (NSSize)multiMonitorBoundingBoxSize
{
    NSArray *descriptors = [self multiMonitorDescriptors];
    if ([descriptors count] > 0) {
        return [[[descriptors objectAtIndex:0] objectForKey:@"boundingBoxSize"] sizeValue];
    }
    NSScreen *screen = [window screen] ? [window screen] : [NSScreen mainScreen];
    return screen ? [screen frame].size : NSMakeSize(1024, 768);
}

- (void)showCompanionWindows
{
    if (![self useAllScreensActive]) {
        return;
    }

    if ([_companionWindows count] > 0) {
        NSLog(@"[Session] showCompanionWindows: refreshing existing %lu companion windows", (unsigned long)[_companionWindows count]);
        for (NSWindow *cw in _companionWindows) {
            [cw orderFrontRegardless];
            RFBView *cv = (RFBView *)[cw contentView];
            if ([cv respondsToSelector:@selector(setNeedsDisplay:)]) {
                [cv setNeedsDisplay:YES];
            }
        }
        if ([_companionFullScreenBarControllers count] == 0) {
            for (NSWindow *cw in _companionWindows) {
                FullScreenControlBarController *compBar = [[FullScreenControlBarController alloc] initWithSession:self targetWindow:cw];
                [_companionFullScreenBarControllers addObject:compBar];
                [compBar attachToFullScreenWindow];
            }
        } else {
            for (FullScreenControlBarController *compBar in _companionFullScreenBarControllers) {
                [compBar syncVisibility];
            }
        }
        return;
    }

    [self hideCompanionWindows];

    NSArray *descriptors = [self multiMonitorDescriptors];
    NSLog(@"[Session] showCompanionWindows: creating companion windows for %lu screens", (unsigned long)[descriptors count]);
    for (NSDictionary *desc in descriptors) {
        BOOL isPrimary = [[desc objectForKey:@"isPrimary"] boolValue];
        NSPoint bufOrigin = [[desc objectForKey:@"bufferOrigin"] pointValue];
        CGFloat monScale = [[desc objectForKey:@"scaleFactor"] doubleValue];
        if (monScale <= 0.0) monScale = 1.0;
        NSScreen *screen = [desc objectForKey:@"screen"];
        NSRect sf = [screen frame];

        if (isPrimary) {
            [rfbView setDisplayScale:monScale];
            [rfbView setMonitorOrigin:bufOrigin];
            [rfbView setFrame:NSMakeRect(0, 0, sf.size.width, sf.size.height)];
            [scrollView setHasHorizontalScroller:NO];
            [scrollView setHasVerticalScroller:NO];
            [rfbView setNeedsDisplay:YES];
            NSLog(@"[Session] Primary monitor configured: screenFrame=%@, bufOrigin=%@",
                  NSStringFromRect(sf), NSStringFromPoint(bufOrigin));
        } else {
            RDPMultiMonitorWindow *compWin = [[RDPMultiMonitorWindow alloc] initWithContentRect:sf
                                                                                      styleMask:NSWindowStyleMaskBorderless
                                                                                        backing:NSBackingStoreBuffered
                                                                                          defer:NO];
            [compWin setFrame:sf display:YES];
            [compWin setReleasedWhenClosed:NO];
            [compWin setCollectionBehavior:NSWindowCollectionBehaviorFullScreenAuxiliary |
                                           NSWindowCollectionBehaviorCanJoinAllSpaces |
                                           NSWindowCollectionBehaviorStationary];
            [compWin setLevel:NSMainMenuWindowLevel + 1];
            [compWin setAcceptsMouseMovedEvents:YES];
            [compWin setHidesOnDeactivate:YES];
            [compWin setOpaque:YES];
            [compWin setHasShadow:NO];

            RFBView *compView = [[RFBView alloc] initWithFrame:NSMakeRect(0, 0, sf.size.width, sf.size.height)];
            [compView setAutoresizingMask:NSViewWidthSizable | NSViewHeightSizable];
            [compView setDelegate:connection];
            [compView setDisplayScale:monScale];
            [compView setFrameBuffer:[connection frameBuffer]];
            [compView setFrame:NSMakeRect(0, 0, sf.size.width, sf.size.height)];
            [compView setMonitorOrigin:bufOrigin];
            [compView registerForDraggedTypes:[Session _supportedDragTypes]];
            [compWin setContentView:compView];

            [compWin orderFrontRegardless];
            [_companionWindows addObject:compWin];

            FullScreenControlBarController *compBar = [[FullScreenControlBarController alloc] initWithSession:self targetWindow:compWin];
            [_companionFullScreenBarControllers addObject:compBar];
            [compBar attachToFullScreenWindow];

            NSLog(@"[Session] Companion window created: targetFrame=%@, actualFrame=%@, screen=%@, bufOrigin=%@",
                  NSStringFromRect(sf), NSStringFromRect([compWin frame]),
                  [[compWin screen] localizedName], NSStringFromPoint(bufOrigin));
        }
    }
}

- (void)_syncAllFullScreenBars
{
    if (window && (([window styleMask] & NSWindowStyleMaskFullScreen) != 0) && !_enteringInitialFullscreen) {
        if (!_fullScreenBarController) {
            _fullScreenBarController = [[FullScreenControlBarController alloc] initWithSession:self targetWindow:window];
        }
        [_fullScreenBarController syncVisibility];
        for (FullScreenControlBarController *compBar in _companionFullScreenBarControllers) {
            [compBar syncVisibility];
        }
    }
}

- (void)_repositionAllFullScreenBars
{
    [_fullScreenBarController repositionIfNeeded];
    for (FullScreenControlBarController *compBar in _companionFullScreenBarControllers) {
        [compBar repositionIfNeeded];
    }
}

- (void)_detachAllFullScreenBars
{
    [_fullScreenBarController detachFromWindow];
    for (FullScreenControlBarController *compBar in _companionFullScreenBarControllers) {
        [compBar detachFromWindow];
    }
    [_companionFullScreenBarControllers removeAllObjects];
}

- (void)hideCompanionWindows
{
    for (FullScreenControlBarController *compBar in _companionFullScreenBarControllers) {
        [compBar detachFromWindow];
    }
    [_companionFullScreenBarControllers removeAllObjects];
    if ([rfbView monitorOrigin].x != 0 || [rfbView monitorOrigin].y != 0) {
        [rfbView setMonitorOrigin:NSZeroPoint];
    }
    for (NSWindow *win in _companionWindows) {
        RFBView *view = (RFBView *)[win contentView];
        if ([view respondsToSelector:@selector(setDelegate:)]) {
            [view setDelegate:nil];
        }
        if ([view respondsToSelector:@selector(setFrameBuffer:)]) {
            [view setFrameBuffer:nil];
        }
        [win orderOut:nil];
        [win close];
    }
    [_companionWindows removeAllObjects];
}

- (void)_invalidateDirtyRect:(NSRect)dirtyRect forView:(RFBView *)view
{
    if (!view) return;
    NSPoint monOrigin = [view monitorOrigin];
    NSSize viewSize = [view bounds].size;
    CGFloat scale = [view displayScale];
    if (scale <= 0.0) scale = 1.0;
    NSRect pixelRect = NSMakeRect(monOrigin.x, monOrigin.y, viewSize.width * scale, viewSize.height * scale);
    NSRect inter = NSIntersectionRect(dirtyRect, pixelRect);
    if (inter.size.width > 0 && inter.size.height > 0) {
        NSRect localRect;
        localRect.origin.x = (inter.origin.x - monOrigin.x) / scale;
        localRect.origin.y = viewSize.height - (inter.origin.y - monOrigin.y + inter.size.height) / scale;
        localRect.size = NSMakeSize(inter.size.width / scale, inter.size.height / scale);
        [view setNeedsDisplayInRect:localRect];
    }
}

- (void)invalidateDirtyRect:(NSRect)dirtyRect
{
    [self _invalidateDirtyRect:dirtyRect forView:rfbView];
    for (NSWindow *win in _companionWindows) {
        [self _invalidateDirtyRect:dirtyRect forView:(RFBView *)[win contentView]];
    }
}

- (void)updateCursorOnCompanionViews:(NSCursor *)cursor
{
    for (NSWindow *win in _companionWindows) {
        RFBView *view = (RFBView *)[win contentView];
        if ([view respondsToSelector:@selector(setServerCursorTo:)]) {
            [view setServerCursorTo:cursor];
        }
    }
}

- (NSPoint)rdpCoordinatesForViewPoint:(NSPoint)viewPoint inView:(NSView *)view
{
    if (![self isInMultiMonitorFullScreen]) {
        CGFloat scale = [view isKindOfClass:[RFBView class]] ? [(RFBView *)view displayScale] : 1.0;
        if (scale <= 0.0) scale = 1.0;
        CGFloat w = view ? [view bounds].size.width : 1024.0;
        CGFloat h = view ? [view bounds].size.height : 768.0;
        NSPoint pt = viewPoint;
        if (pt.x < 0) pt.x = 0;
        if (pt.y < 0) pt.y = 0;
        if (pt.x >= w) pt.x = w > 0 ? w - 0.5 : 0;
        if (pt.y >= h) pt.y = h > 0 ? h - 0.5 : 0;
        CGFloat rdpX = pt.x * scale;
        CGFloat rdpY = (h - pt.y) * scale - 1.0;
        if (rdpY < 0) rdpY = 0;
        return NSMakePoint(rdpX, rdpY);
    }

    NSPoint screenPoint;
    if (view && [view window]) {
        NSPoint winPoint = [view convertPoint:viewPoint toView:nil];
        screenPoint = [[view window] convertPointToScreen:winPoint];
    } else {
        screenPoint = [NSEvent mouseLocation];
    }

    NSArray *descriptors = [self multiMonitorDescriptors];
    if (!descriptors || [descriptors count] == 0) {
        CGFloat h = view ? [view bounds].size.height : 768.0;
        return NSMakePoint(viewPoint.x, h - 1.0 - viewPoint.y);
    }

    NSDictionary *targetDesc = nil;
    for (NSDictionary *desc in descriptors) {
        NSScreen *s = [desc objectForKey:@"screen"];
        if (s && NSPointInRect(screenPoint, [s frame])) {
            targetDesc = desc;
            break;
        }
    }

    if (!targetDesc) {
        CGFloat bestDistSq = CGFLOAT_MAX;
        for (NSDictionary *desc in descriptors) {
            NSScreen *s = [desc objectForKey:@"screen"];
            if (!s) continue;
            NSRect sf = [s frame];
            CGFloat cx = MIN(MAX(screenPoint.x, NSMinX(sf)), NSMaxX(sf));
            CGFloat cy = MIN(MAX(screenPoint.y, NSMinY(sf)), NSMaxY(sf));
            CGFloat dx = screenPoint.x - cx;
            CGFloat dy = screenPoint.y - cy;
            CGFloat distSq = dx * dx + dy * dy;
            if (distSq < bestDistSq) {
                bestDistSq = distSq;
                targetDesc = desc;
            }
        }
    }

    if (!targetDesc) {
        targetDesc = [descriptors objectAtIndex:0];
    }

    NSScreen *targetScreen = [targetDesc objectForKey:@"screen"];
    NSRect sf = [targetScreen frame];
    NSPoint bufOrigin = [[targetDesc objectForKey:@"bufferOrigin"] pointValue];
    CGFloat scale = [[targetDesc objectForKey:@"scaleFactor"] doubleValue];
    if (scale <= 0.0) scale = 1.0;
    int monW = [[targetDesc objectForKey:@"width"] intValue];
    int monH = [[targetDesc objectForKey:@"height"] intValue];

    CGFloat localPtX = MIN(MAX(screenPoint.x - sf.origin.x, 0.0), sf.size.width);
    CGFloat localPtY = MIN(MAX(screenPoint.y - sf.origin.y, 0.0), sf.size.height);

    CGFloat localPxX = localPtX * scale;
    CGFloat localPxY = (sf.size.height - localPtY) * scale - 1.0;

    CGFloat maxPxX = monW > 0 ? (CGFloat)(monW - 1) : 0.0;
    CGFloat maxPxY = monH > 0 ? (CGFloat)(monH - 1) : 0.0;
    if (localPxX < 0.0) localPxX = 0.0;
    if (localPxX > maxPxX) localPxX = maxPxX;
    if (localPxY < 0.0) localPxY = 0.0;
    if (localPxY > maxPxY) localPxY = maxPxY;

    return NSMakePoint(bufOrigin.x + localPxX, bufOrigin.y + localPxY);
}

- (NSSize)preferredInitialDesktopSize
{
    if ([self useAllScreensActive]) {
        return [self multiMonitorBoundingBoxSize];
    }

    NSScreen *screen = [window screen] ? [window screen] : [NSScreen mainScreen];
    if (_hasSetupWindow) {
        if ([server_ fullscreen] && screen) {
            NSSize scSize = [screen frame].size;
            return NSMakeSize(((int)scSize.width) & ~1, (int)scSize.height);
        }
        return [[window contentView] frame].size;
    }

    if (!_hasRestoredFrame) {
        if (![self restoreWindowFrameForScreen:screen]) {
            [window setFrame:[self defaultWindowFrameForScreen:screen] display:NO];
        }
        _hasRestoredFrame = YES;
    }

    if ([server_ fullscreen] && screen) {
        NSSize scSize = [screen frame].size;
        return NSMakeSize(((int)scSize.width) & ~1, (int)scSize.height);
    }
    return [[window contentView] frame].size;
}

/* Sets up window. */
- (void)setupWindow
{
    NSRect wf;
	NSRect screenRect;
	NSClipView *contentView;
	BOOL resizable = [connection serverSupportsSetDesktopSize] && ![self viewOnly];
	_enteringInitialFullscreen = (!_hasSetupWindow && [server_ fullscreen] && (([window styleMask] & NSWindowStyleMaskFullScreen) == 0));

	if (!_hasSetupWindow) {
		[self _loadScaleMode];
		[self _installScaleTitlebarAccessoryIfNeeded];
		[self _installCenteringClipViewIfNeeded];
	}
	BOOL allowFreeResize = resizable || ([self _supportsScalingModes] && _scaleMode == SessionScaleModeFitToWindow);

	horizontalScroll = NO;
	verticalScroll = NO;

	screenRect = [[NSScreen mainScreen] visibleFrame];
    wf.origin.x = wf.origin.y = 0;
    if ([self _supportsScalingModes] && _scaleMode == SessionScaleModeFitToWindow && _maxSize.width > 0 && _maxSize.height > 0) {
        CGFloat maxW = floor(NSWidth(screenRect) * 0.8);
        CGFloat maxH = floor(NSHeight(screenRect) * 0.8);
        CGFloat fitScale = MIN(1.0, MIN(maxW / _maxSize.width, maxH / _maxSize.height));
        NSSize initContent = NSMakeSize(floor(_maxSize.width * fitScale), floor(_maxSize.height * fitScale));
        wf.size = FrameSizeForContentSize(initContent, NO, NO);
    } else {
        wf.size = FrameSizeForContentSize(_maxSize, NO, NO);
    }
    wf = [NSWindow frameRectForContentRect:wf styleMask:[window styleMask]];
	if (NSWidth(wf) > NSWidth(screenRect)) {
		if (!allowFreeResize)
			horizontalScroll = YES;
		wf.size.width = NSWidth(screenRect);
	}
	if (NSHeight(wf) > NSHeight(screenRect)) {
		if (!allowFreeResize)
			verticalScroll = YES;
		wf.size.height = NSHeight(screenRect);
	}
	
	// According to the Human Interace Guidelines, new windows should be "visually centered"
	// If screenRect is X1,Y1-X2,Y2, and wf is x1,y1 -x2,y2, then
	// the origin (bottom left point of the rect) for wf should be
	// Ox = ((X2-X1)-(x2-x1)) * (1/2)    [I.e., one half screen width less window width]
	// Oy = ((Y2-Y1)-(y2-y1)) * (2/3)    [I.e., two thirds screen height less window height]
	// Then the origin must be offset by the "origin" of the screen rect.
	// Note that while Rects are floats, we seem to have an issue if the origin is
	// not an integer, so we use the floor() function.
	wf.origin.x = floor((NSWidth(screenRect) - NSWidth(wf))/2 + NSMinX(screenRect));
	wf.origin.y = floor((NSHeight(screenRect) - NSHeight(wf))*2/3 + NSMinY(screenRect));
	
	if (!_hasSetupWindow) {
		NSScreen *targetScreen = [window screen] ? [window screen] : [NSScreen mainScreen];
		if (!_hasRestoredFrame && ![self restoreWindowFrameForScreen:targetScreen]) {
			[window setFrame:wf display:NO];
		} else if (_hasRestoredFrame && !allowFreeResize && !_enteringInitialFullscreen &&
		           (([window styleMask] & NSWindowStyleMaskFullScreen) == 0)) {
			NSSize maxSize = [self _maxSizeForWindowSize:[[window contentView] frame].size];
			NSRect frame = [window frame];
			BOOL needsClamp = NO;
			if (frame.size.width > maxSize.width) {
				frame.size.width = maxSize.width;
				needsClamp = YES;
			}
			if (frame.size.height > maxSize.height) {
				frame.origin.y += frame.size.height - maxSize.height;
				frame.size.height = maxSize.height;
				needsClamp = YES;
			}
			if (needsClamp) {
				[window setFrame:frame display:NO];
			}
		}
		_hasRestoredFrame = YES;
		_hasSetupWindow = YES;
	}
	[self _updateWindowAspectRatioConstraint];
	[self _snapWindowFrameToRemoteAspectRatio:NO];
	[self saveCurrentWindowFrame];

	contentView = (NSClipView *)[scrollView contentView];
    NSPoint scrollPt = NSMakePoint(0.0, _maxSize.height - [scrollView contentSize].height);
    NSRect targetBounds = NSMakeRect(scrollPt.x, scrollPt.y, [contentView bounds].size.width, [contentView bounds].size.height);
    [contentView scrollToPoint: [contentView constrainBoundsRect: targetBounds].origin];
    [scrollView reflectScrolledClipView: contentView];

    if ([window respondsToSelector:@selector(setTabbingMode:)]) {
        [window setTabbingMode:NSWindowTabbingModeDisallowed];
    }
    [window setCollectionBehavior:[window collectionBehavior] | NSWindowCollectionBehaviorFullScreenPrimary];

    // If currently viewing a fullscreen space, switch to the default desktop workspace
    BOOL isAnyFullScreen = NO;
    for (Session *s in [[RFBConnectionManager sharedManager] sessions]) {
        if (s != self && [s isConnected] && (([[s window] styleMask] & NSWindowStyleMaskFullScreen) != 0)) {
            isAnyFullScreen = YES;
            break;
        }
    }
    if (!isAnyFullScreen && [NSApp keyWindow] && (([[NSApp keyWindow] styleMask] & NSWindowStyleMaskFullScreen) != 0)) {
        isAnyFullScreen = YES;
    }

    if (isAnyFullScreen && !_enteringInitialFullscreen) {
        NSWindow *cmWin = [[RFBConnectionManager sharedManager] window];
        if (cmWin) {
            [cmWin makeKeyAndOrderFront:nil];
        }
    }

    [window setTouchBar:[[TouchBarController sharedController] makeTouchBar]];
    [window makeFirstResponder:rfbView];
	[self windowDidResize: nil];
    [window makeKeyAndOrderFront:self];
    [NSApp activateIgnoringOtherApps:YES];
    [window display];
    [self _startPasteboardPollTimer];

    if (_enteringInitialFullscreen) {
        [window toggleFullScreen:nil];
    } else {
        if ([self isInMultiMonitorFullScreen]) {
            [self showCompanionWindows];
        }
        if (isAnyFullScreen) {
            NSWindow *cmWin = [[RFBConnectionManager sharedManager] window];
            if (cmWin) {
                [cmWin orderOut:nil];
            }
        }
    }
}

- (void)setNewTitle:(id)sender
{
    titleString = [newTitleField stringValue];

    [[RFBConnectionManager sharedManager] setDisplayNameTranslation:titleString forName:realDisplayName forHost:host];
    [window setTitle:titleString];
    [newTitlePanel orderOut:self];
    [[NSNotificationCenter defaultCenter] postNotificationName:cotvncTouchBarNeedsUpdateNotification object:nil];
}

- (void)setDisplayName:(NSString*)aName
{
    realDisplayName = aName;
    titleString = [[RFBConnectionManager sharedManager] translateDisplayName:realDisplayName forHost:host];
    [window setTitle:titleString];
    [[NSNotificationCenter defaultCenter] postNotificationName:cotvncTouchBarNeedsUpdateNotification object:nil];
}

- (void)frameBufferUpdateComplete
{
    if ([optionPanel isVisible])
        [statisticField setStringValue:[connection statisticsString]];
}

- (void)resize:(NSSize)size
{
    if ([self isInMultiMonitorFullScreen]) {
        _maxSize = size;
        NSScreen *primaryScreen = [window screen] ? [window screen] : [[NSScreen screens] firstObject];
        NSSize pSize = [primaryScreen frame].size;
        [rfbView setFrame:NSMakeRect(0, 0, ((int)pSize.width) & ~1, (int)pSize.height)];
        [scrollView setHasHorizontalScroller:NO];
        [scrollView setHasVerticalScroller:NO];
        if ([_companionWindows count] == 0 && (([window styleMask] & NSWindowStyleMaskFullScreen) != 0)) {
            [self showCompanionWindows];
        } else {
            for (NSWindow *compWin in _companionWindows) {
                RFBView *compView = (RFBView *)[compWin contentView];
                [compView setNeedsDisplay:YES];
            }
        }
        [rfbView setNeedsDisplay:YES];
        return;
    }

    if ([connection serverSupportsSetDesktopSize] && ![self viewOnly]) {
        CGFloat fbScale = [rfbView displayScale];
        if (fbScale <= 0.0) fbScale = 1.0;
        NSSize viewSize = NSMakeSize(size.width / fbScale, size.height / fbScale);
        _maxSize = viewSize;
        [rfbView setFrame:NSMakeRect(0, 0, viewSize.width, viewSize.height)];

        if ([connection isKindOfClass:[RFBConnection class]]) {
            // For VNC, never bounce writeSetDesktopSize: back in response to a
            // server-initiated resize (which causes infinite ping-pong loops when
            // multiple clients share a server). Instead, adapt the local window:
            // shrink to fit smaller remote desktops, or add scrollbars when the
            // remote desktop is larger than the window.
            if (window && !_enteringInitialFullscreen) {
                BOOL isFullScreen = (([window styleMask] & NSWindowStyleMaskFullScreen) != 0);
                NSSize currentContent = [[window contentView] frame].size;
                BOOL needH = (viewSize.width > currentContent.width);
                BOOL needV = (viewSize.height > currentContent.height);

                if (!isFullScreen) {
                    NSSize desiredContent = currentContent;
                    if (viewSize.width < currentContent.width) {
                        desiredContent.width = viewSize.width;
                    }
                    if (viewSize.height < currentContent.height) {
                        desiredContent.height = viewSize.height;
                    }

                    // Re-evaluate scrollbars accounting for scrollbar thickness
                    NSSize scrollerContent = FrameSizeForContentSize(viewSize, needH, needV);
                    if (desiredContent.width < scrollerContent.width) {
                        needH = YES;
                    }
                    if (desiredContent.height < scrollerContent.height) {
                        needV = YES;
                    }

                    NSSize requiredForView = FrameSizeForContentSize(viewSize, needH, needV);
                    if (!needH && requiredForView.width < desiredContent.width) {
                        desiredContent.width = requiredForView.width;
                    }
                    if (!needV && requiredForView.height < desiredContent.height) {
                        desiredContent.height = requiredForView.height;
                    }

                    // If adding one scrollbar needs extra space on the perpendicular axis,
                    // expand only up to the previous window size; otherwise enable its scrollbar.
                    if (needH && !needV && requiredForView.height > desiredContent.height) {
                        if (requiredForView.height <= currentContent.height) {
                            desiredContent.height = requiredForView.height;
                        } else {
                            needV = YES;
                        }
                    } else if (needV && !needH && requiredForView.width > desiredContent.width) {
                        if (requiredForView.width <= currentContent.width) {
                            desiredContent.width = requiredForView.width;
                        } else {
                            needH = YES;
                        }
                    }

                    horizontalScroll = needH;
                    verticalScroll = needV;
                    [scrollView setHasHorizontalScroller:horizontalScroll];
                    [scrollView setHasVerticalScroller:verticalScroll];

                    if (fabs(desiredContent.width - currentContent.width) >= 1.0 ||
                        fabs(desiredContent.height - currentContent.height) >= 1.0) {
                        NSRect oldFrame = [window frame];
                        NSRect newFrame = [window frameRectForContentRect:NSMakeRect(0, 0, desiredContent.width, desiredContent.height)];
                        newFrame.origin.x = oldFrame.origin.x;
                        // Keep top-left corner anchored so the titlebar stays put
                        newFrame.origin.y = oldFrame.origin.y + (oldFrame.size.height - newFrame.size.height);
                        _suppressSetDesktopSizeOnWindowResize = YES;
                        [window setFrame:newFrame display:YES];
                        _suppressSetDesktopSizeOnWindowResize = NO;
                    }
                } else {
                    horizontalScroll = needH;
                    verticalScroll = needV;
                    [scrollView setHasHorizontalScroller:horizontalScroll];
                    [scrollView setHasVerticalScroller:verticalScroll];
                }
            } else {
                [scrollView setHasHorizontalScroller:NO];
                [scrollView setHasVerticalScroller:NO];
            }

            // Keep top-left of the remote desktop visible after resize
            NSClipView *clipView = (NSClipView *)[scrollView contentView];
            NSPoint scrollPt = NSMakePoint(0.0, MAX(0.0, viewSize.height - [scrollView contentSize].height));
            NSRect targetBounds = NSMakeRect(scrollPt.x, scrollPt.y, [clipView bounds].size.width, [clipView bounds].size.height);
            [clipView scrollToPoint:[clipView constrainBoundsRect:targetBounds].origin];
            [scrollView reflectScrolledClipView:clipView];
            return;
        }

        [scrollView setHasHorizontalScroller:NO];
        [scrollView setHasVerticalScroller:NO];

        if (window && !_enteringInitialFullscreen) {
            NSSize winSize = [[window contentView] frame].size;
            CGFloat winScale = ([server_ respondsToSelector:@selector(useRetina)] && [server_ useRetina] && [window backingScaleFactor] > 0.0) ? [window backingScaleFactor] : 1.0;
            uint32_t targetW = ((uint32_t)(winSize.width * winScale)) & ~1;
            uint32_t targetH = (uint32_t)(winSize.height * winScale);
            if (targetW >= 200 && targetH >= 200 &&
                (targetW != ((uint32_t)size.width & ~1) || targetH != (uint32_t)size.height)) {
                [connection writeSetDesktopSize:winSize];
            }
        }
        return;
    }

    if (([window styleMask] & NSWindowStyleMaskFullScreen) != 0 || _enteringInitialFullscreen) {
        _maxSize = size;
        if ([self _supportsScalingModes]) {
            [self _applyScaleModeLayout];
        } else {
            [rfbView setFrame:NSMakeRect(0, 0, size.width, size.height)];
            [self windowDidResize:nil];
        }
        return;
    }

    _maxSize = size;
    if ([self _supportsScalingModes]) {
        [self _updateWindowAspectRatioConstraint];
        [self _snapWindowFrameToRemoteAspectRatio:YES];
        [self _applyScaleModeLayout];
        return;
    }

    NSSize  maxSize;
    NSRect  frame;

    // resize window, if necessary
    maxSize = [self _maxSizeForWindowSize:[[window contentView] frame].size];
    frame = [window frame];
    if (frame.size.width > maxSize.width)
        frame.size.width = maxSize.width;
    if (frame.size.height > maxSize.height)
        frame.size.height = maxSize.height;
    [window setFrame:frame display:YES];

    [self windowDidResize:nil]; // setup scroll bars if necessary
}

- (void)requestFrameBufferUpdate:(id)sender
{
    [connection requestFrameBufferUpdate:sender];
}

- (void)sendCmdOptEsc: (id)sender
{
    [connection sendKeyCode: XK_Alt_L pressed: YES];
    [connection sendKeyCode: XK_Meta_L pressed: YES];
    [connection sendKeyCode: XK_Escape pressed: YES];
    [connection sendKeyCode: XK_Escape pressed: NO];
    [connection sendKeyCode: XK_Meta_L pressed: NO];
    [connection sendKeyCode: XK_Alt_L pressed: NO];
    [connection writeBuffer];
}

- (void)sendCtrlAltDel: (id)sender
{
    [connection sendKeyCode: XK_Control_L pressed: YES];
    [connection sendKeyCode: XK_Alt_L pressed: YES];
    [connection sendKeyCode: XK_Delete pressed: YES];
    [connection sendKeyCode: XK_Delete pressed: NO];
    [connection sendKeyCode: XK_Alt_L pressed: NO];
    [connection sendKeyCode: XK_Control_L pressed: NO];
    [connection writeBuffer];
}

- (void)sendPauseKeyCode: (id)sender
{
    [connection sendKeyCode: XK_Pause pressed: YES];
    [connection sendKeyCode: XK_Pause pressed: NO];
    [connection writeBuffer];
}

- (void)sendBreakKeyCode: (id)sender
{
    [connection sendKeyCode: XK_Break pressed: YES];
    [connection sendKeyCode: XK_Break pressed: NO];
    [connection writeBuffer];
}

- (void)sendPrintKeyCode: (id)sender
{
    [connection sendKeyCode: XK_Print pressed: YES];
    [connection sendKeyCode: XK_Print pressed: NO];
    [connection writeBuffer];
}

- (void)sendExecuteKeyCode: (id)sender
{
    [connection sendKeyCode: XK_Execute pressed: YES];
    [connection sendKeyCode: XK_Execute pressed: NO];
    [connection writeBuffer];
}

- (void)sendInsertKeyCode: (id)sender
{
    [connection sendKeyCode: XK_Insert pressed: YES];
    [connection sendKeyCode: XK_Insert pressed: NO];
    [connection writeBuffer];
}

- (void)sendDeleteKeyCode: (id)sender
{
    [connection sendKeyCode: XK_Delete pressed: YES];
    [connection sendKeyCode: XK_Delete pressed: NO];
    [connection writeBuffer];
}

- (void)_startPasteboardPollTimer
{
    if (_pasteboardPollTimer || [self viewOnly])
        return;
    _pasteboardPollTimer = [NSTimer scheduledTimerWithTimeInterval:0.5
                                                            target:self
                                                          selector:@selector(_pollPasteboardIfActive:)
                                                          userInfo:nil
                                                           repeats:YES];
}

- (void)_stopPasteboardPollTimer
{
    [_pasteboardPollTimer invalidate];
    _pasteboardPollTimer = nil;
}

- (void)_pollPasteboardIfActive:(NSTimer *)timer
{
    if (!connection || [self viewOnly])
        return;

    BOOL isSessionKey = (window && [window isKeyWindow]);
    if (!isSessionKey)
    {
        for (NSWindow *cw in _companionWindows)
        {
            if ([cw isKeyWindow])
            {
                isSessionKey = YES;
                break;
            }
        }
    }

    if (isSessionKey)
    {
        [connection sendPasteboardToServer:[NSPasteboard generalPasteboard]];
    }
}

- (void)paste:(id)sender
{
    [connection pasteFromPasteboard:[NSPasteboard generalPasteboard]];
}

/* --------------------------------------------------------------------------------- */
- (void)openNewTitlePanel:(id)sender
{
    [newTitleField setStringValue:titleString];
    [newTitlePanel makeKeyAndOrderFront:self];
}

/* --------------------------------------------------------------------------------- */
- (BOOL)hasKeyWindow
{
    return [window isKeyWindow];
}

/* Window delegate methods */

- (void)windowDidChangeOcclusionState:(NSNotification *)aNotification
{
    if ([aNotification object] && [aNotification object] != window) {
        return;
    }
    BOOL isVisible = ([window occlusionState] & NSWindowOcclusionStateVisible) != 0;
    BOOL isKey = [window isKeyWindow];
    
    if (isVisible) {
        // Window is visible, use appropriate update speed based on key state
        float s = isKey ? [[PrefController sharedController] frontFrameBufferUpdateSeconds]
                        : [[PrefController sharedController] otherFrameBufferUpdateSeconds];
        [connection setFrameBufferUpdateSeconds:s];
        
        if (isKey) {
            [connection installMouseMovedTrackingRect];
        }

        // sometimes when switching workspaces content gets grabled for some reason
        // see if content syncing helps....
        // Incremental update apparently doesn't work as expected, so we'll force an update
        [connection forceFrameBufferUpdate];
    } else {
        // Window is occluded/hidden, use maximum update interval to reduce CPU
        float s = [[PrefController sharedController] maxPossibleFrameBufferUpdateSeconds];
        [connection setFrameBufferUpdateSeconds:s];
        [connection removeMouseMovedTrackingRect];
    }

    if (window && (([window styleMask] & NSWindowStyleMaskFullScreen) != 0)) {
        [self _syncAllFullScreenBars];
    }
}

- (void)windowWillClose:(NSNotification *)aNotification
{
    [self _stopPasteboardPollTimer];
    [self _detachAllFullScreenBars];
    [self saveCurrentWindowFrame];
    [self hideCompanionWindows];
    // dealloc closes the window, so we have to null it out here
    // The window will autorelease itself when closed.  If we allow terminateConnection
    // to close it again, it will get double-autoreleased.  Bummer.
    [window setDelegate:nil];
    window = nil;
    [self endSession];
}

- (NSSize)windowWillResize:(NSWindow *)sender toSize:(NSSize)proposedFrameSize
{
    // Do not clamp before setupWindow runs: rfbView still has its small XIB placeholder
    // frame and VNC handshake may not have determined SetDesktopSize support yet, so
    // restoreWindowFrameForScreen: in prepareInitialWindowFrame would shrink to 454x413.
    if (!_hasSetupWindow || ([window styleMask] & NSWindowStyleMaskFullScreen) != 0 || _enteringInitialFullscreen) {
        return proposedFrameSize;
    }

    if ([self _shouldConstrainWindowAspectRatio]) {
        return proposedFrameSize;
    }

    // If server supports SetDesktopSize, or Fit-to-Window scaling is active, allow any window size
    if (([connection serverSupportsSetDesktopSize] && ![self viewOnly]) ||
        ([self _supportsScalingModes] && _scaleMode == SessionScaleModeFitToWindow)) {
        
        // allow anything not outrageously small
        if (proposedFrameSize.width < 200)
            proposedFrameSize.width = 200;
        if (proposedFrameSize.height < 200)
            proposedFrameSize.height = 200;
        return proposedFrameSize;
    }

    NSSize max = [self _maxSizeForWindowSize:proposedFrameSize];

    max.width = (proposedFrameSize.width > max.width) ? max.width : proposedFrameSize.width;
    max.height = (proposedFrameSize.height > max.height) ? max.height : proposedFrameSize.height;
    return max;
}

- (void)windowDidResize:(NSNotification *)aNotification
{
    if (window && (([window styleMask] & NSWindowStyleMaskFullScreen) != 0)) {
        [self _repositionAllFullScreenBars];
    }
    if ([connection serverSupportsSetDesktopSize] && ![self viewOnly]) {
        if (_suppressSetDesktopSizeOnWindowResize) {
            return;
        }
        [scrollView setHasHorizontalScroller:NO];
        [scrollView setHasVerticalScroller:NO];
        // If not dragging live (e.g. zoom/maximize button or setupWindow), update the server immediately
        if (![window inLiveResize] && !_enteringInitialFullscreen) {
            if ([self isInMultiMonitorFullScreen]) {
                [connection writeSetDesktopSize:[self multiMonitorBoundingBoxSize]];
            } else {
                [connection writeSetDesktopSize:[[window contentView] frame].size];
            }
        }
        return;
    }

    if ([self _supportsScalingModes]) {
        [self _applyScaleModeLayout];
        return;
    }

	[scrollView setHasHorizontalScroller:horizontalScroll];
	[scrollView setHasVerticalScroller:verticalScroll];
}

- (void)windowDidEndLiveResize:(NSNotification *)aNotification
{
    [self saveCurrentWindowFrame];
    if ([connection serverSupportsSetDesktopSize] && ![self viewOnly]) {
        [scrollView setHasHorizontalScroller:NO];
        [scrollView setHasVerticalScroller:NO];
        // User finished dragging the window; send final size to server
        if ([self isInMultiMonitorFullScreen]) {
            [connection writeSetDesktopSize:[self multiMonitorBoundingBoxSize]];
        } else {
            [connection writeSetDesktopSize:[[window contentView] frame].size];
        }
    }
}

- (void)windowDidMove:(NSNotification *)aNotification
{
    [self saveCurrentWindowFrame];
}

- (NSRect)windowWillUseStandardFrame:(NSWindow *)sender defaultFrame:(NSRect)newFrame
{
    if (![self _shouldConstrainWindowAspectRatio]) {
        return newFrame;
    }
    NSSize availContent = [sender contentRectForFrameRect:newFrame].size;
    if (availContent.width <= 0 || availContent.height <= 0) {
        return newFrame;
    }
    CGFloat scale = MIN(availContent.width / _maxSize.width, availContent.height / _maxSize.height);
    NSSize targetContent = NSMakeSize(MAX(1.0, floor(_maxSize.width * scale)),
                                      MAX(1.0, floor(_maxSize.height * scale)));
    NSRect targetFrame = [sender frameRectForContentRect:NSMakeRect(0, 0, targetContent.width, targetContent.height)];
    targetFrame.origin.x = floor(NSMinX(newFrame) + (NSWidth(newFrame) - NSWidth(targetFrame)) * 0.5);
    targetFrame.origin.y = floor(NSMinY(newFrame) + (NSHeight(newFrame) - NSHeight(targetFrame)) * 0.5);
    return targetFrame;
}

- (void)windowWillEnterFullScreen:(NSNotification *)aNotification
{
    if (window) {
        [window setContentResizeIncrements:NSMakeSize(1.0, 1.0)];
    }
}

- (void)windowDidEnterFullScreen:(NSNotification *)aNotification
{
    _enteringInitialFullscreen = NO;
    if ([self useAllScreensActive]) {
        [self showCompanionWindows];
        if (!_fullScreenBarController) {
            _fullScreenBarController = [[FullScreenControlBarController alloc] initWithSession:self targetWindow:window];
        }
        [_fullScreenBarController attachToFullScreenWindow];
        if ([connection serverSupportsSetDesktopSize] && ![self viewOnly]) {
            [connection writeSetDesktopSize:[self multiMonitorBoundingBoxSize]];
        }
        return;
    }
    if (!_fullScreenBarController) {
        _fullScreenBarController = [[FullScreenControlBarController alloc] initWithSession:self targetWindow:window];
    }
    [_fullScreenBarController attachToFullScreenWindow];
    if ([connection serverSupportsSetDesktopSize] && ![self viewOnly] && window) {
        NSSize winSize = [[window contentView] frame].size;
        uint32_t winW = ((uint32_t)winSize.width) & ~1;
        uint32_t winH = (uint32_t)winSize.height;
        if (winW >= 200 && winH >= 200) {
            [connection writeSetDesktopSize:winSize];
        }
    }
}

- (void)windowWillExitFullScreen:(NSNotification *)aNotification
{
    [self _detachAllFullScreenBars];
}

- (void)windowDidExitFullScreen:(NSNotification *)aNotification
{
    _enteringInitialFullscreen = NO;
    [self _detachAllFullScreenBars];
    [self hideCompanionWindows];
    [self _updateWindowAspectRatioConstraint];
    [self _snapWindowFrameToRemoteAspectRatio:YES];
    if ([self _supportsScalingModes]) {
        [self _applyScaleModeLayout];
    }
    if ([connection serverSupportsSetDesktopSize] && ![self viewOnly] && window) {
        NSSize winSize = [[window contentView] frame].size;
        uint32_t winW = ((uint32_t)winSize.width) & ~1;
        uint32_t winH = (uint32_t)winSize.height;
        if (winW >= 200 && winH >= 200) {
            [connection writeSetDesktopSize:winSize];
        }
    }
}

- (void)windowDidFailToEnterFullScreen:(NSWindow *)aWindow
{
    _enteringInitialFullscreen = NO;
    [self _detachAllFullScreenBars];
    [self hideCompanionWindows];
    [self _updateWindowAspectRatioConstraint];
    [self _snapWindowFrameToRemoteAspectRatio:YES];
    if ([self _supportsScalingModes]) {
        [self _applyScaleModeLayout];
    }
}

- (void)windowDidChangeScreen:(NSNotification *)aNotification
{
    // Do NOT call setFrameAutosaveName: here! In AppKit, setFrameAutosaveName:
    // reloads the target screen's saved frame from user defaults, snapping the window
    // and causing it to hit a wall when dragged across monitors.
    // Instead, save the current frame for the new screen.
    [self saveCurrentWindowFrame];
    if (window && (([window styleMask] & NSWindowStyleMaskFullScreen) != 0)) {
        [self _repositionAllFullScreenBars];
    }
}

- (void)windowDidChangeBackingProperties:(NSNotification *)aNotification
{
    if ([connection serverSupportsSetDesktopSize] && ![self viewOnly] && window && !_enteringInitialFullscreen) {
        if ([server_ respondsToSelector:@selector(useRetina)] && [server_ useRetina]) {
            if ([self isInMultiMonitorFullScreen]) {
                [connection writeSetDesktopSize:[self multiMonitorBoundingBoxSize]];
            } else {
                [connection writeSetDesktopSize:[[window contentView] frame].size];
            }
        }
    }
}

- (void)windowDidBecomeKey:(NSNotification *)aNotification
{
    // Only install mouse tracking and update frame rate if window is actually visible
    BOOL isVisible = ([window occlusionState] & NSWindowOcclusionStateVisible) != 0;
    if (isVisible) {
        [connection installMouseMovedTrackingRect];
        [connection setFrameBufferUpdateSeconds: [[PrefController sharedController] frontFrameBufferUpdateSeconds]];
    }
    
    [rfbView setTint:[[connection profile] tintWhenFront:YES]];
    
    // sync server clipboard automatically
    [connection sendPasteboardToServer:[NSPasteboard generalPasteboard]];

    // sync remote keyboard lock state (Num Lock / Caps Lock) for RDP sessions
    if ([connection isKindOfClass:[RDPConnection class]] && ![self viewOnly]) {
        [(RDPConnection *)connection syncKeyboardLockState];
    }

    if ([self isInMultiMonitorFullScreen]) {
        if ([_companionWindows count] == 0) {
            [self showCompanionWindows];
        } else {
            for (NSWindow *cw in _companionWindows) {
                [cw orderFrontRegardless];
            }
        }
    } else if ([connection serverSupportsSetDesktopSize] && ![self viewOnly] && window && !_enteringInitialFullscreen) {
        if (!([connection isKindOfClass:[RFBConnection class]] && [(RFBConnection *)connection receivedExternalResize])) {
            NSSize winSize = [[window contentView] frame].size;
            uint32_t winW = ((uint32_t)winSize.width) & ~1;
            uint32_t winH = (uint32_t)winSize.height;
            if (winW >= 200 && winH >= 200 &&
                (winW != ((uint32_t)_maxSize.width & ~1) || winH != (uint32_t)_maxSize.height)) {
                [connection writeSetDesktopSize:winSize];
            }
        }
    }

    [self _syncAllFullScreenBars];
}

- (void)windowDidResignKey:(NSNotification *)aNotification
{
    if ([self isInMultiMonitorFullScreen] && [NSApp isActive] && [_companionWindows containsObject:[NSApp keyWindow]]) {
        // App is still frontmost (e.g. user focused a companion window in this session).
        // Maintain high frame rate, keep HUD visible, and do not dim tint.
        return;
    }

	[connection removeMouseMovedTrackingRect];
	
	// Only update frame rate if window is actually visible
	BOOL isVisible = ([window occlusionState] & NSWindowOcclusionStateVisible) != 0;
	if (isVisible) {
		[connection setFrameBufferUpdateSeconds: [[PrefController sharedController] otherFrameBufferUpdateSeconds]];
	}
	
    [rfbView setTint:[[connection profile] tintWhenFront:NO]];
	
	//Reset keyboard state on remote end
	[[connection eventFilter] clearAllEmulationStates];

    [self _syncAllFullScreenBars];
}

- (void)tintChanged:(NSNotification *)notif
{
    [rfbView setTint:[[connection profile] tintWhenFront:[window isKeyWindow]]];
}

- (void)setFrameBufferUpdateSeconds:(float)seconds
{
    [connection setFrameBufferUpdateSeconds:seconds];
}

- (void)windowDidMiniaturize:(NSNotification *)aNotification
{
}

- (void)windowDidDeminiaturize:(NSNotification *)aNotification
{
}

- (void)openOptions:(id)sender
{
    [infoField setStringValue: [connection infoString]];
    [statisticField setStringValue:[connection statisticsString]];
    [optionPanel setTitle:titleString];
    [optionPanel makeKeyAndOrderFront:self];
}



/* Reconnection attempts */

- (void)createReconnectSheet:(id)sender
{
    [window beginSheet:_reconnectPanel completionHandler:^(NSModalResponse returnCode) {
        [_reconnectPanel orderOut:self];
    }];
    [_reconnectIndicator startAnimation:self];

    _reconnectSheetTimer = nil;
}

- (void)reconnectCancelled:(id)sender
{
    [_reconnectWaiter cancel];
    _reconnectWaiter = nil;
    [_reconnectPanel.sheetParent endSheet:_reconnectPanel];
    [self endSession];
}

- (void)reconnectEnded:(id)sender returnCode:(int)retCode
           contextInfo:(void *)info
{
    [_reconnectPanel orderOut:self];
}

- (void)connectionPrepareForSheet
{
    [_reconnectPanel.sheetParent endSheet:_reconnectPanel];
    [_reconnectSheetTimer invalidate];
    _reconnectSheetTimer = nil;
}

- (void)connectionSheetOver
{
    [self startTimerForReconnectSheet];
}

/* Reconnect attempt has failed */
- (void)connectionFailed
{
    [sshTunnel close];
    sshTunnel = nil;
    [self endSession];
}

/* Reconnect attempt has succeeded */
- (void)connectionSucceeded:(id<RemoteConnection>)newConnection
{
    [_reconnectPanel.sheetParent endSheet:_reconnectPanel];
    [_reconnectSheetTimer invalidate];
    _reconnectSheetTimer = nil;



    connection = newConnection;
    if (username)
        [connection setUsername:username];
    if (password)
        [connection setPassword:password];
    [connection setSession:self];
    [connection setRfbView:rfbView];
    [connection installMouseMovedTrackingRect];
    sshTunnel = [connection sshTunnel];

    _connectionStartDate = [[NSDate alloc] init];

    _reconnectWaiter = nil;
}

- (IBAction)showProfileManager:(id)sender
{
    [[ProfileManager sharedManager] showWindowWithProfile:
        [[server_ profile] profileName]];
}

@end
