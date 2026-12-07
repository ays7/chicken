//
//  IServerData.h
//  Chicken of the VNC
//
//  Created by Jared McIntyre on Sat Jan 24 2004.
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

#import <AppKit/AppKit.h>

/** Implementers of IServerData will send this notification when a property has changed */
#define ServerChangeMsg @"ServerChangeMsg"

typedef enum
{
	EDIT_ADDRESS,
	EDIT_PORT,
	EDIT_NAME,
	EDIT_PASSWORD,
	CONNECT,
} SUPPORT_TYPE;

typedef NS_ENUM(NSInteger, RemoteProtocol) {
	RemoteProtocolVNC = 0,
	RemoteProtocolRDP = 1,
};

@class Profile;

@protocol ServerDelegate

- (void)serverResolvedWithHost: (NSString *)host port: (int)port;
- (void)serverDidNotResolve;

@end

@protocol IServerData <NSObject>

- (bool)doYouSupport: (SUPPORT_TYPE)type;

- (NSString*)name;
- (NSString*)host;
- (NSString*)password;
- (bool)rememberPassword;
- (int)port;
- (bool)shared;

- (bool)viewOnly;
- (bool)fullscreen;
- (bool)useAllScreens;
- (bool)useRetina;
- (int)rdpScaleFactor;
- (RemoteProtocol)remoteProtocol;
- (NSString*)username;
- (Profile *)profile;
- (bool)addToServerListOnConnect;
- (NSString *)sshHost;
- (in_port_t)sshPort;
- (NSString *)sshUser;
- (void)resolveWithDelegate: (id <ServerDelegate>)delegate;

- (void)setHost: (NSString*)host;
- (BOOL)setHostAndPort: (NSString*)host;
- (void)setPassword: (NSString*)password;
- (void)setRemoteProtocol: (RemoteProtocol)protocol;
- (void)setUsername: (NSString*)username;
- (void)setDisplay: (int)display;
- (void)setPort: (int)port;
- (void)setShared: (bool)shared;
- (void)setFullscreen: (bool)fullscreen;
- (void)setUseAllScreens: (bool)useAllScreens;
- (void)setUseRetina: (bool)useRetina;
- (void)setRdpScaleFactor:(int)scaleFactor;

- (void)setViewOnly: (bool)viewOnly;
- (void)setProfile: (Profile *)profile;

- (void)copyServer: (id<IServerData>)server;

@optional
- (void)setRememberPassword: (BOOL)rememberPassword;
- (int)rdpAudioMode;
- (void)setRdpAudioMode:(int)mode;
- (BOOL)rdpRedirectClipboard;
- (void)setRdpRedirectClipboard:(BOOL)flag;
- (BOOL)shortcutEnabled;
- (void)setShortcutEnabled:(BOOL)enabled;
- (NSString *)shortcutCharacters;
- (void)setShortcutCharacters:(NSString *)characters;
- (NSEventModifierFlags)shortcutModifiers;
- (void)setShortcutModifiers:(NSEventModifierFlags)modifiers;
- (NSString *)shortcutDisplayString;

@end
