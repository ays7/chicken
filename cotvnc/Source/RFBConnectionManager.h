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

#import <AppKit/AppKit.h>
#import "ServerDataViewController.h"

@class Profile, ProfileManager;
@class RFBConnection;
@class ServerDataViewController;
@class Session;
@protocol IServerData;


@interface RFBConnectionManager : NSWindowController
{
	IBOutlet __weak NSTableView *serverList;
	IBOutlet __weak NSTableView *groupList;
	IBOutlet __weak NSBox *serverDataBoxLocal;
	IBOutlet NSBox *serverListBox;
	IBOutlet NSBox *serverGroupBox;
	IBOutlet __weak NSSplitView *splitView;
    IBOutlet __weak NSButton *serverDeleteBtn;
    IBOutlet __weak NSButton *serverAddBtn;
    IBOutlet __weak NSButton *serverScanBtn;
    IBOutlet __weak NSProgressIndicator *serverScanSpinner;
    NSMutableArray*	sessions;
	ServerDataViewController* mServerCtrler;
	BOOL mDisplayGroups;
	BOOL mRunningFromCommandLine;
	BOOL mLaunchedByURL;
	NSArray* mOrderedServerNames;

    ConnectionWaiter    *connectionWaiter;
    NSInteger lockedSelection;
}

+ (id)sharedManager;

- (void)wakeup;
- (BOOL)runFromCommandLine;
- (void)runNormally;

- (void)showNewConnectionDialog: (id)sender;
- (void)showConnectionDialog: (id)sender;

- (void)removeConnection:(id)aConnection;
- (void)cmdlineUsage;

- (void)selectedHostChanged;

- (void)setControlsEnabled:(BOOL)enabled;
- (void)connectionDone;

- (NSString*)translateDisplayName:(NSString*)aName forHost:(NSString*)aHost;
- (void)setDisplayNameTranslation:(NSString*)translation forName:(NSString*)aName forHost:(NSString*)aHost;

#import "RemoteConnection.h"

- (BOOL)createConnectionWithFileHandle:(NSFileHandle*)file 
    server:(id<IServerData>) server;
- (void)successfulConnection: (id<RemoteConnection>)theConnection;

- (IBAction)addServer:(id)sender;
- (IBAction)deleteSelectedServer:(id)sender;
- (IBAction)scanNetwork:(id)sender;



- (void)serverListDidChange:(NSNotification*)notification;

- (id<IServerData>)selectedServer;
- (BOOL)selectServerByName:(NSString *)aName;

- (void)displayGroups:(bool)display;

- (void)setFrontWindowUpdateInterval: (NSTimeInterval)interval;
- (void)setOtherWindowUpdateInterval: (NSTimeInterval)interval;

- (BOOL)launchedByURL;
- (void)setLaunchedByURL:(bool)launchedByURL;

- (NSArray *)sessions;
- (void)activateSession:(Session *)session;
- (void)connectToSavedServerByName:(NSString *)serverName;
- (void)activateOrConnectServer:(id<IServerData>)server;
- (BOOL)performConnectionShortcutWithEvent:(NSEvent *)event;
- (NSTouchBar *)makeTouchBar;

@end
