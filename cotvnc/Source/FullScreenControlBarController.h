//
//  FullScreenControlBarController.h
//  Chicken of the VNC
//

#import <AppKit/AppKit.h>

NS_ASSUME_NONNULL_BEGIN

@class Session;

@interface FullScreenControlBarController : NSObject

- (instancetype)initWithSession:(Session *)session;

- (void)attachToFullScreenWindow;
- (void)detachFromWindow;
- (void)showIfFullScreenActive;
- (void)hideTemporarily;
- (void)repositionIfNeeded;
- (void)reloadItems;

@end

NS_ASSUME_NONNULL_END
