//
//  KeyEquivalent.m
//  Chicken of the VNC
//
//  Created by Jason Harris on Sun Mar 21 2004.
//  Copyright (c) 2004 __MyCompanyName__. All rights reserved.
//

#import "KeyEquivalent.h"
#import <Cocoa/Cocoa.h>
#import <Carbon/Carbon.h>

#if MAC_OS_X_VERSION_MAX_ALLOWED < 1050
#if __LP64__
typedef unsigned long NSUInteger;
#else
typedef unsigned int NSUInteger;
#endif
#endif

@implementation KeyEquivalent

+ (NSEventModifierFlags)relevantModifierMask
{
	return NSEventModifierFlagCommand | NSEventModifierFlagOption | NSEventModifierFlagControl | NSEventModifierFlagShift;
}

+ (nullable NSString *)canonicalCharacters:(nullable NSString *)characters
                               modifiers:(NSEventModifierFlags)modifiers
                     normalizedModifiers:(nullable NSEventModifierFlags *)outModifiers
{
	if (!characters || [characters length] == 0)
	{
		if (outModifiers)
			*outModifiers = 0;
		return nil;
	}

	NSEventModifierFlags normalizedMods = modifiers & [self relevantModifierMask];
	NSString *normalizedChars = characters;

	if ([normalizedChars rangeOfCharacterFromSet:[NSCharacterSet uppercaseLetterCharacterSet]].location != NSNotFound)
	{
		normalizedMods |= NSEventModifierFlagShift;
		normalizedChars = [normalizedChars lowercaseString];
	}

	if (outModifiers)
		*outModifiers = normalizedMods;
	return normalizedChars;
}

+ (nullable NSString *)canonicalCharactersForEvent:(NSEvent *)event
                               normalizedModifiers:(nullable NSEventModifierFlags *)outModifiers
{
	if (!event)
	{
		if (outModifiers)
			*outModifiers = 0;
		return nil;
	}

	NSEventModifierFlags mods = [event modifierFlags] & [self relevantModifierMask];
	NSString *chars = [event charactersIgnoringModifiers];

	if (mods & NSEventModifierFlagShift)
	{
		if (@available(macOS 10.15, *))
		{
			NSString *unshifted = [event charactersByApplyingModifiers:0];
			if (unshifted && [unshifted length] > 0)
				chars = unshifted;
		}
	}

	return [self canonicalCharacters:chars modifiers:mods normalizedModifiers:outModifiers];
}

+ (BOOL)isAcceptableShortcutCharacters:(nullable NSString *)characters
                             modifiers:(NSEventModifierFlags)modifiers
{
	NSEventModifierFlags normMods = 0;
	NSString *normChars = [self canonicalCharacters:characters modifiers:modifiers normalizedModifiers:&normMods];
	if (!normChars || [normChars length] == 0)
		return NO;

	unichar c = [normChars characterAtIndex:0];
	BOOL hasPrimaryModifier = (normMods & (NSEventModifierFlagCommand | NSEventModifierFlagControl | NSEventModifierFlagOption)) != 0;

	if (!hasPrimaryModifier)
	{
		if ([normChars length] == 1 && c >= NSF1FunctionKey && c <= NSF15FunctionKey)
			return YES;
		return NO;
	}

	if ([normChars length] == 1)
	{
		if (c == kEscapeCharCode || c == kBackspaceCharCode || c == 0x08 ||
			c == NSDeleteFunctionKey || c == kReturnCharCode || c == kEnterCharCode ||
			c == kTabCharCode)
		{
			return NO;
		}
	}

	return YES;
}

- (id)initWithCharacters: (NSString *)characters modifiers: (NSEventModifierFlags)modifiers
{
	if ( self = [super init] )
	{
		mCharacters = characters;
		mModifiers = modifiers;
	}
	return self;
}

- (BOOL)isEqual:(id)anObject
{  return [self isEqualToKeyEquivalent: anObject];  }

- (BOOL)isEqualToKeyEquivalent: (KeyEquivalent *)anObject
{
	if ( ! anObject )
		return NO;
	return (mModifiers == anObject->mModifiers) && ([mCharacters isEqualToString: anObject->mCharacters]);
}

- (NSUInteger)hash
{
	return [mCharacters hash] + mModifiers;
}

- (id)copyWithZone:(NSZone *)zone
{  return [[KeyEquivalent alloc] initWithCharacters: mCharacters modifiers: mModifiers];  }

- (NSString *)description
{  return [NSString stringWithFormat: @"0x%0.8lx (%@)", (unsigned long)mModifiers, mCharacters];  }

- (NSString *)characters
{  return mCharacters ? mCharacters : @"";  }

- (NSEventModifierFlags)modifiers
{  return mModifiers;  }


