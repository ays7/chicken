//
//  PrefController_private.h
//  Chicken of the VNC
//
//  Created by Jason Harris on 8/18/04.
//  Copyright 2004 Geekspiff. All rights reserved.
//

#import "PrefController.h"


// --- Preference Keys -- //
/* These are private because they should only be used by PrefController */

extern NSString *kPrefs_ConnectionProfiles_Key;
extern NSString *kPrefs_FrontFrameBufferUpdateSeconds_Key;
extern NSString *kPrefs_OtherFrameBufferUpdateSeconds_Key;
extern NSString *kPrefs_HostInfo_Key;
extern NSString *kPrefs_Version_Key;
extern NSString *kPrefs_AutoReconnect_Key;
extern NSString *kPrefs_IntervalBeforeReconnect_Key;
extern NSString *kPrefs_ShowFullScreenControlBar_Key;
extern NSString *kPrefs_FullScreenBarAutoCollapse_Key;
extern NSString *kPrefs_FullScreenBarBottomEdge_Key;
extern NSString *kPrefs_FullScreenBarEdge_Key;
extern NSString *kPrefs_FullScreenBarNormalizedX_Key;
extern NSString *kPrefs_FullScreenBarPerScreenLayout_Key;


@interface PrefController (Private)

	// Preference Updating
- (void)_updatePrefs_20b2;

	// Preferences Window
- (void)_setupWindow;

@end
