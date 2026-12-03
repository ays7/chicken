/* PersistentServer.m
 * Copyright (C) 2011 Dustin Cartwright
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

#import "PersistentServer.h"
#import "KeyChain.h"
#import "KeyEquivalent.h"
#import "Profile.h"
#import "ProfileDataManager.h"
#import "ServerDataManager.h"

@implementation PersistentServer

- (id)init
{
    if (self = [super init]) {
        _name = @"new server";
    }
    return self;
}

- (id)initFromDictionary: (NSDictionary *)dict
{
    if (self = [super init]) {
        _rememberPassword = [[dict objectForKey:@"rememberPassword"] boolValue];
        _shared = [[dict objectForKey:@"shared"] boolValue];
        _fullscreen = [[dict objectForKey:@"fullscreen"] boolValue];
        _useAllScreens = [[dict objectForKey:@"useAllScreens"] boolValue];
        _useRetina = [[dict objectForKey:@"useRetina"] boolValue];
        _rdpScaleFactor = [[dict objectForKey:@"rdpScaleFactor"] intValue];

        NSNumber *protoNum = [dict objectForKey:@"remoteProtocol"];
        if (protoNum) {
            _remoteProtocol = (RemoteProtocol)[protoNum integerValue];
        } else {
            _remoteProtocol = RemoteProtocolVNC;
        }
        _username = [[dict objectForKey:@"username"] copy];

        _viewOnly = [[dict objectForKey:@"viewOnly"] boolValue];
        _profile = [[ProfileDataManager sharedInstance]
                            profileForKey:[dict objectForKey:@"lastProfile"]];

        _sshHost = [dict objectForKey:@"sshHost"];
        _sshPort = (in_port_t)[[dict objectForKey:@"sshPort"] intValue];
        _sshUser = [dict objectForKey:@"sshUser"];

        _shortcutEnabled = [[dict objectForKey:@"shortcutEnabled"] boolValue];
        NSString *scChars = [dict objectForKey:@"shortcutCharacters"];
        NSEventModifierFlags scMods = (NSEventModifierFlags)[[dict objectForKey:@"shortcutModifiers"] unsignedIntegerValue];
        NSEventModifierFlags normMods = 0;
        NSString *normChars = [KeyEquivalent canonicalCharacters:scChars
                                                       modifiers:scMods
                                             normalizedModifiers:&normMods];
        if (normChars && [normChars length] > 0) {
            _shortcutCharacters = [normChars copy];
            _shortcutModifiers = normMods;
        }
    }
    return self;
}

- (NSMutableDictionary *)propertyDict
{
	NSMutableDictionary* propertyDict = [NSMutableDictionary dictionaryWithObjectsAndKeys:
		[NSNumber numberWithBool:_rememberPassword],	@"rememberPassword",
		[NSNumber numberWithBool:_shared],				@"shared",
		[NSNumber numberWithBool:_fullscreen],			@"fullscreen",
		[NSNumber numberWithBool:_useAllScreens],		@"useAllScreens",
		[NSNumber numberWithBool:_useRetina],			@"useRetina",
		[NSNumber numberWithInt:_rdpScaleFactor],		@"rdpScaleFactor",

		[NSNumber numberWithBool:_viewOnly],            @"viewOnly", 
		[_profile profileName],							@"lastProfile",
            // note that _sshHost or _sshUser might be nil, thus marking the end
            // of the list
        _sshHost,                                       @"sshHost",
        _sshUser,                                       @"sshUser",
		nil,											nil];
    
    if (_sshHost && _sshPort)
        [propertyDict setObject:[NSNumber numberWithInt:_sshPort]
                         forKey:@"sshPort"];

    [propertyDict setObject:[NSNumber numberWithInteger:_remoteProtocol] forKey:@"remoteProtocol"];
    if (_username) {
        [propertyDict setObject:_username forKey:@"username"];
    }
    [propertyDict setObject:[NSNumber numberWithBool:_shortcutEnabled] forKey:@"shortcutEnabled"];
    if (_shortcutCharacters && [_shortcutCharacters length] > 0) {
        [propertyDict setObject:_shortcutCharacters forKey:@"shortcutCharacters"];
        [propertyDict setObject:[NSNumber numberWithUnsignedInteger:(NSUInteger)_shortcutModifiers]
                         forKey:@"shortcutModifiers"];
    }

    return propertyDict;
}

- (NSString*)name
{
	return _name;
}

- (NSString *)password
{
    if (_rememberPassword) {
        NSString    *service = [self keychainServiceName];
        NSString    *pass;
        pass = [[KeyChain defaultKeyChain] genericPasswordForService:service
                                                account:[self saveName]];
        if (pass)
            return pass;
        else {
            _rememberPassword = NO;
            [super setPassword:nil];
            return [super password];
        }
    } else
        return [super password];
}


- (BOOL)rememberPassword
{
	return _rememberPassword;
}

- (void)setName: (NSString*)name
{
    if ([name isEqualToString:_name])
        return;

    // we do this so that the password gets deleted from the old name and
    // created at the new name
    BOOL    rememberPassword = _rememberPassword;
    [self setRememberPassword:NO];

	if (name) {
		NSMutableString *nameHelper = [NSMutableString stringWithString:name];
		
		[[ServerDataManager sharedInstance] validateNameChange:nameHelper
                                                     forServer:self];
		
		_name = nameHelper;
	} else {
		_name = @"localhost";
	}

    [self setRememberPassword:rememberPassword];
}
- (void)setPassword: (NSString*)password
{
	if (_rememberPassword) {
        BOOL    saved;

		saved = [[KeyChain defaultKeyChain] setGenericPassword:password
                                        forService:[self keychainServiceName]
                                           account:[self saveName]];
        if (!saved) {
            _rememberPassword = NO;
            [super setPassword:password];
        }
    } else
        [super setPassword:password];
}

- (void)setRememberPassword: (BOOL)rememberPassword
{
	if (rememberPassword && !_rememberPassword) {
        if ([[KeyChain defaultKeyChain] setGenericPassword:_password
                                        forService:[self keychainServiceName]
                                           account:[self saveName]]) {
            _password = nil;
            _rememberPassword = YES;
        }
	} else if (!rememberPassword && _rememberPassword) {
        _password = [self password];
		[[KeyChain defaultKeyChain] removeGenericPasswordForService:[self keychainServiceName]
                            account:[self saveName]];
        _rememberPassword = NO;
	}
}

- (void)copyServer:(PersistentServer *)server
{
	// remember password must come after setting the password so that the
    // appropriate save logic works
    [super copyServer:server];
	[self setRememberPassword:[server rememberPassword]];
}

- (NSString *)keychainServiceName
{
    if (_remoteProtocol == RemoteProtocolRDP) {
        return @"Chicken-RDP";
    }
    return @"Chicken";
}

/* Name under which the keychain password and the server settings are stored. */
- (NSString *)saveName
{
    return _name;
}

@end
