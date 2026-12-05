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

#import "KeyChain.h"
#import "RFBConnectionManager.h"
#import "RFBConnection.h"
#import "AppDelegate.h"
#import "CommandLineConnection.h"
#import "ConnectionWaiter.h"
#import "DockConnection.h"
#import "KeyEquivalent.h"
#import "KeyEquivalentManager.h"
#import "ListenerController.h"
#import "PersistentServer.h"
#import "PrefController.h"
#import "ProfileManager.h"
#import "Profile.h"
#import "rfbproto.h"
#import "vncauth.h"
#import "ServerDataViewController.h"
#import "ServerFromPrefs.h"
#import "ServerStandAlone.h"
#import "ServerDataManager.h"
#import "Session.h"
#import "TouchBarController.h"

static NSString *kPrefs_LastHost_Key = @"RFBLastHost";

@implementation RFBConnectionManager

+ (id)sharedManager
{ 
	static id sInstance = nil;
	if ( ! sInstance )
	{
		sInstance = [[self alloc] initWithWindowNibName: @"ConnectionDialog"];
		NSParameterAssert( sInstance != nil );
		
		[sInstance wakeup];
		
		[[NSNotificationCenter defaultCenter] addObserver:sInstance
												 selector:@selector(applicationWillTerminate:)
													 name:NSApplicationWillTerminateNotification object:NSApp];
	}
	return sInstance;
}

- (void)applicationWillTerminate:(NSNotification *)notification
{
    /* We need to make sure than any changes to text fields get reflected in our
     * preferences before we quit. */
    [[self window] makeFirstResponder:nil];

    /* Also, during termination, ServerDataManager needs to save, but it needs
     * to hapeen after we make our changes. Thus, it is triggered here instead
     * of ServerDataManager having its own notification. */
    [[ServerDataManager sharedInstance] save];

	[[NSUserDefaults standardUserDefaults] synchronize];
}

- (void)reloadServerArray
{
    ServerDataManager   *manager = [ServerDataManager sharedInstance];
    mOrderedServerNames = [manager sortedServerNames];
}

- (void)wakeup
{
	// make sure our window is loaded
	[self window];
	[self setWindowFrameAutosaveName: @"login"];
	
	NSWindow *loginWindow = [self window];
	NSSize minSz = [loginWindow minSize];
	NSRect winFrame = [loginWindow frame];
	if (winFrame.size.width < minSz.width || winFrame.size.height < minSz.height) {
		CGFloat newW = MAX(winFrame.size.width, minSz.width);
		CGFloat newH = MAX(winFrame.size.height, minSz.height);
		winFrame.origin.y -= (newH - winFrame.size.height);
		winFrame.size = NSMakeSize(newW, newH);
		[loginWindow setFrame:winFrame display:NO];
	}
	
	mDisplayGroups = NO;
	mLaunchedByURL = NO;
	
	mOrderedServerNames = nil;
	[self reloadServerArray];
	
	mServerCtrler = [[ServerDataViewController alloc] init];

    signal(SIGPIPE, SIG_IGN);
    sessions = [[NSMutableArray alloc] init];
    [[ProfileManager sharedManager] wakeup];
    
	NSBox *serverCtrlerBox = [mServerCtrler box];
	[serverCtrlerBox removeFromSuperview];
    [mServerCtrler setSuperController: self];
	
    // figure out whether the size has changed in order to ease localization
    NSSize originalSize = [serverDataBoxLocal frame].size;
    NSSize newSize = [serverCtrlerBox frame].size;
    NSSize deltaSize = NSMakeSize( newSize.width - originalSize.width, newSize.height - originalSize.height );
    
	// I'm hardcoding the border so that I can use a real border at design time so it can be seen easily
    serverDataBoxLocal.transparent = true;
	//[serverDataBoxLocal setBorderType:NSNoBorder];
    [serverDataBoxLocal setFrameSize: newSize];
	[serverDataBoxLocal setContentView:serverCtrlerBox];
	
    // resize our window if necessary
    NSWindow *window = [serverDataBoxLocal window];
    NSRect oldFrame = [window frame];
    NSSize newFrameSize = {oldFrame.size.width + deltaSize.width, oldFrame.size.height + deltaSize.height };
    NSRect newFrame = { oldFrame.origin, newFrameSize };
    NSView *contentView = [window contentView];
    BOOL didAutoresize = [contentView autoresizesSubviews];
    [contentView setAutoresizesSubviews: NO];
    [window setFrame: newFrame display: NO];
    [contentView setAutoresizesSubviews: didAutoresize];

	[serverListBox removeFromSuperview];
    serverListBox.transparent = true;
	//[serverListBox setBorderType:NSNoBorder];
	[splitView addSubview:serverListBox];
	
	[serverGroupBox removeFromSuperview];
    serverGroupBox.transparent = true;
	//[serverGroupBox setBorderType:NSNoBorder];
	// we now own serverGroupBox and are responsible for releasing it
	
	[splitView adjustSubviews];

    connectionWaiter = nil;
    lockedSelection = -1;
    
    [[self window] setTouchBar:[self makeTouchBar]];
}

