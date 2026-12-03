//
//  PrefController.m
//  Chicken of the VNC
//
//  Created by Jason Harris on 8/18/04.
//  Copyright 2004 Geekspiff. All rights reserved.
//

#import "PrefController.h"
#import "PrefController_private.h"
#import "ProfileManager.h"
#import "RFBConnectionManager.h"

#import "GrayScaleFrameBuffer.h"
#import "LowColorFrameBuffer.h"
#import "HighColorFrameBuffer.h"
#import "TrueColorFrameBuffer.h"


// --- Preferences Version --- //
static int const kPrefsVersion = 0x00000002;

NSString * const cotvncFullScreenBarPrefsDidChangeNotification = @"cotvncFullScreenBarPrefsDidChangeNotification";


@implementation PrefController

#pragma mark Creation and Deletion


+ (void)initialize
{
	NSUserDefaults *defaults;
	NSMutableDictionary *defaultDict;
	NSDictionary *profiles;
	
	defaults = [NSUserDefaults standardUserDefaults];
	defaultDict = [NSMutableDictionary dictionaryWithObjectsAndKeys:
		[NSNumber numberWithFloat: 0],			kPrefs_FrontFrameBufferUpdateSeconds_Key,
		[NSNumber numberWithFloat: 0.9],		kPrefs_OtherFrameBufferUpdateSeconds_Key, 
		[NSNumber numberWithBool: YES],			kPrefs_AutoReconnect_Key, 
		[NSNumber numberWithDouble: 30.0],		kPrefs_IntervalBeforeReconnect_Key, 
		[NSNumber numberWithBool: YES],			kPrefs_ShowFullScreenControlBar_Key,
		[NSNumber numberWithBool: YES],			kPrefs_FullScreenBarAutoCollapse_Key,
		[NSNumber numberWithBool: NO],			kPrefs_FullScreenBarBottomEdge_Key,
		[NSNumber numberWithInteger: FullScreenControlBarEdgeTop], kPrefs_FullScreenBarEdge_Key,
		[NSNumber numberWithDouble: 0.5],		kPrefs_FullScreenBarNormalizedX_Key,
		nil,									nil];
	
    Profile *defaultProfile = [[Profile alloc] init];
	NSString *profileName = NSLocalizedString(@"defaultProfileName", nil);
    profiles = [NSDictionary dictionaryWithObject: [defaultProfile dictionary]
                                           forKey:profileName];
    [defaultDict setObject: profiles forKey: kPrefs_ConnectionProfiles_Key];
	
	[defaults registerDefaults: defaultDict];
}


+ (id)sharedController
{
	static id sInstance = nil;
	if ( ! sInstance )
	{
		sInstance = [[self alloc] init];
		NSParameterAssert( sInstance != nil );
	}
	return sInstance;
}


- (id)init
{
	if ( self = [super init] )
	{
		NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
		int prefsVersion = [[defaults objectForKey: kPrefs_Version_Key] intValue];
		BOOL badPrefsVersion = (kPrefsVersion > prefsVersion);
		if ( 0x00000000 == prefsVersion )
		{
			// update for 2.0b2
			[self _updatePrefs_20b2];
			prefsVersion = 0x00000001;
		}
		if ( 0x00000001 == prefsVersion )
		{
			// some menu items have changed
			[defaults removeObjectForKey: @"KeyEquivalentScenarios"];
			prefsVersion = 0x00000002;
		}
		
		if ( badPrefsVersion )
			[defaults setObject: [NSNumber numberWithInt: kPrefsVersion] forKey: kPrefs_Version_Key];
	}
	return self;
}


#pragma mark -
#pragma mark Settings





- (float)frontFrameBufferUpdateSeconds
{  return [[[NSUserDefaults standardUserDefaults] objectForKey: kPrefs_FrontFrameBufferUpdateSeconds_Key] floatValue];  }


- (float)otherFrameBufferUpdateSeconds
{  return [[[NSUserDefaults standardUserDefaults] objectForKey: kPrefs_OtherFrameBufferUpdateSeconds_Key] floatValue];  }


- (void)getLocalPixelFormat:(rfbPixelFormat*)pf
{
    id fbc = [self defaultFrameBufferClass];
    [fbc getPixelFormat:pf];
}

