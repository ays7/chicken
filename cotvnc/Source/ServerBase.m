//
//  ServerFromPrefs.m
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

#import "ServerFromPrefs.h"
#import "IServerData.h"
#import "KeyEquivalent.h"
#import "ProfileManager.h"
#import "ProfileDataManager.h"

#import <Foundation/Foundation.h>

@interface ServerBase (Private)

- (void)profileListUpdate:(NSNotification *)notification;

@end


@implementation ServerBase

- (id)init
{
	if( self = [super init] )
	{
        _host = @"";
        _password = nil;
        _port = 5900;
        _shared = NO;
        _fullscreen = NO;
        _useAllScreens = NO;
        _useRetina = NO;
        _rdpScaleFactor = 0;

        _remoteProtocol = RemoteProtocolVNC;
        _username = nil;
        _rdpAudioMode = 0;
        _rdpRedirectClipboard = YES;

        _shortcutEnabled = NO;
        _shortcutCharacters = nil;
        _shortcutModifiers = 0;

        _viewOnly = NO;
        _profile = [[ProfileDataManager sharedInstance] defaultProfile];

		[[NSNotificationCenter defaultCenter] addObserver:self
												 selector:@selector(profileListUpdate:)
													 name:ProfileListChangeMsg
												   object:[ProfileDataManager sharedInstance]];
	}
	
	return self;
}

