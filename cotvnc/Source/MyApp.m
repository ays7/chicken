//
//  MyApp.m
//  Chicken of the VNC
//
//  Created by Jason Harris on 12/8/04.
//  Copyright 2004 Geekspiff. All rights reserved.
//

#import "MyApp.h"
#import "ConnectionShortcutRecorderView.h"
#import "EventFilter.h"
#import "KeyEquivalent.h"
#import "KeyEquivalentManager.h"
#import "KeyEquivalentTextView.h"
#import "RFBConnection.h"
#import "RFBConnectionManager.h"
#import "RFBView.h"


@implementation MyApp

- (BOOL)isRecordingShortcutInKeyWindow
{
	NSResponder *fr = [[self keyWindow] firstResponder];
	if ([fr isKindOfClass:[ConnectionShortcutRecorderView class]] &&
		[(ConnectionShortcutRecorderView *)fr isRecording])
	{
		return YES;
	}
	if ([fr isKindOfClass:[KeyEquivalentTextView class]])
	{
		return YES;
	}
	return NO;
}

- (BOOL)isModalOrSheetActive
{
	if ([self modalWindow] != nil)
	{
		return YES;
	}
	NSWindow *keyWin = [self keyWindow];
	if (keyWin && [keyWin isSheet])
	{
		return YES;
	}
	return NO;
}

- (void)sendEvent:(NSEvent *)anEvent
{
	/*
	 * The idea here is to be able to grab command-keys as NSKeyDown and NSKeyUp events. 
	 * Under normal operation, we can't do that - our front view just gets a single 
	 * performKeyEquivalent message, which isn't too cool.  So we grab the events here and 
	 * route 'em ourself.  The secondary goal is to pass key equivalents off to the 
	 * KeyEquivalentManger here, so we can get valid key equivalents before they get into 
	 * the RFBView and RFBConnection toolchain.
	 */
	
	// do some static lookups for a tiny speed gain
	static Class RFBViewClass = nil;
	if ( ! RFBViewClass )
	{
		RFBViewClass = [RFBView class];
	}

	static NSString *lastCharacters = nil;
	static int32_t lastSwallowedKeyCode = -1;

	NSEventType eventType = [anEvent type];
	KeyEquivalentManager *keyManager = [KeyEquivalentManager defaultManager];
	NSString *currentScenario = [keyManager currentScenarioName];

	if ( currentScenario && ! [currentScenario isEqualToString: kNonConnectionWindowFrontmostScenario] )
	{
		// we only care about keyboard events.  flagsChanged events get passed fine, so we'll 
		// let them be handled normally.
        if ( NSEventTypeKeyDown == eventType || NSEventTypeKeyUp == eventType )
		{
			RFBView *rfbView = [keyManager keyRFBView];
			NSParameterAssert( rfbView != nil );
			NSString *characters = [anEvent charactersIgnoringModifiers];
			
			// if it's an NSKeyDown, we either treat it as a key equivalent, or pass it to 
			// our view as a keyDown: event.
            if ( NSEventTypeKeyDown == eventType )
			{
				unsigned int modifiers = [anEvent modifierFlags] & 0xFFFF0000;
				
				lastCharacters = nil;
				lastSwallowedKeyCode = -1;
				if ( [keyManager performEquivalentWithCharacters: characters modifiers: modifiers] ||
					 (![self isModalOrSheetActive] &&
					  [[RFBConnectionManager sharedManager] performConnectionShortcutWithEvent:anEvent]) )
				{
					lastCharacters = characters;
					lastSwallowedKeyCode = (int32_t)[anEvent keyCode];
					id<RemoteConnection> delegate = [rfbView delegate];
					[[delegate eventFilter] clearAllEmulationStates];
				}
				else
				{
					[rfbView keyDown: anEvent];
				}
			}
			
			// if it's an NSKeyUp that corresponds to a key equivalent, we dump it - it's 
			// already been handled.
			else if ( (lastSwallowedKeyCode != -1 && (int32_t)[anEvent keyCode] == lastSwallowedKeyCode) ||
					  (lastCharacters && [lastCharacters isEqualToString: characters]) )
			{
				lastCharacters = nil;
				lastSwallowedKeyCode = -1;
				return;
			}
			
			// otherwise, it's an NSKeyUp that needs to be handled by our view
			else
			{
				[rfbView keyUp: anEvent];
			}
			return;
		}
	}
	else if ( NSEventTypeKeyDown == eventType )
	{
		if ( ![self isRecordingShortcutInKeyWindow] && ![self isModalOrSheetActive] )
		{
			NSEventModifierFlags normMods = 0;
			NSString *normChars = [KeyEquivalent canonicalCharactersForEvent:anEvent normalizedModifiers:&normMods];
			if ( [KeyEquivalent isAcceptableShortcutCharacters:normChars modifiers:normMods] &&
				 ![keyManager hasActiveMenuEquivalentForCharacters:normChars modifiers:normMods] &&
				 [[RFBConnectionManager sharedManager] performConnectionShortcutWithEvent:anEvent] )
			{
				lastSwallowedKeyCode = (int32_t)[anEvent keyCode];
				return;
			}
		}
	}
	else if ( NSEventTypeKeyUp == eventType )
	{
		if ( lastSwallowedKeyCode != -1 && (int32_t)[anEvent keyCode] == lastSwallowedKeyCode )
		{
			lastSwallowedKeyCode = -1;
			return;
		}
	}
	
	[super sendEvent: anEvent];
}

@end