- (BOOL)runFromCommandLine
{
    NSProcessInfo *procInfo = [NSProcessInfo processInfo];
    NSArray *args = [procInfo arguments];
    unsigned long i, argCount = [args count];
    NSString *arg;
	
	ServerStandAlone* cmdlineServer = [[ServerStandAlone alloc] init];
    id<IServerData> savedServ = nil;
    BOOL listen = NO;
	
	// Check our arguments.  Args start at 0, which is the application name
	// so we start at 1.  arg count is the number of arguments, including
	// the 0th argument.
    for (i = 1; i < argCount; i++)
	{
		arg = [args objectAtIndex:i];
		
		if ([arg hasPrefix:@"-psn"])
		{
			// Called from the finder.  Do nothing.
			continue;
		}
        else if ([arg isEqualToString:@"-NSDocumentRevisionsDebugMode"])
        {
            // Used by XCode with argument YES or NO to flag that we're being debugged
            i++;
            continue;
        }
		else if ([arg hasPrefix:@"--PasswordFile"])
		{
			if (i + 1 >= argCount) [self cmdlineUsage];
			NSString *passwordFile = [args objectAtIndex:++i];
			char *decrypted_password = vncDecryptPasswdFromFile((char*)[passwordFile UTF8String]);
			if (decrypted_password == NULL)
			{
				NSLog(@"Cannot read password from file.");
				exit(1);
			} 
			else
			{
				[cmdlineServer setPassword: [NSString stringWithUTF8String:decrypted_password]];
				free(decrypted_password);
			}
		}
		else if ([arg isEqualToString:@"--FullScreen"])
			[cmdlineServer setFullscreen: YES];
		else if ([arg isEqualToString:@"--UseAllScreens"])
		{
			[cmdlineServer setFullscreen: YES];
			[cmdlineServer setUseAllScreens: YES];
		}
		else if ([arg isEqualToString:@"--UseRetina"])
			[cmdlineServer setUseRetina: YES];
		else if ([arg isEqualToString:@"--ViewOnly"])
			[cmdlineServer setViewOnly: YES];
		else if ([arg isEqualToString:@"--RDP"])
		{
			[cmdlineServer setRemoteProtocol:RemoteProtocolRDP];
			[cmdlineServer setPort:3389];
		}
		else if ([arg isEqualToString:@"--VNC"])
		{
			[cmdlineServer setRemoteProtocol:RemoteProtocolVNC];
			[cmdlineServer setPort:5900];
		}
		else if ([arg isEqualToString:@"--Username"])
		{
			if (i + 1 >= argCount) [self cmdlineUsage];
			NSString *user = [args objectAtIndex:++i];
			[cmdlineServer setUsername:user];
		}
		else if ([arg hasPrefix:@"--Display"])
		{
			if (i + 1 >= argCount) [self cmdlineUsage];
			int display = [[args objectAtIndex:++i] intValue];
			[cmdlineServer setDisplay: display];
		}
		else if ([arg hasPrefix:@"--Profile"])
		{
            ProfileManager *profileManager = [ProfileManager sharedManager];
			if (i + 1 >= argCount) [self cmdlineUsage];
			NSString *profileName = [args objectAtIndex:++i];
			if ( ! [profileManager profileWithNameExists: profileName] )
			{
				NSLog(@"Cannot find a profile with the given name: \"%@\".", profileName);
				exit(1);
			}
			Profile *profile = [profileManager profileNamed: profileName];
            if (profile)
                [cmdlineServer setProfile:profile];
		}
        else if ([arg isEqualToString:@"--Shared"])
            [cmdlineServer setShared:YES];
        else if ([arg isEqualToString:@"--Listen"])
            mRunningFromCommandLine = listen = YES;
		else if ([arg hasPrefix:@"-"])
			[self cmdlineUsage];
		else if ([arg hasPrefix:@"-?"] || [arg hasPrefix:@"-help"] || [arg hasPrefix:@"--help"])
			[self cmdlineUsage];
		else
		{
            savedServ = [[ServerDataManager sharedInstance] getServerWithName:arg];

            if (savedServ == nil)
            {
                if ([arg hasPrefix:@"rdp://"])
                {
                    NSURL *url = [NSURL URLWithString:arg];
                    if (url)
                    {
                        [cmdlineServer setRemoteProtocol:RemoteProtocolRDP];
                        [cmdlineServer setHost:[url host]];
                        [cmdlineServer setPort:[url port] ? [[url port] intValue] : 3389];
                        if ([url user])
                            [cmdlineServer setUsername:[[url user] stringByRemovingPercentEncoding]];
                        if ([url password])
                            [cmdlineServer setPassword:[url password]];
                    }
                    else
                    {
                        [cmdlineServer setHostAndPort:arg];
                    }
                }
                else if ([arg hasPrefix:@"vnc://"] || [arg hasPrefix:@"rfb://"])
                {
                    NSURL *url = [NSURL URLWithString:arg];
                    if (url)
                    {
                        [cmdlineServer setRemoteProtocol:RemoteProtocolVNC];
                        [cmdlineServer setHost:[url host]];
                        if ([url port])
                            [cmdlineServer setPort:[[url port] intValue]];
                        if ([url user])
                            [cmdlineServer setUsername:[[url user] stringByRemovingPercentEncoding]];
                        if ([url password])
                            [cmdlineServer setPassword:[url password]];
                    }
                    else
                    {
                        [cmdlineServer setHostAndPort:arg];
                    }
                }
                else
                {
                    [cmdlineServer setHostAndPort: arg];
                }
            }
			
			mRunningFromCommandLine = YES;
		} 
    }
	
	if ( mRunningFromCommandLine )
	{
        if (listen) {
            ListenerController *l = [ListenerController sharedController];
            [l listenFromCommandLineWithOptions: cmdlineServer];
        } else {
            id<IServerData> server = savedServ ? savedServ : cmdlineServer;
            if (savedServ && [cmdlineServer fullscreen]) {
                [savedServ setFullscreen:YES];
            }
            if (savedServ && [cmdlineServer useAllScreens]) {
                [savedServ setUseAllScreens:YES];
            }
            if (savedServ && [cmdlineServer useRetina]) {
                [savedServ setUseRetina:YES];
            }
            CommandLineConnection   *conn;

            conn = [[CommandLineConnection alloc] initWithServer:server];
            [(AppDelegate *)[NSApp delegate] addDockConnection:conn];
        }
        return YES;
	}
	return NO;
}