- (float)gammaCorrection
{
	// we won't need this method once we move to a sane way of drawing into our local buffer
	return 1.1;
}


- (id)defaultFrameBufferClass
{
	// we won't need this method once we move to a sane way of drawing into our local buffer
	NSWindowDepth windowDepth = [[NSScreen deepestScreen] depth];
	if( 1 == NSNumberOfColorComponents(NSColorSpaceFromDepth(windowDepth)) )
		return [GrayScaleFrameBuffer class];

	NSInteger bpp = NSBitsPerPixelFromDepth( windowDepth );
	if ( bpp <= 8 )
		return [LowColorFrameBuffer class];
	if ( bpp <= 16 )
		return [HighColorFrameBuffer class];
	return [TrueColorFrameBuffer class];
}

- (float)maxPossibleFrameBufferUpdateSeconds;
{
	// this is a bit ugly - our window might not be loaded yet, so if it's not, hardcode the value, yick
	if ( mWindow )
		return [mFrontInverseCPUSlider maxValue];
	return 1;
}


- (NSDictionary *)hostInfo
{  return [[NSUserDefaults standardUserDefaults] objectForKey: kPrefs_HostInfo_Key];  }


- (void)setHostInfo: (NSDictionary *)dict
{  [[NSUserDefaults standardUserDefaults] setObject: dict forKey: kPrefs_HostInfo_Key];  }


- (NSDictionary *)profileDict
{  return [[NSUserDefaults standardUserDefaults] objectForKey: kPrefs_ConnectionProfiles_Key];  }


- (NSDictionary *)defaultProfileDict
{
	return [[[[[NSUserDefaults standardUserDefaults] volatileDomainForName: NSRegistrationDomain] objectForKey: kPrefs_ConnectionProfiles_Key] allValues] lastObject];
}


- (void)setProfileDict: (NSDictionary *)dict
{  [[NSUserDefaults standardUserDefaults] setObject: dict forKey: kPrefs_ConnectionProfiles_Key];  }


- (BOOL)autoReconnect
{  return [[NSUserDefaults standardUserDefaults] boolForKey: kPrefs_AutoReconnect_Key];  }


- (NSTimeInterval)intervalBeforeReconnect
{  return [[NSUserDefaults standardUserDefaults] floatForKey: kPrefs_IntervalBeforeReconnect_Key];  }

- (void)_syncFullScreenBarCheckboxes
{
	if (!mWindow) {
		return;
	}
	BOOL showBar = [self showFullScreenControlBar];
	[mShowFullScreenBarCheckbox setState:showBar ? NSControlStateValueOn : NSControlStateValueOff];
	[mAutoCollapseFullScreenBarCheckbox setState:[self autoCollapseFullScreenControlBar] ? NSControlStateValueOn : NSControlStateValueOff];
	[mAutoCollapseFullScreenBarCheckbox setEnabled:showBar];
}

- (BOOL)showFullScreenControlBar
{
	return [[NSUserDefaults standardUserDefaults] boolForKey:kPrefs_ShowFullScreenControlBar_Key];
}

- (void)setShowFullScreenControlBar:(BOOL)show
{
	[[NSUserDefaults standardUserDefaults] setBool:show forKey:kPrefs_ShowFullScreenControlBar_Key];
	[self _syncFullScreenBarCheckboxes];
	[[NSNotificationCenter defaultCenter] postNotificationName:cotvncFullScreenBarPrefsDidChangeNotification object:self];
}

- (BOOL)autoCollapseFullScreenControlBar
{
	return [[NSUserDefaults standardUserDefaults] boolForKey:kPrefs_FullScreenBarAutoCollapse_Key];
}

- (void)setAutoCollapseFullScreenControlBar:(BOOL)autoCollapse
{
	[[NSUserDefaults standardUserDefaults] setBool:autoCollapse forKey:kPrefs_FullScreenBarAutoCollapse_Key];
	[self _syncFullScreenBarCheckboxes];
	[[NSNotificationCenter defaultCenter] postNotificationName:cotvncFullScreenBarPrefsDidChangeNotification object:self];
}

- (BOOL)fullScreenControlBarOnBottomEdge
{
	return [[NSUserDefaults standardUserDefaults] boolForKey:kPrefs_FullScreenBarBottomEdge_Key];
}

