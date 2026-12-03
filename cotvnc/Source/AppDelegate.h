//
//  AppDelegate.h
//  Chicken of the VNC
//
//  Created by Jason Harris on 8/18/04.
//  Copyright 2004 Geekspiff. All rights reserved.
//

#import <Cocoa/Cocoa.h>

@class DockConnection;
@protocol IServerData;

@interface AppDelegate : NSObject <NSApplicationDelegate, NSMenuItemValidation> {
    NSMutableArray      *dockConnections;
}

@property (nonatomic, weak) IBOutlet NSTextField *mInfoVersionNumber;

- (IBAction)showPreferences: (id)sender;
- (IBAction)showNewConnectionDialog:(id)sender;
- (IBAction)showConnectionDialog: (id)sender;
- (IBAction)showListenerDialog: (id)sender;
- (IBAction)showProfileManager: (id)sender;
- (IBAction)showHelp: (id)sender;
- (IBAction)setDiagnosticLogLevel:(id)sender;
- (IBAction)toggleFullScreenControlBar:(id)sender;



- (NSMenu *)applicationDockMenu:(NSApplication *)sender;
- (void)addDockConnection:(DockConnection *)conn;
- (void)removeDockConnection:(DockConnection *)conn;
- (BOOL)hasPendingDockConnectionForServer:(id<IServerData>)server;

@end
