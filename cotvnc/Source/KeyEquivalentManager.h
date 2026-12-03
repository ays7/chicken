//
//  KeyEquivalentManager.h
//  Chicken of the VNC
//
//  Created by Jason Harris on Sun Mar 21 2004.
//  Copyright (c) 2004 __MyCompanyName__. All rights reserved.
//

#import <AppKit/AppKit.h>
@class KeyEquivalentScenario, RFBView;


// Scenarios
extern NSString *kNonConnectionWindowFrontmostScenario;
extern NSString *kConnectionWindowFrontmostScenario;
extern NSString * const KeyEquivalentsDidChangeNotification;



@interface KeyEquivalentManager : NSObject {
    KeyEquivalentScenario *standardKeyEquivalents;
	NSMutableDictionary *mScenarioDict;		// Scenario -> KeyEquivalentScenario
	NSString *mCurrentScenarioName;
	__weak KeyEquivalentScenario *mCurrentScenario;
	__weak RFBView *mKeyRFBView;
}

// Obtaining An Instance
+ (id)defaultManager;

// Persistent Scenarios
- (void)loadScenariosFromPreferences;
- (void)loadScenariosFromDefaults;
- (void)makeScenariosPersistant;
- (void)restoreDefaults;
- (NSDictionary *)propertyList;
- (void)takeScenariosFromPropertyList: (NSDictionary *)propertyList;

// Dealing With The Current Scenario
- (void)setCurrentScenarioToName: (NSString *)scenario;
- (NSString *)currentScenarioName;

// Obtaining Scenario Equivalents
- (KeyEquivalentScenario *)keyEquivalentsForScenarioName: (NSString *)scenario;

// Performing Key Equivalants
- (BOOL)performEquivalentWithCharacters: (NSString *)characters modifiers: (unsigned int)modifiers;
- (NSString *)menuItemTitleConflictingWithCharacters:(NSString *)characters
                                            modifiers:(NSEventModifierFlags)modifiers;
- (BOOL)hasActiveMenuEquivalentForCharacters:(NSString *)characters
                                   modifiers:(NSEventModifierFlags)modifiers;

// Obtaining the current RFBView
- (RFBView *)keyRFBView;

- (void)removeEquivalentForWindow:(NSString *)title;

@end
