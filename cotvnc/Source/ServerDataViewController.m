//
//  ServerDataViewController.m
//  Chicken of the VNC
//
//  Created by Jared McIntyre on Sun May 1 2004.
//
// This program is free software; you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published by
// the Free Software Foundation; either version 2 of the License, or
// (at your option) any later version.
//
// This program is distributed in the hope that it will be useful,
// but WITHOUT ANY WARRANTY; without even the implied warranty of
// MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
// GNU General Public License for more details.
//
// You should have received a copy of the GNU General Public License
// along with this program; if not, write to the Free Software
// Foundation, Inc., 59 Temple Place, Suite 330, Boston, MA  02111-1307  USA
//


#import "ServerDataViewController.h"
#import "AppDelegate.h"
#import "ConnectionWaiter.h"
#import "IServerData.h"
#import "KeyEquivalentManager.h"
#import "ProfileDataManager.h"
#import "ProfileManager.h"
#import "RFBConnectionManager.h"
#import "ServerBase.h"
#import "ServerDataManager.h"
#import "ServerStandAlone.h"
#import "ServerFromPrefs.h"
#import "SshWaiter.h"

#define DISPLAY_MAX 50 // numbers >= this are interpreted as a port

@implementation ServerDataViewController

- (id)init
{
	if (self = [super init])
	{
		NSArray *tlo = nil;
		[NSBundle.mainBundle loadNibNamed:@"ServerDisplay" owner:self topLevelObjects:&tlo];
		for (id obj in tlo) {
			if ([obj isKindOfClass:[NSWindow class]])
				[(NSWindow *)obj setReleasedWhenClosed:NO];
		}
		topLevelObjects = tlo;
		
		selfTerminate = NO;
		removedSaveCheckbox = NO;
		
		[connectIndicatorText setStringValue:@""];
		[box setTransparent:YES];

        connectionWaiter = nil;
		
		[self loadProfileIntoView];
		
		[shortcutRecorder setDelegate:self];
		[useShortcut setTitle:NSLocalizedString(@"ConnectionShortcutLabel", nil)];
		[useShortcut setToolTip:NSLocalizedString(@"ConnectionShortcutTooltip", nil)];
		[shortcutConflictLabel setHidden:YES];
		[shortcutConflictLabel setStringValue:@""];
		
		NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
		[nc addObserver:self
		       selector:@selector(updateProfileView:)
		           name:ProfileListChangeMsg
		         object:(id)[ProfileDataManager sharedInstance]];
		[nc addObserver:self
		       selector:@selector(shortcutEnvironmentChanged:)
		           name:ServerShortcutChangeMsg
		         object:nil];
		[nc addObserver:self
		       selector:@selector(shortcutEnvironmentChanged:)
		           name:ServerListChangeMsg
		         object:nil];
		[nc addObserver:self
		       selector:@selector(shortcutEnvironmentChanged:)
		           name:KeyEquivalentsDidChangeNotification
		         object:nil];
	}
	
	return self;
}

- (id)initWithServer:(id<IServerData>)server
{
	if (self = [self init])
	{
		[self setServer:server];
	}
	
	return self;
}

static NSMutableSet *sSelfTerminatingControllers = nil;