- (void)setFullScreenControlBarOnBottomEdge:(BOOL)bottomEdge
{
	[[NSUserDefaults standardUserDefaults] setBool:bottomEdge forKey:kPrefs_FullScreenBarBottomEdge_Key];
	[[NSUserDefaults standardUserDefaults] setInteger:(bottomEdge ? FullScreenControlBarEdgeBottom : FullScreenControlBarEdgeTop)
	                                           forKey:kPrefs_FullScreenBarEdge_Key];
	[[NSNotificationCenter defaultCenter] postNotificationName:cotvncFullScreenBarPrefsDidChangeNotification object:self];
}

- (FullScreenControlBarEdge)fullScreenControlBarEdge
{
	NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
	if ([defaults objectForKey:kPrefs_FullScreenBarEdge_Key] == nil) {
		return [self fullScreenControlBarOnBottomEdge] ? FullScreenControlBarEdgeBottom : FullScreenControlBarEdgeTop;
	}
	NSInteger raw = [defaults integerForKey:kPrefs_FullScreenBarEdge_Key];
	if (raw < FullScreenControlBarEdgeTop || raw > FullScreenControlBarEdgeRight) {
		return FullScreenControlBarEdgeTop;
	}
	return (FullScreenControlBarEdge)raw;
}

- (void)setFullScreenControlBarEdge:(FullScreenControlBarEdge)edge
{
	NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
	[defaults setInteger:edge forKey:kPrefs_FullScreenBarEdge_Key];
	[defaults setBool:(edge == FullScreenControlBarEdgeBottom) forKey:kPrefs_FullScreenBarBottomEdge_Key];
	[[NSNotificationCenter defaultCenter] postNotificationName:cotvncFullScreenBarPrefsDidChangeNotification object:self];
}

- (double)fullScreenControlBarNormalizedX
{
	NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
	if ([defaults objectForKey:kPrefs_FullScreenBarNormalizedX_Key] == nil) {
		return 0.5;
	}
	double val = [defaults doubleForKey:kPrefs_FullScreenBarNormalizedX_Key];
	if (val < 0.0) val = 0.0;
	if (val > 1.0) val = 1.0;
	return val;
}

- (void)setFullScreenControlBarNormalizedX:(double)normalizedX
{
	double clamped = normalizedX;
	if (clamped < 0.0) clamped = 0.0;
	if (clamped > 1.0) clamped = 1.0;
	[[NSUserDefaults standardUserDefaults] setDouble:clamped forKey:kPrefs_FullScreenBarNormalizedX_Key];
}

- (FullScreenControlBarEdge)fullScreenControlBarEdgeForScreenKey:(NSString *)screenKey
{
	if (screenKey && [screenKey length] > 0) {
		NSDictionary *allLayouts = [[NSUserDefaults standardUserDefaults] dictionaryForKey:kPrefs_FullScreenBarPerScreenLayout_Key];
		NSDictionary *entry = [allLayouts objectForKey:screenKey];
		if ([entry isKindOfClass:[NSDictionary class]] && [entry objectForKey:@"edge"] != nil) {
			NSInteger raw = [[entry objectForKey:@"edge"] integerValue];
			if (raw >= FullScreenControlBarEdgeTop && raw <= FullScreenControlBarEdgeRight) {
				return (FullScreenControlBarEdge)raw;
			}
		}
	}
	return [self fullScreenControlBarEdge];
}

- (void)setFullScreenControlBarEdge:(FullScreenControlBarEdge)edge forScreenKey:(NSString *)screenKey
{
	NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
	if (screenKey && [screenKey length] > 0) {
		NSDictionary *existingAll = [defaults dictionaryForKey:kPrefs_FullScreenBarPerScreenLayout_Key];
		NSMutableDictionary *allLayouts = existingAll ? [existingAll mutableCopy] : [NSMutableDictionary dictionary];
		NSDictionary *existingEntry = [allLayouts objectForKey:screenKey];
		NSMutableDictionary *entry = [existingEntry isKindOfClass:[NSDictionary class]] ? [existingEntry mutableCopy] : [NSMutableDictionary dictionary];
		[entry setObject:@(edge) forKey:@"edge"];
		[allLayouts setObject:entry forKey:screenKey];
		[defaults setObject:allLayouts forKey:kPrefs_FullScreenBarPerScreenLayout_Key];
	}
	[defaults setInteger:edge forKey:kPrefs_FullScreenBarEdge_Key];
	[defaults setBool:(edge == FullScreenControlBarEdgeBottom) forKey:kPrefs_FullScreenBarBottomEdge_Key];
	[[NSNotificationCenter defaultCenter] postNotificationName:cotvncFullScreenBarPrefsDidChangeNotification
	                                                    object:self
	                                                  userInfo:(screenKey ? @{ @"screenKey": screenKey } : nil)];
}