- (void)runNormally
{
    NSString* lastHostName = [[NSUserDefaults standardUserDefaults] objectForKey: kPrefs_LastHost_Key];

	if( nil != lastHostName )
        [self selectServerByName: lastHostName];
	[self selectedHostChanged];
	
	NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
	[nc addObserver: self 
		   selector: @selector(updateProfileList:) 
			   name: ProfileAddDeleteNotification 
			 object: nil];
	[nc addObserver: self 
		   selector: @selector(serverListDidChange:) 
			   name: ServerListChangeMsg 
			 object: nil];
	[nc addObserver: self
		   selector: @selector(networkScanStateDidChange:)
			   name: NetworkScanStateChangeMsg
			 object: nil];
	[nc addObserver: self
		   selector: @selector(serverShortcutsDidChange:)
			   name: ServerShortcutChangeMsg
			 object: nil];
	[nc addObserver: self
		   selector: @selector(serverShortcutsDidChange:)
			   name: KeyEquivalentsDidChangeNotification
			 object: nil];
	
	// So we can tell when the serverList finished changing
	[nc addObserver:self 
		   selector: @selector(cellTextDidEndEditing:) 
			   name: NSControlTextDidEndEditingNotification 
			 object: serverList];
	[nc addObserver:self 
		   selector: @selector(cellTextDidBeginEditing:) 
			   name: NSControlTextDidBeginEditingNotification 
			 object: serverList];

	[self showConnectionDialog: nil];
}