- (NSAttributedString *)userString
{
	if ( ! mCharacters || [mCharacters length] == 0 ) 
		return [[NSAttributedString alloc] initWithString: @""];
	NSMutableString *string = [NSMutableString string];
	NSRange foundRange = [mCharacters rangeOfCharacterFromSet: [NSCharacterSet uppercaseLetterCharacterSet]];
    if (mModifiers & NSEventModifierFlagShift || foundRange.location != NSNotFound)
		[string appendString: [NSString stringWithUTF8String: "⇧"]];
    if (mModifiers & NSEventModifierFlagControl)
		[string appendString: [NSString stringWithUTF8String: "⌃"]];
    if (mModifiers & NSEventModifierFlagOption)
		[string appendString: [NSString stringWithUTF8String: "⌥"]];
    if (mModifiers & NSEventModifierFlagCommand)
		[string appendString: [NSString stringWithUTF8String: "⌘"]];
	
	NSMutableAttributedString *attrString = [[NSMutableAttributedString alloc] initWithString: string];
	
	NSString *chars = [mCharacters uppercaseString];
    NSUInteger i, length = [chars length];
	for (i = 0; i < length; ++i)
	{
		unichar c = [chars characterAtIndex: i];
		NSMutableAttributedString *newAttrString = nil;
		if ( c == kBackspaceCharCode )
			newAttrString = [[NSMutableAttributedString alloc] initWithString: [NSString stringWithUTF8String: "⌫"]];
		else if ( c == kTabCharCode )
			newAttrString = [[NSMutableAttributedString alloc] initWithString: [NSString stringWithUTF8String: "⇥"]];
		else if ( c == kEnterCharCode )
			newAttrString = [[NSMutableAttributedString alloc] initWithString: [NSString stringWithUTF8String: "⌅"]];
		else if ( c == NSHomeFunctionKey )
			newAttrString = [[NSMutableAttributedString alloc] initWithString: [NSString stringWithUTF8String: "↖"]];
		else if ( c == NSEndFunctionKey )
			newAttrString = [[NSMutableAttributedString alloc] initWithString: [NSString stringWithUTF8String: "↘"]];
		else if ( c == NSPageUpFunctionKey )
			newAttrString = [[NSMutableAttributedString alloc] initWithString: [NSString stringWithUTF8String: "⇞"]];
		else if ( c == NSPageDownFunctionKey )
			newAttrString = [[NSMutableAttributedString alloc] initWithString: [NSString stringWithUTF8String: "⇟"]];
		else if ( c == kReturnCharCode )
			newAttrString = [[NSMutableAttributedString alloc] initWithString: [NSString stringWithUTF8String: "↩"]];
		else if ( c == kEscapeCharCode )
			newAttrString = [[NSMutableAttributedString alloc] initWithString: [NSString stringWithUTF8String: "⎋"]];
		else if ( c == kClearCharCode )
			newAttrString = [[NSMutableAttributedString alloc] initWithString: [NSString stringWithUTF8String: "⌧"]];
		else if ( c == NSLeftArrowFunctionKey )
			newAttrString = [[NSMutableAttributedString alloc] initWithString: [NSString stringWithUTF8String: "←"]];
		else if ( c == NSRightArrowFunctionKey )
			newAttrString = [[NSMutableAttributedString alloc] initWithString: [NSString stringWithUTF8String: "→"]];
		else if ( c == NSUpArrowFunctionKey )
			newAttrString = [[NSMutableAttributedString alloc] initWithString: [NSString stringWithUTF8String: "↑"]];
		else if ( c == NSDownArrowFunctionKey )
			newAttrString = [[NSMutableAttributedString alloc] initWithString: [NSString stringWithUTF8String: "↓"]];
		else if ( c == kSpaceCharCode )
			newAttrString = [[NSMutableAttributedString alloc] initWithString: [NSString stringWithUTF8String: "␣"]];
		else if ( c == kDeleteCharCode )
			newAttrString = [[NSMutableAttributedString alloc] initWithString: [NSString stringWithUTF8String: "⌦"]];
		else if ( c == NSDeleteFunctionKey )
			return [[NSAttributedString alloc] initWithString: @""];
		else if (c >= NSF1FunctionKey && c <= NSF15FunctionKey)
		{
			NSString *fKeyStr = [NSString stringWithFormat:@"F%d", c - NSF1FunctionKey + 1];
			newAttrString = [[NSMutableAttributedString alloc] initWithString: fKeyStr];
		}
		if (newAttrString == nil)
		{
			NSString *newString = [[NSString alloc] initWithBytes: &c length: sizeof(c) encoding: [mCharacters fastestEncoding]];
			newAttrString = [[NSMutableAttributedString alloc] initWithString: newString];
		}
		[attrString appendAttributedString: newAttrString];
	}
	return attrString;
}

- (NSString *)string
{
    /* Produces a string representation of the key equivalent. It's just a hack
     * to cover the one case where we can't just use the underlying string of
     * userString actually uses an attribute. */
    if ([mCharacters length] > 0) {
        unichar c = [mCharacters characterAtIndex:0];
        if (c >= NSF1FunctionKey && c <= NSF15FunctionKey)
            return [NSString stringWithFormat:@"F%d", c - NSF1FunctionKey + 1];
    }
    return [[self userString] string];
}

@end