- (double)fullScreenControlBarNormalizedPositionForScreenKey:(NSString *)screenKey
{
	if (screenKey && [screenKey length] > 0) {
		NSDictionary *allLayouts = [[NSUserDefaults standardUserDefaults] dictionaryForKey:kPrefs_FullScreenBarPerScreenLayout_Key];
		NSDictionary *entry = [allLayouts objectForKey:screenKey];
		if ([entry isKindOfClass:[NSDictionary class]] && [entry objectForKey:@"pos"] != nil) {
			double val = [[entry objectForKey:@"pos"] doubleValue];
			if (val < 0.0) val = 0.0;
			if (val > 1.0) val = 1.0;
			return val;
		}
	}
	return [self fullScreenControlBarNormalizedX];
}

- (void)setFullScreenControlBarNormalizedPosition:(double)normalizedPos forScreenKey:(NSString *)screenKey
{
	double clamped = normalizedPos;
	if (clamped < 0.0) clamped = 0.0;
	if (clamped > 1.0) clamped = 1.0;
	NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
	if (screenKey && [screenKey length] > 0) {
		NSDictionary *existingAll = [defaults dictionaryForKey:kPrefs_FullScreenBarPerScreenLayout_Key];
		NSMutableDictionary *allLayouts = existingAll ? [existingAll mutableCopy] : [NSMutableDictionary dictionary];
		NSDictionary *existingEntry = [allLayouts objectForKey:screenKey];
		NSMutableDictionary *entry = [existingEntry isKindOfClass:[NSDictionary class]] ? [existingEntry mutableCopy] : [NSMutableDictionary dictionary];
		[entry setObject:@(clamped) forKey:@"pos"];
		[allLayouts setObject:entry forKey:screenKey];
		[defaults setObject:allLayouts forKey:kPrefs_FullScreenBarPerScreenLayout_Key];
	}
	[defaults setDouble:clamped forKey:kPrefs_FullScreenBarNormalizedX_Key];
}


#pragma mark -
#pragma mark Preferences Window


- (void)showWindow
{
	[self _setupWindow];
	[self _syncFullScreenBarCheckboxes];
	[mWindow makeKeyAndOrderFront: nil];
}


#pragma mark -
#pragma mark Action Methods


- (IBAction)frontInverseCPUSliderChanged: (NSSlider *)sender
{
	float updateDelay = [sender floatValue];
	updateDelay = (float)[sender maxValue] - updateDelay;
	[[NSUserDefaults standardUserDefaults] setFloat: updateDelay forKey: kPrefs_FrontFrameBufferUpdateSeconds_Key];
	[[RFBConnectionManager sharedManager] setFrontWindowUpdateInterval: updateDelay];
}

- (IBAction)otherInverseCPUSliderChanged: (NSSlider *)sender
{
	float updateDelay = [sender floatValue];
	updateDelay = (float)[sender maxValue] - updateDelay;
	[[NSUserDefaults standardUserDefaults] setFloat: updateDelay forKey: kPrefs_OtherFrameBufferUpdateSeconds_Key];
	[[RFBConnectionManager sharedManager] setOtherWindowUpdateInterval: updateDelay];
}

- (IBAction)showFullScreenBarChanged:(NSButton *)sender
{
	[self setShowFullScreenControlBar:([sender state] == NSControlStateValueOn)];
}

- (IBAction)autoCollapseFullScreenBarChanged:(NSButton *)sender
{
	[self setAutoCollapseFullScreenControlBar:([sender state] == NSControlStateValueOn)];
}

@end