- (void)cmdlineUsage
{
    fprintf(stderr, "\nUsage: \"Chicken Fork\" [options] [host:port | rdp://... | vnc://...]\n\n");
    fprintf(stderr, "options:\n\n");
    fprintf(stderr, "--RDP\n");
    fprintf(stderr, "--VNC\n");
    fprintf(stderr, "--Username <username>\n");
    fprintf(stderr, "--PasswordFile <password-file>\n");
    fprintf(stderr, "--Profile <profile-name>\n");
    fprintf(stderr, "--Display <display-number>\n");
    fprintf(stderr, "--FullScreen\n");
    fprintf(stderr, "--UseAllScreens\n");
    fprintf(stderr, "--UseRetina\n");
    fprintf(stderr, "--Shared\n");
	fprintf(stderr, "--ViewOnly\n");
    fprintf(stderr, "--Listen\n");
    exit(1);
}

- (void)showNewConnectionDialog:(id)sender
{
	ServerDataViewController* viewCtrlr = [[ServerDataViewController alloc] initWithReleaseOnCloseOrConnect];
	
	ServerStandAlone* server = [[ServerStandAlone alloc] init];
	
	[viewCtrlr setServer:server];
	[[viewCtrlr window] makeKeyAndOrderFront:self];
}

- (void)showConnectionDialog: (id)sender
{
	[[self window] makeFirstResponder: serverListBox];
	[[self window] makeKeyAndOrderFront:self];
}

- (void)showProfileManager: (id)sender
{
    [mServerCtrler showProfileManager:sender];
}

- (NSString *)selectedServerName
{
    return [mOrderedServerNames objectAtIndex:[serverList selectedRow]];
}

- (id<IServerData>)selectedServer
{
	return [[ServerDataManager sharedInstance] getServerWithName:[self selectedServerName]];
}

// Selects a server by name. Returns whether or not it found the named server
- (BOOL)selectServerByName:(NSString *)aName
{
	NSEnumerator *serverEnumerator = [mOrderedServerNames objectEnumerator];
	int index = 0;
	NSString *name;

	while ( name = [serverEnumerator nextObject] )
	{
		if ( name && [name isEqualToString: aName] )
		{
            NSIndexSet  *set = [[NSIndexSet alloc] initWithIndex: index];
			[serverList selectRowIndexes: set byExtendingSelection: NO];

            if (lockedSelection >= 0)
                lockedSelection = index;
			return YES;
		}
		index++;
	}
    return NO;
}

- (void)selectedHostChanged
{	
	NSParameterAssert( mServerCtrler != nil );

	id<IServerData> selectedServer = [self selectedServer];
	[mServerCtrler setServer:selectedServer];
	
    [self setControlsEnabled:YES];
}

// Disable and enable controls. Controls are disabled during a connection
// attempt and enabled afterwords.
- (void)setControlsEnabled:(BOOL)enabled
{
    ServerBase  *server = [self selectedServer];

    lockedSelection = enabled ? -1 : [serverList selectedRow];

    [serverDeleteBtn setEnabled: enabled
            && [[ServerDataManager sharedInstance] saveableCount] > 1
                // can only delete servers which can be saved
            && [server isKindOfClass:[PersistentServer class]]];
    [serverAddBtn setEnabled: enabled];
}

// We're done with the connecting to a server with the dialog
- (void)connectionDone
{
    NSString    *host;

    host = [mOrderedServerNames objectAtIndex:[serverList selectedRow]];
    [[NSUserDefaults standardUserDefaults] setObject:host
                                              forKey:kPrefs_LastHost_Key];
    [[self window] orderOut:self];
}

- (NSString*)translateDisplayName:(NSString*)aName forHost:(NSString*)aHost
{
	/* change */
    NSDictionary* hostDictionaryList = [[PrefController sharedController] hostInfo];
    NSDictionary* hostDictionary = [hostDictionaryList objectForKey:aHost];
    NSDictionary* names = [hostDictionary objectForKey:@"NameTranslations"];
    NSString* news;
	
    if((news = [names objectForKey:aName]) == nil) {
        news = aName;
    }
    return news;
}

