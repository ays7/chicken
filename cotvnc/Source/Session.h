/* Copyright (C) 1998-2000  Helmut Maierhofer <helmut.maierhofer@chello.at>
 * Copyright 2011 Dustin Cartwright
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

#import <AppKit/AppKit.h>
#import "ConnectionWaiter.h"
#import "RemoteConnection.h"

@protocol IServerData;

@class FullScreenControlBarController;
@class RFBView;
@class SshTunnel;

typedef NS_ENUM(NSInteger, SessionScaleMode) {
    SessionScaleModeFitToWindow = 0,
    SessionScaleModeActualSize = 1,
};

@interface Session : NSObject <
#if MAC_OS_X_VERSION_MAX_ALLOWED >= 1060
NSNetServiceDelegate,NSWindowDelegate,
#endif
ConnectionWaiterDelegate>
{
    id<RemoteConnection> connection;
    IBOutlet __weak RFBView *rfbView;
    IBOutlet NSWindow    *window;
    id<IServerData> server_;
    NSString        *username;
    NSString        *password;
    SshTunnel       *sshTunnel;

    id      scrollView;
    id      newTitleField;
    IBOutlet NSPanel *newTitlePanel;
    NSString    *titleString;
    id      statisticField;

    NSSize _maxSize;

    BOOL	horizontalScroll;
    BOOL	verticalScroll;
    BOOL	_hasRestoredFrame;
    BOOL	_hasSetupWindow;
    BOOL	_enteringInitialFullscreen;
    BOOL	_suppressSetDesktopSizeOnWindowResize;
    SessionScaleMode _scaleMode;
    NSTitlebarAccessoryViewController *_scaleTitlebarAccessory;
    NSSegmentedControl *_scaleSegmentedControl;

    id optionPanel;
    id infoField;

    NSString *realDisplayName;
    NSString *host;

    IBOutlet NSPanel *passwordSheet;
    IBOutlet __weak NSTextField *passwordField;
    IBOutlet __weak NSTextField *authHeader;
    IBOutlet __weak NSTextField *authMessage;
    IBOutlet __weak NSButton *rememberNewPassword;

        // for reconnection attempts
    IBOutlet NSPanel                *_reconnectPanel;
    IBOutlet __weak NSProgressIndicator    *_reconnectIndicator;
    IBOutlet __weak NSTextField            *_reconnectReason;
    NSDate                          *_connectionStartDate;
    NSTimer                         *_reconnectSheetTimer;
    ConnectionWaiter                *_reconnectWaiter;
    NSArray                         *_nibTopLevelObjects;
    NSMutableArray                  *_companionWindows;
    FullScreenControlBarController  *_fullScreenBarController;
    NSMutableArray<FullScreenControlBarController *> *_companionFullScreenBarControllers;
    NSTimer                         *_pasteboardPollTimer;
}

- (id)initWithConnection:(id<RemoteConnection>)conn;
- (void)dealloc;

- (BOOL)viewOnly;
- (BOOL)isConnected;

- (void)setSize:(NSSize)size;
- (NSSize)preferredInitialDesktopSize;
- (void)setDisplayName:(NSString *)aName;
- (void)setupWindow;
- (NSWindow *)window;
- (NSString *)titleString;
- (id<IServerData>)server;
- (NSString *)serverProfileName;
- (NSString *)switcherDisplayTitle;
- (void)frameBufferUpdateComplete;
- (void)resize:(NSSize)size;

- (void)paste:(id)sender;
- (void)terminateConnection:(NSString*)aReason;
- (void)authenticationFailed:(NSString *)aReason;
- (BOOL)promptForRDPCredentialsWithTitle:(NSString *)title
                                 message:(NSString *)message
                         defaultUsername:(NSString *)defaultUser
                             outUsername:(NSString **)outUser
                             outPassword:(NSString **)outPassword
                             outRemember:(BOOL *)outRemember;
- (void)applyRDPCredentialsUsername:(NSString *)user
                           password:(NSString *)pwd
                           remember:(BOOL)remember;
- (void)rdpAuthenticationFailed:(NSString *)aReason lastUsername:(NSString *)lastUser;
- (void)rdpAuthenticationCancelled;
- (void)promptForPassword;
- (void)promptForUsernameAndPassword;
- (IBAction)reconnectWithNewPassword:(id)sender;
- (IBAction)dontReconnect:(id)sender;
- (IBAction)forceReconnect:(id)sender;
- (void)openNewTitlePanel:(id)sender;
- (void)setNewTitle:(id)sender;

- (IBAction)requestFrameBufferUpdate:(id)sender;
- (IBAction)setScaleFitToWindow:(id)sender;
- (IBAction)setScaleActualSize:(id)sender;

    //window delegate messages
- (void)windowDidBecomeKey:(NSNotification *)aNotification;
- (void)windowDidResignKey:(NSNotification *)aNotification;
- (void)windowDidDeminiaturize:(NSNotification *)aNotification;
- (void)windowDidMiniaturize:(NSNotification *)aNotification;
- (void)windowWillClose:(NSNotification *)aNotification;
- (void)windowDidResize:(NSNotification *)aNotification;
- (void)windowDidMove:(NSNotification *)aNotification;
- (void)windowDidChangeScreen:(NSNotification *)aNotification;
- (void)windowWillEnterFullScreen:(NSNotification *)aNotification;
- (void)windowDidEnterFullScreen:(NSNotification *)aNotification;
- (void)windowWillExitFullScreen:(NSNotification *)aNotification;
- (void)windowDidExitFullScreen:(NSNotification *)aNotification;
- (void)windowDidFailToEnterFullScreen:(NSWindow *)window;
- (NSRect)windowWillUseStandardFrame:(NSWindow *)sender defaultFrame:(NSRect)newFrame;

- (id<RemoteConnection>)connection;
- (BOOL)hasKeyWindow;
- (void)setFrameBufferUpdateSeconds:(float)seconds;

- (BOOL)useAllScreensActive;
- (BOOL)isInMultiMonitorFullScreen;
- (NSArray *)multiMonitorDescriptors;
- (NSSize)multiMonitorBoundingBoxSize;
- (void)invalidateDirtyRect:(NSRect)rect;
- (void)updateCursorOnCompanionViews:(NSCursor *)cursor;
- (NSPoint)rdpCoordinatesForViewPoint:(NSPoint)viewPoint inView:(NSView *)view;

@end