- (void)dealloc
{
	[[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (bool)doYouSupport: (SUPPORT_TYPE)type
{
	return NO;
}

- (NSString*)name
{
    return NSLocalizedString(@"RFBUntitledServerName", nil);
}

- (NSString*)host
{
	return _host;
}

- (NSString*)password
{
    return _password;
}

- (RemoteProtocol)remoteProtocol
{
    return _remoteProtocol;
}

- (void)setRemoteProtocol:(RemoteProtocol)protocol
{
    if (_remoteProtocol != protocol) {
        _remoteProtocol = protocol;
        if (protocol == RemoteProtocolRDP && _port == PORT_BASE) {
            _port = 3389;
        } else if (protocol == RemoteProtocolVNC && _port == 3389) {
            _port = PORT_BASE;
        }
    }
}

- (NSString*)username
{
    return _username;
}

- (void)setUsername:(NSString*)username
{
    _username = [username copy];
}

+ (void)parseUsername:(NSString *)rawUsername domain:(NSString **)outDomain username:(NSString **)outUser
{
    NSString *dom = nil;
    NSString *usr = rawUsername ? [rawUsername stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]] : @"";

    if ([usr length] > 0) {
        NSRange backslash = [usr rangeOfString:@"\\"];
        if (backslash.location != NSNotFound) {
            dom = [usr substringToIndex:backslash.location];
            usr = [usr substringFromIndex:backslash.location + 1];
        } else {
            NSRange atSign = [usr rangeOfString:@"@"];
            if (atSign.location != NSNotFound) {
                dom = [usr substringFromIndex:atSign.location + 1];
                usr = [usr substringToIndex:atSign.location];
            }
        }
    }
    if (outDomain) *outDomain = dom;
    if (outUser) *outUser = usr;
}

- (void)getParsedDomain:(NSString **)outDomain username:(NSString **)outUser
{
    [ServerBase parseUsername:_username domain:outDomain username:outUser];
}

- (BOOL)rememberPassword
{
    return NO;
}

- (int)port
{
	return _port;
}

- (bool)shared
{
	return _shared;
}

- (Profile *)profile
{
    return _profile;
}



- (bool)viewOnly
{
	return _viewOnly;
}

- (bool)fullscreen
{
	return _fullscreen;
}

- (void)setFullscreen:(bool)fullscreen
{
	_fullscreen = fullscreen;
}

- (bool)useAllScreens
{
	return _useAllScreens;
}

- (void)setUseAllScreens:(bool)useAllScreens
{
	_useAllScreens = useAllScreens;
}

- (NSString *)sshHost
{
    return _sshHost;
}

- (in_port_t)sshPort
{
    return _sshPort;
}

- (NSString *)sshUser
{
    return _sshUser;
}

- (NSString *)sshString
{
    NSString    *str = _sshHost;

    if (_sshUser)
        str = [NSString stringWithFormat:@"%@@%@", _sshUser, str];

    if (_sshPort)
        str = [NSString stringWithFormat:@"%@:%d", str, _sshPort];

    return str;
}

- (void)resolveWithDelegate: (id <ServerDelegate>)delegate
{
    [delegate serverResolvedWithHost:_host port:_port];
}

- (void)setHost: (NSString*)host
{
	if( nil != host )
	{
        _host = host;
	}
	else
	{
		_host = @"";
	}
}

- (BOOL)setHostAndPort: (NSString*)hostAndPort
{
    NSString    *strippedHost = [hostAndPort stringByTrimmingCharactersInSet:
                                    [NSCharacterSet whitespaceCharacterSet]];
	
    if( nil != hostAndPort )
    {
        if ([strippedHost hasPrefix: @"["]) {
            // IPv6 escaped notation, in which the host is surrounded by []
            NSRange endBracket = [strippedHost rangeOfString: @"]"];
            NSRange hostRange;

            hostRange.location = 1;
            if (endBracket.location == NSNotFound)
                hostRange.length = [strippedHost length] - 1;
            else
                hostRange.length = endBracket.location - 1;

            [self setHost: [strippedHost substringWithRange: hostRange]];
            
            if ([strippedHost length] > hostRange.length + 2
                    && [strippedHost characterAtIndex: hostRange.length + 2] == ':') {
                // port also specified in string
                NSString    *portStr;
                portStr = [strippedHost substringFromIndex: hostRange.length + 3];
                [self setPort: [portStr intValue]];
                return YES;
            } else
                return NO;
        } else {
            NSArray *items = [strippedHost componentsSeparatedByString:@":"];

            if ([items count] == 2) {
                // host:port format
                [self setHost: [items objectAtIndex: 0]];
                [self setPort: [[items objectAtIndex: 1] intValue]];
                return YES;
            } else {
                // Either no colons or IPv6 notation
                [self setHost: strippedHost];
                if (_remoteProtocol == RemoteProtocolRDP) {
                    _port = 3389;
                }
                return NO;
            }
        }
    } else
        return NO;
}

- (void)setPassword: (NSString*)password
{
    _password = password;
}

- (void)setDisplay: (int)display
{
    _port = display + PORT_BASE;
}

- (void)setShared: (bool)shared
{
	_shared = shared;
}

- (void)setPort: (int)port
{
	_port = port;
}



- (void)setViewOnly: (bool)viewOnly
{
	_viewOnly = viewOnly;
}

- (void)setProfile: (Profile *)profile
{
    _profile = profile;
}

- (void)setProfileName: (NSString*)profileName
{
	ProfileDataManager* profileManager = [ProfileDataManager sharedInstance];
    Profile *prof = [profileManager profileForKey:profileName];
	
    if (prof)
	{
		_profile = prof;
	}
}

- (void)setSshHost:(NSString *)sshHost
{
    _sshHost = sshHost;
}

- (void)setSshString:(NSString *)str
{
    NSRange sep;

    if (str == nil) {
        _sshHost = nil;
        _sshPort = 0;
        _sshUser = nil;
        return;
    }

    sep = [str rangeOfString:@"@"];
    if (sep.location != NSNotFound) {
        _sshUser = [str substringToIndex:sep.location];
        str = [str substringFromIndex:sep.location + 1];
    } else
        _sshUser = nil;

    sep = [str rangeOfString:@":"];
    if (sep.location != NSNotFound) {
        _sshPort = (in_port_t)[[str substringFromIndex: sep.location + 1] intValue];
        str = [str substringToIndex:sep.location];
    } else
        _sshPort = 0;

    _sshHost = str;
}

- (void)setSshTunnel:(BOOL)enable
{
    if (!enable) {
        _sshHost = nil;
        _sshUser = nil;
        _sshPort = 0;
    } else if (_sshHost == nil) {
        NSString *trimmedHost = _host ? [_host stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] : @"";
        if ([trimmedHost length] == 0) {
            _host = @"localhost";
            _sshHost = @"";
        } else {
            _sshHost = _host;
        }
    }
}

- (void)profileListUpdate:(NSNotification *)notification
{
	ProfileDataManager* profileManager = [ProfileDataManager sharedInstance];
	
	if( ![profileManager profileWithNameExists: [_profile profileName]] )
	{
		[self setProfile:[profileManager defaultProfile]];
        [[NSNotificationCenter defaultCenter] postNotificationName:ServerChangeMsg
                                                            object:self];
	}
}

- (int)rdpAudioMode
{
    return _rdpAudioMode;
}

- (void)setRdpAudioMode:(int)mode
{
    _rdpAudioMode = mode;
}

- (BOOL)rdpRedirectClipboard
{
    return _rdpRedirectClipboard;
}

- (void)setRdpRedirectClipboard:(BOOL)flag
{
    _rdpRedirectClipboard = flag;
}

- (bool)useRetina
{
    return _useRetina;
}

- (void)setUseRetina:(bool)useRetina
{
    _useRetina = useRetina;
}

- (int)rdpScaleFactor
{
    return _rdpScaleFactor;
}

- (void)setRdpScaleFactor:(int)scaleFactor
{
    _rdpScaleFactor = scaleFactor;
}

- (BOOL)shortcutEnabled
{
    return _shortcutEnabled;
}

- (void)setShortcutEnabled:(BOOL)enabled
{
    _shortcutEnabled = enabled;
}

- (nullable NSString *)shortcutCharacters
{
    return _shortcutCharacters;
}

- (void)setShortcutCharacters:(nullable NSString *)characters
{
    if (characters && [characters length] > 0) {
        _shortcutCharacters = [characters copy];
    } else {
        _shortcutCharacters = nil;
    }
}

- (NSEventModifierFlags)shortcutModifiers
{
    return _shortcutModifiers;
}

- (void)setShortcutModifiers:(NSEventModifierFlags)modifiers
{
    _shortcutModifiers = modifiers & [KeyEquivalent relevantModifierMask];
}

- (NSString *)shortcutDisplayString
{
    if (!_shortcutCharacters || [_shortcutCharacters length] == 0) {
        return @"";
    }
    KeyEquivalent *ke = [[KeyEquivalent alloc] initWithCharacters:_shortcutCharacters
                                                        modifiers:_shortcutModifiers];
    return [ke userString].string ?: @"";
}

- (void)copyServer: (id<IServerData>)server
{
    [self setHost:[server host]];
    [self setPort:[server port]];
	[self setPassword:[server password]];
    [self setRemoteProtocol:[server remoteProtocol]];
    [self setUsername:[server username]];
    _shared = [server shared];
    _fullscreen = [server fullscreen];
    if ([server respondsToSelector:@selector(useAllScreens)]) {
        _useAllScreens = [server useAllScreens];
    } else {
        _useAllScreens = NO;
    }
    if ([server respondsToSelector:@selector(useRetina)]) {
        _useRetina = [server useRetina];
    } else {
        _useRetina = NO;
    }
    if ([server respondsToSelector:@selector(rdpScaleFactor)]) {
        _rdpScaleFactor = [server rdpScaleFactor];
    } else {
        _rdpScaleFactor = 0;
    }

    _viewOnly = [server viewOnly];
    [self setProfile:[server profile]];
    if ([server respondsToSelector:@selector(rdpAudioMode)]) {
        _rdpAudioMode = [server rdpAudioMode];
    }
    if ([server respondsToSelector:@selector(rdpRedirectClipboard)]) {
        _rdpRedirectClipboard = [server rdpRedirectClipboard];
    } else {
        _rdpRedirectClipboard = YES;
    }
    if ([server respondsToSelector:@selector(shortcutEnabled)]) {
        _shortcutEnabled = [server shortcutEnabled];
    } else {
        _shortcutEnabled = NO;
    }
    if ([server respondsToSelector:@selector(shortcutCharacters)]) {
        [self setShortcutCharacters:[server shortcutCharacters]];
    } else {
        _shortcutCharacters = nil;
    }
    if ([server respondsToSelector:@selector(shortcutModifiers)]) {
        [self setShortcutModifiers:[server shortcutModifiers]];
    } else {
        _shortcutModifiers = 0;
    }
}

- (bool)addToServerListOnConnect
{
	return NO;
}

@end