- (void)setDisplayNameTranslation:(NSString*)translation forName:(NSString*)aName forHost:(NSString*)aHost
{
    PrefController* prefController = [PrefController sharedController];
    NSMutableDictionary* hostDictionaryList, *hostDictionary, *names;

    hostDictionaryList = [[prefController hostInfo] mutableCopy];
    if(hostDictionaryList == nil) {
        hostDictionaryList = [NSMutableDictionary dictionary];
    }
    hostDictionary = [[hostDictionaryList objectForKey:aHost] mutableCopy];
    if(hostDictionary == nil) {
        hostDictionary = [NSMutableDictionary dictionary];
    }
    names = [[hostDictionary objectForKey:@"NameTranslations"] mutableCopy];
    if(names == nil) {
        names = [NSMutableDictionary dictionary];
    }
    [names setObject:translation forKey:aName];
    [hostDictionary setObject:names forKey:@"NameTranslations"];
    [hostDictionaryList setObject:hostDictionary forKey:aHost];
    [prefController setHostInfo:hostDictionaryList];
}

- (void)removeConnection:(id)aConnection
{
    id keepAlive = aConnection;
    (void)keepAlive;
    [sessions removeObject:aConnection];
    [[NSNotificationCenter defaultCenter] postNotificationName:cotvncTouchBarNeedsUpdateNotification object:nil];
	if ( 0 == [sessions count] ) {
        if ( mRunningFromCommandLine ) 
            [NSApp terminate:self];
        else
            [self showConnectionDialog:nil];
    }
}

/* Creates a connection from an already connected file handle */
- (BOOL)createConnectionWithFileHandle:(NSFileHandle*)file server:(id<IServerData>) server
{
	/* change */
    RFBConnection* theConnection;

    theConnection = [[RFBConnection alloc] initWithFileHandle:file server:server];
    if(theConnection) {
        [self successfulConnection:theConnection];
        return YES;
    }
    else {
        return NO;
    }
}

/* Registers a successful connection using an already-created connection
 * object. */
- (void)successfulConnection: (id<RemoteConnection>)theConnection
{
    Session *sess = [[Session alloc] initWithConnection:theConnection];
    [sessions addObject:sess];
    [[NSNotificationCenter defaultCenter] postNotificationName:cotvncTouchBarNeedsUpdateNotification object:nil];
}

- (IBAction)addServer:(id)sender
{
	ServerDataManager *serverDataManager = [ServerDataManager sharedInstance];
	id<IServerData> newServer = [serverDataManager createServerByName:NSLocalizedString(@"RFBDefaultServerName", nil)];
	NSString *newName = [newServer name];
	NSParameterAssert( newName != nil );
	
	[self reloadServerArray];
	
    [self selectServerByName: newName];
}

- (IBAction)deleteSelectedServer:(id)sender
{
	[[ServerDataManager sharedInstance] removeServer:[self selectedServer]];
	
	[self reloadServerArray];
}

- (void)windowWillClose:(NSNotification *)aNotification
{
    [[NSUserDefaults standardUserDefaults] synchronize];
}

- (void)applicationDidBecomeActive:(NSNotification *)aNotification
{
    if ([[NSApp windows] count] == 0) {
        [[self window] makeKeyAndOrderFront:self];
    }
}

- (void)cellTextDidEndEditing:(NSNotification *)notif {
    [self selectedHostChanged];
}

- (void)cellTextDidBeginEditing:(NSNotification *)notif {
    [self selectedHostChanged];
}



- (NSUInteger)numberOfRowsInTableView:(NSTableView *)aTableView
{
	if( serverList == aTableView )
	{
		return [mOrderedServerNames count];
	}
	else if( groupList == aTableView )
	{
		return [[ServerDataManager sharedInstance] groupCount];
	}
	
	return 0;
}