- (id)initWithReleaseOnCloseOrConnect
{
	if (self = [self init])
	{
		selfTerminate = YES;
		if (!sSelfTerminatingControllers)
			sSelfTerminatingControllers = [[NSMutableSet alloc] init];
		[sSelfTerminatingControllers addObject:self];
		
		[[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(windowClose:)
                                                     name:NSWindowWillCloseNotification
                                                   object:(id)[self window]];
	}
	
	return self;
}

- (void)dealloc
{
    [connectionWaiter cancel];
	[[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)setServer:(id<IServerData>)server
{
	if( nil != mServer )
	{
		[[NSNotificationCenter defaultCenter] removeObserver:self
														name:ServerChangeMsg
													  object:(id)mServer];
	}
	
	mServer = server;
    hostAutoFilledLocalhost = NO;
	[[NSNotificationCenter defaultCenter] addObserver:self
											 selector:@selector(updateView:)
												 name:ServerChangeMsg
											   object:(id)mServer];
	
	[self updateView:nil];
}
	
- (void)layoutForProtocol:(RemoteProtocol)proto
{
    BOOL isRDP = (proto == RemoteProtocolRDP);
    [display setHidden:isRDP];
    [displayLabel setHidden:isRDP];
    [displayDescription setHidden:isRDP];
    [shared setHidden:isRDP];
    [useAllScreens setHidden:!isRDP];
    [useRetina setHidden:!isRDP];
    [rdpScaleLabel setHidden:!isRDP];
    [rdpScalePopup setHidden:!isRDP];

    NSRect f;
#define SET_POS(v, yVal) do { if (v) { f = [v frame]; f.origin.y = (yVal); [v setFrame:f]; } } while(0)
    SET_POS(username, isRDP ? 353 : 321);
    SET_POS(usernameLabel, isRDP ? 355 : 323);
    SET_POS(password, isRDP ? 323 : 291);
    SET_POS(passwordLabel, isRDP ? 326 : 294);
    SET_POS(rememberPwd, isRDP ? 299 : 267);
    SET_POS(profilePopup, isRDP ? 269 : 237);
    SET_POS(profileLabel, isRDP ? 276 : 244);
    SET_POS(viewOnly, isRDP ? 237 : 205);
    SET_POS(shared, 184);
    SET_POS(fullscreen, isRDP ? 216 : 163);
    SET_POS(useAllScreens, 194);
    SET_POS(useRetina, 172);
    SET_POS(rdpScaleLabel, 150);
    SET_POS(rdpScalePopup, 147);
    SET_POS(useSshTunnel, isRDP ? 124 : 138);
    SET_POS(sshHost, isRDP ? 98 : 110);
    SET_POS(sshHostLabel, isRDP ? 103 : 115);
    SET_POS(useShortcut, 72);
    SET_POS(shortcutRecorder, 70);
    SET_POS(shortcutConflictLabel, 52);
#undef SET_POS

    [hostName setNextKeyView: isRDP ? username : display];
    [display setNextKeyView: username];
    [username setNextKeyView: password];
    [password setNextKeyView: rememberPwd];
    [rememberPwd setNextKeyView: profilePopup];
    [profilePopup setNextKeyView: viewOnly];
    [viewOnly setNextKeyView: isRDP ? fullscreen : shared];
    [shared setNextKeyView: fullscreen];
    if (isRDP) {
        if ([mServer fullscreen]) {
            [fullscreen setNextKeyView: useAllScreens];
            [useAllScreens setNextKeyView: useRetina];
        } else {
            [fullscreen setNextKeyView: useRetina];
        }
        if ([mServer useRetina]) {
            [useRetina setNextKeyView: rdpScalePopup];
            [rdpScalePopup setNextKeyView: useSshTunnel];
        } else {
            [useRetina setNextKeyView: useSshTunnel];
        }
    } else {
        [fullscreen setNextKeyView: useSshTunnel];
    }
    [useSshTunnel setNextKeyView: [useSshTunnel state] ? sshHost : useShortcut];
    [sshHost setNextKeyView: useShortcut];
    [useShortcut setNextKeyView: [useShortcut state] ? (NSView *)shortcutRecorder : (NSView *)connectBtn];
    [shortcutRecorder setNextKeyView: connectBtn];
}

- (void)updateView:(id)notification
{	
	// Set properties in dialog box
    if (mServer != nil)
	{
        RemoteProtocol proto = [mServer remoteProtocol];
        [protocolControl setSelectedSegment:(NSInteger)proto];
        [self layoutForProtocol:proto];

        [protocolControl setEnabled: YES];
        [username setEnabled: YES];
		[hostName setEnabled: YES];
		[password setEnabled: YES];
		[shared setEnabled: (proto == RemoteProtocolVNC)];
		[profilePopup setEnabled: YES];

        int port = [mServer port];
        NSString *str = nil;

        if( NO == removedSaveCheckbox && NO == [mServer respondsToSelector:@selector(setAddToServerListOnConnect:)] )
		{
            [self setSaveCheckboxIsVisible: NO];
		}
		
        if (proto == RemoteProtocolRDP) {
            if (port > 0 && port != 3389) {
                NSString *host = [mServer host] ? [mServer host] : @"";
                NSRange colon = [host rangeOfString:@":"];
                NSString *fmt = colon.location == NSNotFound ? @"%@:%d" : @"[%@]:%d";
                [hostName setStringValue:[NSString stringWithFormat:fmt, host, port]];
            } else {
                [hostName setStringValue:[mServer host] ? [mServer host] : @""];
            }
            [display setStringValue:@""];
            [displayDescription setStringValue:@""];
        } else {
            if (port >= 0 && port < DISPLAY_MAX) {
                // Low port numbers have to be encoded as host:port so they won't be
                // interpreted as display numbers
                NSString *host = [mServer host] ? [mServer host] : @"";
                NSRange  colon = [host rangeOfString:@":"];
                NSString *fmt;
                NSString *hostAndPort;

                fmt = colon.location == NSNotFound ? @"%@:%d" : @"[%@]:%d";
                hostAndPort = [NSString stringWithFormat:fmt, host, port];
                [hostName setStringValue:hostAndPort];
                [display setStringValue:@" "];
                [display setEnabled:NO];
                str = [NSString stringWithFormat:NSLocalizedString(@"PortNum", nil),
                        port];
            } else {
                [hostName setStringValue:[mServer host] ? [mServer host] : @""];
                if (port < 0) { // port is not yet known for Rendezvous servers
                    [display setStringValue:@" "];
                    str = @"";
                } else if (port >= PORT_BASE && port < PORT_BASE + DISPLAY_MAX) {
                    NSString    *fmt = NSLocalizedString(@"DisplayIsPort", nil);

                    [display setIntValue:port - PORT_BASE];
                    str = [NSString stringWithFormat:fmt, port - PORT_BASE, port];
                } else {
                    [display setIntValue:port];
                    str = [NSString stringWithFormat:NSLocalizedString(@"PortNum", nil),
                            port];
                }
                [display setEnabled:[mServer doYouSupport:EDIT_PORT]];
            }
            [displayDescription setStringValue:str];
        }

        [username setStringValue:[mServer username] ? [mServer username] : @""];

            /* It's important to do password before rememberPwd so that
             * the latter will reflect a failure to retrieve the
             * passsword from the key chain. */
        [password setStringValue:[mServer password] ? [mServer password] : @""];
        [rememberPwd setIntValue:[mServer rememberPassword]];
        [shared setIntValue:[mServer shared]];

		[viewOnly setIntValue:[mServer viewOnly]];
		[fullscreen setIntValue:[mServer fullscreen]];
		[useAllScreens setIntValue:[mServer useAllScreens]];
		[useRetina setIntValue:[mServer useRetina]];
		if (![rdpScalePopup selectItemWithTag:[mServer rdpScaleFactor]]) {
			[rdpScalePopup selectItemWithTag:0];
		}
		[self setProfilePopupToProfile: [mServer profile]];
        if ([mServer sshHost] == nil) {
            [useSshTunnel setIntValue:NO];
            [sshHost setStringValue:@""];
        } else {
            [useSshTunnel setIntValue:YES];
            [sshHost setStringValue:[mServer sshString]];
        }
		
		[hostName    setEnabled: [mServer doYouSupport:EDIT_ADDRESS]];
		[password    setEnabled: [mServer doYouSupport:EDIT_PASSWORD]];
		[rememberPwd setEnabled: [mServer respondsToSelector:@selector(setRememberPassword:)]];
        [useSshTunnel setEnabled: YES];
        [sshHost     setEnabled: [mServer sshHost] != nil];
		[connectBtn  setEnabled: [mServer doYouSupport:CONNECT]];

        [viewOnly setEnabled: YES];
        [fullscreen setEnabled: YES];
        [useAllScreens setEnabled:(proto == RemoteProtocolRDP && [mServer fullscreen])];
        [useRetina setEnabled:(proto == RemoteProtocolRDP)];
        [rdpScaleLabel setEnabled:(proto == RemoteProtocolRDP && [mServer useRetina])];
        [rdpScalePopup setEnabled:(proto == RemoteProtocolRDP && [mServer useRetina])];

        BOOL canConfigureShortcut = removedSaveCheckbox || ([save state] == NSControlStateValueOn);
        BOOL scEnabled = [mServer shortcutEnabled];
        [useShortcut setState:(scEnabled ? NSControlStateValueOn : NSControlStateValueOff)];
        [useShortcut setEnabled:canConfigureShortcut];
        [shortcutRecorder setShortcutCharacters:[mServer shortcutCharacters] modifiers:[mServer shortcutModifiers]];
        [shortcutRecorder setEnabled:(canConfigureShortcut && scEnabled)];
        [self refreshShortcutConflictState];

    }
	else
	{
        [protocolControl setEnabled: NO];
        [username setEnabled: NO];
		[hostName setEnabled: NO];
		[password setEnabled: NO];
		[rememberPwd setEnabled: NO];
		[display setEnabled: NO];
		[shared setEnabled: NO];
		[fullscreen setEnabled: NO];
		[useAllScreens setEnabled: NO];
		[useRetina setEnabled: NO];
		[rdpScaleLabel setEnabled: NO];
		[rdpScalePopup setEnabled: NO];
		[profilePopup setEnabled: NO];
		[connectBtn setEnabled: NO];
        [useSshTunnel setEnabled: NO];
        [sshHost setEnabled: NO];
        [useShortcut setEnabled: NO];
        [shortcutRecorder setEnabled: NO];

        [username setStringValue:@""];
		[hostName setStringValue:@""];
		[password setStringValue:@""];
		[rememberPwd setIntValue:0];
		[display setStringValue:@""];
		[shared setIntValue:0];
		[fullscreen setIntValue:0];
		[useAllScreens setIntValue:0];
		[useRetina setIntValue:0];
		[rdpScalePopup selectItemWithTag:0];

		[viewOnly setIntValue:0];
        [useSshTunnel setIntValue:0];
        [sshHost setStringValue:@""];
        [useShortcut setState:NSControlStateValueOff];
        [shortcutRecorder setShortcutCharacters:nil modifiers:0];
        [shortcutRecorder setHasConflict:NO];
        [shortcutConflictLabel setHidden:YES];
        [shortcutConflictLabel setStringValue:@""];
		[self setProfilePopupToProfile: nil];

        [displayDescription setStringValue:@""];
	}
}

- (void)shortcutEnvironmentChanged:(NSNotification *)notification
{
    [self refreshShortcutConflictState];
}

- (void)refreshShortcutConflictState
{
    if (!mServer) {
        [shortcutRecorder setHasConflict:NO];
        [shortcutConflictLabel setHidden:YES];
        [shortcutConflictLabel setStringValue:@""];
        return;
    }

    NSString *conflict = [[ServerDataManager sharedInstance] conflictDescriptionForServer:mServer];
    [shortcutRecorder setHasConflict:(conflict != nil)];
    if (conflict) {
        [shortcutConflictLabel setStringValue:conflict];
        [shortcutConflictLabel setToolTip:conflict];
        [shortcutConflictLabel setHidden:NO];
        [shortcutRecorder setToolTip:conflict];
    } else {
        [shortcutConflictLabel setHidden:YES];
        [shortcutConflictLabel setStringValue:@""];
        [shortcutRecorder setToolTip:NSLocalizedString(@"ConnectionShortcutTooltip", nil)];
    }
}


- (void)updateProfileView:(id)notification
{
	[self loadProfileIntoView];
}

- (void)setProfilePopupToProfile: (Profile *)profile
{
	if ( profile )
		[profilePopup selectItemWithTitle: [profile profileName]];
	else {
        ProfileDataManager *profiles = [ProfileDataManager sharedInstance];
		[profilePopup selectItemWithTitle: [profiles defaultProfileName]];
    }
}

- (void)loadProfileIntoView
{
	[profilePopup removeAllItems];
	
	NSArray* profileKeys = [NSArray arrayWithArray:[[ProfileDataManager sharedInstance] sortedKeyArray]];
	
	[profilePopup addItemsWithTitles:profileKeys];
    [[profilePopup menu] addItem: [NSMenuItem separatorItem]];
    [profilePopup addItemWithTitle:NSLocalizedString(@"EditProfiles", nil)];
	
	[self setProfilePopupToProfile: [mServer profile]];
}

- (void)setSaveCheckboxIsVisible:(BOOL)visible
{
    if ( visible && removedSaveCheckbox )
    {
        removedSaveCheckbox = NO;
        [[box contentView] addSubview: save];
    }
    else if ( ! visible && ! removedSaveCheckbox )
    {
        removedSaveCheckbox = YES;
        [save removeFromSuperview];
        [(NSView *)[box contentView] display];
    }
}

- (void)setSuperController:(RFBConnectionManager *)aSuperController
{
    superController = aSuperController;
}

- (id<IServerData>)server
{
	return mServer;
}

/* Updates the display description after the user has changed the current port.
 */
- (void)descriptionFromPort
{
    int         port = [mServer port];
    NSString    *str;
    
    if (port >= PORT_BASE && port < PORT_BASE + DISPLAY_MAX) {
        NSString    *fmt = NSLocalizedString(@"PortIsDisplay", nil);

        str = [NSString stringWithFormat:fmt, port, port - PORT_BASE];
    } else {
        NSString    *fmt = NSLocalizedString(@"PortNum", nil);

        str = [NSString stringWithFormat:fmt, port];
    }
    [displayDescription setStringValue:str];
}

/* Use the current value of the display box to set the server port, and update
 * the description string. */
- (void)takePortFromDisplay
{
    int         val = [display intValue];

    if (val >= DISPLAY_MAX) {
        [mServer setPort:val];
        [self descriptionFromPort];
    } else {
        NSString    *fmt = NSLocalizedString(@"DisplayIsPort", nil);
        NSString    *str;

        str = [NSString stringWithFormat:fmt, val, val + PORT_BASE];
        [mServer setDisplay:val];
        [displayDescription setStringValue:str];
    }
}

- (IBAction)protocolChanged:(id)sender
{
    if (nil != mServer)
    {
        RemoteProtocol newProto = (RemoteProtocol)[sender selectedSegment];
        [mServer setRemoteProtocol:newProto];
        if (newProto == RemoteProtocolRDP)
        {
            if (![mServer profile] || [[[mServer profile] profileName] isEqualToString:@"default"])
            {
                [mServer setProfileName:@"Windows"];
            }
        }
        else
        {
            if ([[[mServer profile] profileName] isEqualToString:@"Windows"])
            {
                [mServer setProfileName:@"default"];
            }
        }
        [self updateView:nil];
    }
}

- (IBAction)usernameChanged:(id)sender
{
    if (nil != mServer)
    {
        [mServer setUsername:[sender stringValue]];
    }
}

#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-implementations"
- (void)controlTextDidChange:(NSNotification *)aNotification
{
	NSControl* sender = [aNotification object];
	
	if( display == sender )
	{
		if( nil != mServer && [mServer doYouSupport:EDIT_PORT] )
		{
            [self takePortFromDisplay];
		}
	}
    else if( username == sender )
    {
        if( nil != mServer )
        {
            [mServer setUsername:[sender stringValue]];
        }
    }
	else if( hostName == sender )
	{
		if( nil != mServer && [mServer doYouSupport:EDIT_ADDRESS] )
		{
            hostAutoFilledLocalhost = NO;
            NSString *prevSsh = [mServer sshString];
            BOOL setSsh = (prevSsh != nil && [prevSsh length] > 0 && [prevSsh isEqualToString:[mServer host]]);
			BOOL portSpec = [mServer setHostAndPort:[sender stringValue]];

            if ([mServer remoteProtocol] == RemoteProtocolRDP)
            {
                // RDP does not have display numbers; host:port already handled
            }
            else
            {
                if (portSpec) {
                    [self descriptionFromPort];
                    [display setStringValue:@" "];
                } else {
                    if (![display isEnabled])
                        [display setStringValue:@"0"];
                    [self takePortFromDisplay];
                }
                [display setEnabled:!portSpec];
            }

            if (setSsh) {
                [mServer setSshHost:[mServer host]];
                [sshHost setStringValue:[mServer host]];
            }
		}
	}
}
#pragma clang diagnostic pop

- (IBAction)passwordChanged:(id)sender
{
    if ([mServer doYouSupport:EDIT_PASSWORD]) {
        NSString    *str = [sender stringValue];

        if ([str length] > 0 || [rememberPwd state])
            [mServer setPassword:str];
        else {
            /* Treat blank, non-saved password as no password: this means
             * that we'll prompt for a password if one is required, rather
             * than trying the empty string and presumably failing. */
            [mServer setPassword:nil];
        }
    }
}


- (IBAction)rememberPwdChanged:(id)sender
{
	if( nil != mServer )
	{
        if ([mServer respondsToSelector:@selector(setRememberPassword:)])
            [mServer setRememberPassword:[sender state]];
	}
}


- (IBAction)profileSelectionChanged:(id)sender
{
    if ([sender indexOfSelectedItem] == [sender numberOfItems] - 1) {
        Profile *profile = [mServer profile];

        // :TORESOLVE: this flickers the popup in the "Edit" state
        //          how to prevent this? some way to reject selection change?
        [self setProfilePopupToProfile:profile];

        [[ProfileManager sharedManager] showWindowWithProfile:[profile profileName]];
    }
    else if( nil != mServer )
	{
		[mServer setProfileName:[sender titleOfSelectedItem]];
	}
}

- (IBAction)sharedChanged:(id)sender
{
	if( nil != mServer )
	{
		[mServer setShared:![mServer shared]];
	}
}

- (IBAction)viewOnlyChanged:(id)sender
{
	if( nil != mServer )
	{
		[mServer setViewOnly:![mServer viewOnly]];
	}
}

- (IBAction)fullscreenChanged:(id)sender
{
	if( nil != mServer )
	{
		[mServer setFullscreen:![mServer fullscreen]];
		BOOL isRDP = ([mServer remoteProtocol] == RemoteProtocolRDP);
		[useAllScreens setEnabled:(isRDP && [mServer fullscreen])];
		if (isRDP && [mServer fullscreen]) {
			[fullscreen setNextKeyView: useAllScreens];
			[useAllScreens setNextKeyView: useRetina];
		} else if (isRDP) {
			[fullscreen setNextKeyView: useRetina];
		} else {
			[fullscreen setNextKeyView: useSshTunnel];
		}
	}
}

- (IBAction)useAllScreensChanged:(id)sender
{
	if( nil != mServer )
	{
		[mServer setUseAllScreens:![mServer useAllScreens]];
	}
}

- (IBAction)useRetinaChanged:(id)sender
{
	if( nil != mServer )
	{
		BOOL enabled = ![mServer useRetina];
		[mServer setUseRetina:enabled];
		BOOL isRDP = ([mServer remoteProtocol] == RemoteProtocolRDP);
		[rdpScaleLabel setEnabled:(isRDP && enabled)];
		[rdpScalePopup setEnabled:(isRDP && enabled)];
		if (isRDP && enabled) {
			[useRetina setNextKeyView: rdpScalePopup];
			[rdpScalePopup setNextKeyView: useSshTunnel];
		} else {
			[useRetina setNextKeyView: useSshTunnel];
		}
	}
}

- (IBAction)rdpScaleChanged:(id)sender
{
	if( nil != mServer )
	{
		NSInteger tag = [[sender selectedItem] tag];
		[mServer setRdpScaleFactor:(int)tag];
	}
}

- (IBAction)useSshTunnelChanged:(id)sender
{
    BOOL enabled = ([sender state] == NSControlStateValueOn);
    if (enabled) {
        NSString *currentHost = [mServer host];
        NSString *trimmedHost = currentHost ? [currentHost stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] : @"";
        hostAutoFilledLocalhost = ([trimmedHost length] == 0);
        [mServer setSshTunnel:YES];
    } else {
        [mServer setSshTunnel:NO];
        if (hostAutoFilledLocalhost && [[mServer host] isEqualToString:@"localhost"]) {
            [mServer setHost:@""];
        }
        hostAutoFilledLocalhost = NO;
    }
    [hostName setStringValue:[mServer host] ? [mServer host] : @""];
    [sshHost setEnabled:enabled];
    [sshHost setStringValue:enabled ? ([mServer sshString] ? [mServer sshString] : @"") : @""];
    [useSshTunnel setNextKeyView:enabled ? sshHost : useShortcut];
    if (enabled && [[sshHost stringValue] length] == 0) {
        [[sshHost window] makeFirstResponder:sshHost];
    }
}

- (IBAction)sshHostChanged:(id)sender
{
    [mServer setSshString:[sender stringValue]];
}

- (IBAction)useShortcutChanged:(id)sender
{
    if (!mServer) {
        return;
    }

    BOOL enabled = ([sender state] == NSControlStateValueOn);
    [mServer setShortcutEnabled:enabled];

    BOOL shouldStartRecording = NO;
    if (enabled && (![mServer shortcutCharacters] || [[mServer shortcutCharacters] length] == 0)) {
        NSString *pickedChars = nil;
        NSEventModifierFlags pickedMods = 0;
        if ([[ServerDataManager sharedInstance] nextAvailableDefaultShortcutCharacters:&pickedChars
                                                                           modifiers:&pickedMods
                                                                     excludingServer:mServer]) {
            [mServer setShortcutCharacters:pickedChars];
            [mServer setShortcutModifiers:pickedMods];
        } else {
            shouldStartRecording = YES;
        }
    }

    [shortcutRecorder setShortcutCharacters:[mServer shortcutCharacters] modifiers:[mServer shortcutModifiers]];
    [shortcutRecorder setEnabled:enabled];
    [useShortcut setNextKeyView:enabled ? (NSView *)shortcutRecorder : (NSView *)connectBtn];

    if (!enabled) {
        [shortcutRecorder stopRecording];
    } else if (shouldStartRecording) {
        [shortcutRecorder startRecording];
    }

    [[ServerDataManager sharedInstance] save];
    [[NSNotificationCenter defaultCenter] postNotificationName:ServerShortcutChangeMsg object:mServer];
    [self refreshShortcutConflictState];
}

- (void)shortcutRecorderDidChange:(ConnectionShortcutRecorderView *)recorder
{
    if (!mServer) {
        return;
    }
    [mServer setShortcutCharacters:recorder.shortcutCharacters];
    [mServer setShortcutModifiers:recorder.shortcutModifiers];
    [[ServerDataManager sharedInstance] save];
    [[NSNotificationCenter defaultCenter] postNotificationName:ServerShortcutChangeMsg object:mServer];
    [self refreshShortcutConflictState];
}

- (IBAction)addServerChanged:(id)sender
{
    if ([sender state]) {
        [rememberPwd setEnabled:YES];
        [useShortcut setEnabled:YES];
        [shortcutRecorder setEnabled:[mServer shortcutEnabled]];
    } else {
        [rememberPwd setState:NSControlStateValueOff];
        [rememberPwd setEnabled:NO];
        [mServer setShortcutEnabled:NO];
        [useShortcut setState:NSControlStateValueOff];
        [useShortcut setEnabled:NO];
        [shortcutRecorder stopRecording];
        [shortcutRecorder setEnabled:NO];
        [self refreshShortcutConflictState];
    }
}

- (IBAction)showProfileManager:(id)sender
{
    NSString    *name = [[mServer profile] profileName];
    [[ProfileManager sharedManager] showWindowWithProfile:name];
}

- (NSBox*)box
{
	return box;
}

- (IBAction)connectToServer:(id)sender
{
    NSWindow *window;
    ServerBase  *server;

    window = superController ? [superController window] : [self window];

    // needed so that any changes being made now are reflected in server
    [window makeFirstResponder:nil];

    if ([mServer doYouSupport:EDIT_ADDRESS]) {
        NSString *trimmedHost = [[hostName stringValue] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if ([trimmedHost length] == 0) {
            NSBeep();
            [window makeFirstResponder:hostName];
            return;
        }
        [mServer setHostAndPort:[hostName stringValue]];
    }
    if ([useSshTunnel state] == NSControlStateValueOn) {
        NSString *trimmedSshHost = [[sshHost stringValue] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if ([trimmedSshHost length] == 0) {
            NSBeep();
            [window makeFirstResponder:sshHost];
            return;
        }
        [mServer setSshString:[sshHost stringValue]];
    }
    if ([username stringValue]) {
        [mServer setUsername:[username stringValue]];
    }
    if ([mServer doYouSupport:EDIT_PASSWORD]) {
        NSString *pwd = [password stringValue];
        if ([pwd length] > 0 || [rememberPwd state])
            [mServer setPassword:pwd];
        else
            [mServer setPassword:nil];
    }

    saveCheckboxWasVisible = !removedSaveCheckbox;
    [self setSaveCheckboxIsVisible: NO];
	[connectIndicator startAnimation:self];
	[connectIndicatorText setStringValue:NSLocalizedString(@"Connecting...", @"Connect in process notification string")];
	[connectIndicatorText display];

    [self disableControls];
    [connectBtn setTitle: NSLocalizedString(@"Cancel", nil)];
    [connectBtn setAction: @selector(cancelConnect:)];
    [connectBtn setKeyEquivalent:@"."];
    [connectBtn setKeyEquivalentModifierMask:NSEventModifierFlagCommand];

    if( [save state] )
    {
        ServerFromPrefs *s = [[ServerDataManager sharedInstance] addServer:mServer];
        [s setRememberPassword:[rememberPwd state]];
        server = s;
    } else
        server = mServer;
	
    // Asynchronously creates a connection to the server
    connectionWaiter = [ConnectionWaiter waiterForServer:server
                                                delegate:self
                                                  window:window];
    [[ServerDataManager sharedInstance] save]; // just in case we crash
    [[NSUserDefaults standardUserDefaults] synchronize];
    if (connectionWaiter == nil)
        [self connectionFailed];
}

- (IBAction)cancelConnect: (id)sender
{
    [connectionWaiter cancel];
    [self connectionAttemptEnded];
}

- (void)connectionSucceeded: (id<RemoteConnection>)theConnection
{
    if ([mServer remoteProtocol] != RemoteProtocolRDP && ![mServer rememberPassword])
        [mServer setPassword: nil];
    [[RFBConnectionManager sharedManager] successfulConnection:theConnection];

    [superController connectionDone];
    [self connectionAttemptEnded];

    if( YES == selfTerminate )
    {
        [[self window] close];
    }
}

- (void)connectionFailed
{
    [self connectionAttemptEnded];
}

/* Update the interface to indicate the end of the connection attempt. */
- (void)connectionAttemptEnded
{
	[connectIndicator stopAnimation:self];
	[connectIndicatorText setStringValue:@""];
	[connectIndicatorText display];
    [self setSaveCheckboxIsVisible: saveCheckboxWasVisible];

    [self updateView:nil];
    [superController setControlsEnabled: YES];
    [connectBtn setTitle: NSLocalizedString(@"Connect", nil)];
    [connectBtn setAction: @selector(connectToServer:)];
    [connectBtn setKeyEquivalent:@"\r"];
    [connectBtn setKeyEquivalentModifierMask:0];

    connectionWaiter = nil;
}

/* Disables or enables controls as part of connection attempt */
- (void)disableControls
{
    [protocolControl setEnabled: NO];
    [username setEnabled: NO];
    [display setEnabled: NO];
    [hostName setEnabled: NO];
    [password setEnabled: NO];
    [profilePopup setEnabled: NO];
    [rememberPwd setEnabled: NO];

    [shared setEnabled: NO];
    [viewOnly setEnabled: NO];
    [fullscreen setEnabled: NO];
    [useAllScreens setEnabled: NO];
    [useRetina setEnabled: NO];
    [rdpScaleLabel setEnabled: NO];
    [rdpScalePopup setEnabled: NO];
    [useSshTunnel setEnabled: NO];
    [sshHost setEnabled: NO];
    [shortcutRecorder stopRecording];
    [useShortcut setEnabled: NO];
    [shortcutRecorder setEnabled: NO];
    [superController setControlsEnabled: NO];
}

- (BOOL)isConnecting
{
    return connectionWaiter != nil;
}

- (void)windowClose:(id)notification
{	
	if([notification object] == [self window])
	{
		if( YES == selfTerminate )
		{
			selfTerminate = NO;
			id keepAlive = self;
			(void)keepAlive;
			[sSelfTerminatingControllers removeObject:self];
		}
	}
}

@end
