//
//  ConnectionShortcutRecorderView.h
//  Chicken Fork
//

#import <AppKit/AppKit.h>

NS_ASSUME_NONNULL_BEGIN

@class ConnectionShortcutRecorderView;

@protocol ConnectionShortcutRecorderDelegate <NSObject>
- (void)shortcutRecorderDidChange:(ConnectionShortcutRecorderView *)recorder;
@end

@interface ConnectionShortcutRecorderView : NSControl

@property (nonatomic, weak, nullable) id<ConnectionShortcutRecorderDelegate> delegate;
@property (nonatomic, copy, nullable) NSString *shortcutCharacters;
@property (nonatomic, assign) NSEventModifierFlags shortcutModifiers;
@property (nonatomic, assign, readonly) BOOL isRecording;
@property (nonatomic, assign) BOOL hasConflict;

- (void)setShortcutCharacters:(nullable NSString *)characters modifiers:(NSEventModifierFlags)modifiers;
- (void)startRecording;
- (void)stopRecording;

@end

NS_ASSUME_NONNULL_END