- (id)tableView:(NSTableView *)aTableView objectValueForTableColumn:(NSTableColumn *)aTableColumn row:(int)rowIndex
{
	if( serverList == aTableView )
	{
		NSString *name = [mOrderedServerNames objectAtIndex:rowIndex];
		if ([[aTableColumn identifier] isEqualToString:@"shortcut"])
		{
			id<IServerData> server = [[ServerDataManager sharedInstance] getServerWithName:name];
			if (server && [server respondsToSelector:@selector(shortcutEnabled)] && [server shortcutEnabled])
			{
				return [server shortcutDisplayString] ?: @"";
			}
			return @"";
		}
		return name;
	}
	else if( groupList == aTableView )
	{
		// note - this isn't very efficient - jason
		return [[[[ServerDataManager sharedInstance] getGroupNameEnumerator] allObjects] objectAtIndex:rowIndex];
	}
	
	return NULL;	
}

- (BOOL)tableView:(NSTableView *)aTableView shouldEditTableColumn:(NSTableColumn *)tableColumn row:(int)row
{
    if (lockedSelection != -1)
        return NO;

	if( serverList == aTableView )
	{
		if ([[tableColumn identifier] isEqualToString:@"shortcut"])
		{
			return NO;
		}
		id<IServerData> server = [[ServerDataManager sharedInstance] getServerWithName:[mOrderedServerNames objectAtIndex:row]];
		
		return [server doYouSupport:EDIT_NAME];
	}
	else if( groupList == aTableView )
	{
		return NO;
	}
	
	return NO;	
}

- (void)tableView:(NSTableView *)aTableView willDisplayCell:(id)aCell forTableColumn:(NSTableColumn *)aTableColumn row:(NSInteger)rowIndex
{
	if (aTableView != serverList || ![[aTableColumn identifier] isEqualToString:@"shortcut"]) {
		return;
	}
	if (![aCell isKindOfClass:[NSTextFieldCell class]]) {
		return;
	}
	NSTextFieldCell *textCell = (NSTextFieldCell *)aCell;
	if (rowIndex < 0 || rowIndex >= (NSInteger)[mOrderedServerNames count]) {
		return;
	}
	NSString *name = [mOrderedServerNames objectAtIndex:(NSUInteger)rowIndex];
	id<IServerData> server = [[ServerDataManager sharedInstance] getServerWithName:name];
	NSString *conflict = [[ServerDataManager sharedInstance] conflictDescriptionForServer:server];
	if (conflict) {
		[textCell setTextColor:[NSColor systemRedColor]];
		[textCell setFont:[NSFont boldSystemFontOfSize:[NSFont smallSystemFontSize]]];
	} else {
		BOOL selected = (rowIndex == [aTableView selectedRow]);
		[textCell setTextColor:(selected ? [NSColor alternateSelectedControlTextColor] : [NSColor secondaryLabelColor])];
		[textCell setFont:[NSFont systemFontOfSize:[NSFont smallSystemFontSize]]];
	}
}

- (NSString *)tableView:(NSTableView *)aTableView toolTipForCell:(NSCell *)aCell rect:(NSRectPointer)rect tableColumn:(NSTableColumn *)aTableColumn row:(NSInteger)row mouseLocation:(NSPoint)mouseLocation
{
	if (aTableView != serverList || ![[aTableColumn identifier] isEqualToString:@"shortcut"]) {
		return nil;
	}
	if (row < 0 || row >= (NSInteger)[mOrderedServerNames count]) {
		return nil;
	}
	NSString *name = [mOrderedServerNames objectAtIndex:(NSUInteger)row];
	id<IServerData> server = [[ServerDataManager sharedInstance] getServerWithName:name];
	return [[ServerDataManager sharedInstance] conflictDescriptionForServer:server];
}

- (BOOL)tableView:(NSTableView *)aTableView shouldSelectRow:(int)row
{
    // prevent the user from changing the selection during a connection attempt
    return lockedSelection == -1 || lockedSelection == row;
}

- (void)afterSort:(id<IServerData>)server
{
	[[self window] makeFirstResponder:[self window]];
	
	[self reloadServerArray];
	
    [self selectServerByName: [server name]];
}

- (void)tableView:(NSTableView *)aTableView setObjectValue:(id)object forTableColumn:(NSTableColumn *)tableColumn row:(int)row
{
	if( serverList == aTableView )
	{
		NSString* serverName = object;
		PersistentServer *server = [[ServerDataManager sharedInstance] getServerWithName:[mOrderedServerNames objectAtIndex:row]];
		
		if( NO == [serverName isEqualToString:[server name]] )
		{
			[[self window] makeFirstResponder:[self window]];
			[server setName:serverName];
			
			// This insanity overrides the default select next behavior in the table
			[self performSelector:@selector(afterSort:) withObject:server afterDelay:0.0];
		}
	}
}

