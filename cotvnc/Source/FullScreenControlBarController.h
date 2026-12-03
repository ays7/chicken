//
//  FullScreenControlBarController.h
//  Chicken of the VNC
//

#import <AppKit/AppKit.h>

NS_ASSUME_NONNULL_BEGIN

@class Session;

@interface FullScreenControlBarController : NSObject

- (instancetype)initWithSession:(Session *)session;
- (instancetype)initWithSession:(Session *)session targetWindow:(nullable NSWindow *)targetWindow;

- (void)attachToFullScreenWindow;
- (void)detachFromWindow;
- (void)syncVisibility;
- (void)repositionIfNeeded;
- (void)reloadItems;

@end

NS_ASSUME_NONNULL_END
