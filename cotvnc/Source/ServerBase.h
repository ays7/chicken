//
//  ServerFromPrefs.h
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
#import "IServerData.h"

#define PORT_BASE 5900

@class Profile;

// This represents all the data and settings needed to connect to a VNC server.
@interface ServerBase : NSObject <IServerData> {
	NSString* _host;
	NSString* _password;
	int       _port;
	bool      _shared;

	bool      _viewOnly;	
	bool      _fullscreen;
	bool      _useAllScreens;
	bool      _useRetina;
	int       _rdpScaleFactor; // 0 = Auto, 100 = 100%, 150 = 150%, 200 = 200%
    Profile   *_profile;

    RemoteProtocol _remoteProtocol;
    NSString  *_username;

    NSString  *_sshHost;
    in_port_t _sshPort; // 0 means use default port
    NSString  *_sshUser;

    int       _rdpAudioMode; // 0 = play locally, 1 = play on server, 2 = do not play
    BOOL      _rdpRedirectClipboard;

    BOOL                 _shortcutEnabled;
    NSString            *_shortcutCharacters;
    NSEventModifierFlags _shortcutModifiers;
}

- (id)init;
- (void)dealloc;

- (bool)doYouSupport: (SUPPORT_TYPE)type;

- (NSString*)name;
- (NSString*)host;
- (NSString*)password;
- (RemoteProtocol)remoteProtocol;
- (NSString*)username;
+ (void)parseUsername:(NSString *)rawUsername domain:(NSString **)outDomain username:(NSString **)outUser;
- (void)getParsedDomain:(NSString **)outDomain username:(NSString **)outUser;
- (BOOL)rememberPassword;
- (int)port;
- (bool)shared;
- (int)rdpAudioMode;
- (BOOL)rdpRedirectClipboard;

- (bool)viewOnly;
- (bool)fullscreen;
- (bool)useAllScreens;
- (bool)useRetina;
- (int)rdpScaleFactor;
- (Profile *)profile;
- (bool)addToServerListOnConnect;

- (NSString *)sshHost;
- (in_port_t)sshPort;
- (NSString *)sshUser;
- (NSString *)sshString;

- (void)setHost: (NSString*)host;
- (BOOL)setHostAndPort: (NSString*)host;
- (void)setPassword: (NSString*)password;
- (void)setRemoteProtocol: (RemoteProtocol)protocol;
- (void)setUsername: (NSString*)username;
- (void)setRdpAudioMode:(int)mode;
- (void)setRdpRedirectClipboard:(BOOL)flag;
- (void)setDisplay: (int)display;
- (void)setShared: (bool)shared;
- (void)setPort: (int)port;

- (void)setViewOnly: (bool)viewOnly;
- (void)setFullscreen: (bool)fullscreen;
- (void)setUseAllScreens: (bool)useAllScreens;
- (void)setUseRetina: (bool)useRetina;
- (void)setRdpScaleFactor:(int)scaleFactor;
- (void)setProfile: (Profile *)profile;
- (void)setProfileName: (NSString *)profileName;
- (void)setSshHost:(NSString *)sshHost;
- (void)setSshString:(NSString *)str;
- (void)setSshTunnel:(BOOL)enable;

- (void)copyServer: (id<IServerData>)server;

- (BOOL)shortcutEnabled;
- (void)setShortcutEnabled:(BOOL)enabled;
- (NSString *)shortcutCharacters;
- (void)setShortcutCharacters:(NSString *)characters;
- (NSEventModifierFlags)shortcutModifiers;
- (void)setShortcutModifiers:(NSEventModifierFlags)modifiers;
- (NSString *)shortcutDisplayString;

@end