- (void)tableViewSelectionDidChange:(NSNotification *)aNotification
{
	NSTableView *view = [aNotification object];
	if( serverList == view )
	{
		[self selectedHostChanged];
	}
	else if( groupList == view )
	{
		[serverList reloadData];
	}
}

- (void)updateProfileList:(NSNotification*)notification
{
	[mServerCtrler updateView: notification];
}

- (void)serverListDidChange:(NSNotification*)notification
{
    NSString    *name = [self selectedServerName];
	[self reloadServerArray];
	[serverList reloadData];
    if (![self selectServerByName:name])
        [self selectedHostChanged];
    [[NSNotificationCenter defaultCenter] postNotificationName:cotvncTouchBarNeedsUpdateNotification object:nil];
}

- (void)displayGroups:(bool)display
{
	if( display != mDisplayGroups )
	{
		mDisplayGroups = display;
		
		if( display )
		{
			[splitView addSubview:serverGroupBox positioned:NSWindowBelow relativeTo:serverListBox];
		}
		else
		{	
			[serverGroupBox removeFromSuperview];
		}
		
		[splitView adjustSubviews];
	}
}

- (void)setFrontWindowUpdateInterval: (NSTimeInterval)interval
{
	NSEnumerator *enumerator = [sessions objectEnumerator];
    Session      *session;
	
	while (session = [enumerator nextObject]) {
		if ([session hasKeyWindow]) {
			[session setFrameBufferUpdateSeconds: interval];
			break;
		}
	}
}

- (void)setOtherWindowUpdateInterval: (NSTimeInterval)interval
{
	NSEnumerator *enumerator = [sessions objectEnumerator];
    Session      *session;
	
	while (session = [enumerator nextObject]) {
		if (![session hasKeyWindow]) {
			[session setFrameBufferUpdateSeconds: interval];
		}
	}
}

- (BOOL)launchedByURL
{
	return mLaunchedByURL;
}

- (void)setLaunchedByURL:(bool)launchedByURL
{
	mLaunchedByURL = launchedByURL;
}

- (NSArray *)sessions
{
    return [NSArray arrayWithArray:sessions];
}

- (NSTouchBar *)makeTouchBar
{
    return [[TouchBarController sharedController] makeTouchBar];
}

- (void)serverShortcutsDidChange:(NSNotification *)notification
{
	[serverList reloadData];
}

- (void)activateSession:(Session *)session
{
    if (!session || ![session isConnected]) {
        return;
    }
    NSWindow *targetWindow = [session window];
    if (targetWindow) {
        if ([targetWindow isMiniaturized]) {
            [targetWindow deminiaturize:nil];
        }
        [targetWindow makeKeyAndOrderFront:nil];
        [NSApp activateIgnoringOtherApps:YES];
    }
}

- (void)activateOrConnectServer:(id<IServerData>)server
{
    if (!server) {
        return;
    }

    NSString *serverName = [server name];
    Session *activeSession = [[TouchBarController sharedController] activeSessionForServerName:serverName];
    if (activeSession && [activeSession window]) {
        [self activateSession:activeSession];
        return;
    }

    if ([[self window] isVisible] && ![mServerCtrler isConnecting] && [self selectServerByName:serverName]) {
        [self selectedHostChanged];
        [mServerCtrler connectToServer:nil];
        return;
    }

    AppDelegate *appDelegate = (AppDelegate *)[NSApp delegate];
    if (![appDelegate hasPendingDockConnectionForServer:server]) {
        DockConnection *conn = [[DockConnection alloc] initWithServer:server];
        [appDelegate addDockConnection:conn];
    }
}

- (BOOL)performConnectionShortcutWithEvent:(NSEvent *)event
{
    NSEventModifierFlags mods = 0;
    NSString *chars = [KeyEquivalent canonicalCharactersForEvent:event normalizedModifiers:&mods];
    if (![KeyEquivalent isAcceptableShortcutCharacters:chars modifiers:mods]) {
        return NO;
    }

    NSArray<id<IServerData>> *matches = [[ServerDataManager sharedInstance] serversMatchingShortcutCharacters:chars
                                                                                                  modifiers:mods
                                                                                            excludingServer:nil];
    if ([matches count] == 0) {
        return NO;
    }

    if ([event isARepeat]) {
        return YES;
    }

    id<IServerData> target = nil;
    if ([matches count] == 1) {
        target = [matches objectAtIndex:0];
    } else {
        NSWindow *keyWindow = [NSApp keyWindow];
        NSUInteger currentMatchIdx = NSNotFound;
        for (NSUInteger i = 0; i < [matches count]; i++) {
            id<IServerData> candidate = [matches objectAtIndex:i];
            Session *sess = [[TouchBarController sharedController] activeSessionForServerName:[candidate name]];
            if (sess && [sess window] == keyWindow) {
                currentMatchIdx = i;
                break;
            }
        }
        if (currentMatchIdx != NSNotFound) {
            target = [matches objectAtIndex:(currentMatchIdx + 1) % [matches count]];
        } else {
            for (id<IServerData> candidate in matches) {
                Session *sess = [[TouchBarController sharedController] activeSessionForServerName:[candidate name]];
                if (sess && [sess window]) {
                    target = candidate;
                    break;
                }
            }
            if (!target) {
                target = [matches objectAtIndex:0];
            }
        }
    }

    [self activateOrConnectServer:target];
    return YES;
}

- (void)connectToSavedServerByName:(NSString *)serverName
{
    Session *activeSession = [[TouchBarController sharedController] activeSessionForServerName:serverName];
    if (activeSession && [activeSession window]) {
        [self activateSession:activeSession];
        return;
    }
    
    if ([self selectServerByName:serverName]) {
        [self selectedHostChanged];
        [mServerCtrler connectToServer:nil];
    }
}

- (IBAction)scanNetwork:(id)sender
{
    ServerDataManager *sdm = [ServerDataManager sharedInstance];
    if ([sdm isNetworkScanning]) {
        [sdm stopNetworkScan];
        return;
    }

    NSDictionary *info = [sdm localSubnetsInfo];
    NSArray *cidrs = info[@"cidrs"];
    NSInteger totalHosts = [info[@"totalHosts"] integerValue];
    BOOL needsConfirm = [info[@"needsConfirmation"] boolValue];

    if (cidrs.count == 0 || totalHosts <= 0) {
        NSAlert *alert = [[NSAlert alloc] init];
        [alert setMessageText:NSLocalizedString(@"NoLocalSubnetsTitle", nil)];
        [alert setInformativeText:NSLocalizedString(@"NoLocalSubnetsBody", nil)];
        [alert beginSheetModalForWindow:[self window] completionHandler:nil];
        return;
    }

    if (needsConfirm) {
        NSAlert *alert = [[NSAlert alloc] init];
        [alert setMessageText:NSLocalizedString(@"ScanLargeSubnetTitle", nil)];
        [alert setInformativeText:[NSString stringWithFormat:NSLocalizedString(@"ScanLargeSubnetBody", nil),
                                   [cidrs componentsJoinedByString:@", "], (long)totalHosts]];
        [alert addButtonWithTitle:NSLocalizedString(@"ScanButton", nil)];
        [alert addButtonWithTitle:NSLocalizedString(@"Cancel", nil)];
        [alert beginSheetModalForWindow:[self window] completionHandler:^(NSModalResponse returnCode) {
            if (returnCode == NSAlertFirstButtonReturn) {
                [sdm startNetworkScan];
            }
        }];
        return;
    }

    [sdm startNetworkScan];
}

- (void)networkScanStateDidChange:(NSNotification *)notification
{
    BOOL scanning = [[ServerDataManager sharedInstance] isNetworkScanning];
    [serverScanBtn setTitle:scanning ? NSLocalizedString(@"StopButton", nil) : NSLocalizedString(@"ScanButton", nil)];
    if (scanning) {
        [serverScanSpinner startAnimation:nil];
    } else {
        [serverScanSpinner stopAnimation:nil];
    }

    NSString *errorMsg = notification.userInfo[@"error"];
    if (errorMsg.length > 0) {
        NSAlert *alert = [[NSAlert alloc] init];
        [alert setMessageText:NSLocalizedString(@"NetworkScanTitle", nil)];
        [alert setInformativeText:errorMsg];
        [alert beginSheetModalForWindow:[self window] completionHandler:nil];
    }
}

@end
