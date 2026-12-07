//
//  ClipboardCodec.h
//  Chicken
//
//  Shared macOS pasteboard <-> RDP/VNC wire-format codec for Unicode/UTF-8 text,
//  HTML (CF_HTML / text/html), and images (PNG, BMP, CF_DIB, CF_DIBV5).
//

#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

extern const NSUInteger kClipboardCodecMaxPayloadBytes;
extern const NSUInteger kClipboardCodecMaxImageDimension;

@interface ClipboardSnapshot : NSObject

@property (nonatomic, copy, readonly, nullable) NSString *plainText;
@property (nonatomic, copy, readonly, nullable) NSString *htmlString;
@property (nonatomic, copy, readonly, nullable) NSData *sourceImageData;

@property (nonatomic, readonly) BOOL isEmpty;
@property (nonatomic, readonly) BOOL hasText;
@property (nonatomic, readonly) BOOL hasHtml;
@property (nonatomic, readonly) BOOL hasImage;

- (instancetype)initWithPlainText:(nullable NSString *)plainText
                       htmlString:(nullable NSString *)htmlString
                  sourceImageData:(nullable NSData *)sourceImageData;

- (nullable NSData *)unicodeTextData;
- (nullable NSData *)utf8CrLfData;
- (nullable NSData *)cfHtmlData;
- (nullable NSData *)rawHtmlUtf8Data;
- (nullable NSData *)pngData;
- (nullable NSData *)dibData;
- (nullable NSData *)dibV5Data;
- (nullable NSData *)bmpFileData;

@end

@interface ClipboardCodec : NSObject

+ (ClipboardSnapshot *)snapshotFromPasteboard:(nullable NSPasteboard *)pasteboard;

+ (nullable NSString *)stringFromUnicodeClipboardData:(nullable NSData *)data;
+ (nullable NSData *)unicodeClipboardDataFromString:(nullable NSString *)string;

+ (nullable NSString *)stringFromUtf8ClipboardData:(nullable NSData *)data;
+ (nullable NSData *)utf8CrLfClipboardDataFromString:(nullable NSString *)string;

+ (nullable NSString *)stringFromAnsiClipboardData:(nullable NSData *)data;

+ (nullable NSData *)cfHtmlDataFromHtmlString:(nullable NSString *)html;
+ (nullable NSString *)htmlStringFromCfHtmlData:(nullable NSData *)data;
+ (nullable NSString *)plainTextFromHtmlString:(nullable NSString *)html;

+ (nullable NSData *)pngDataFromImageData:(nullable NSData *)imageData;
+ (nullable NSData *)dibDataFromImageData:(nullable NSData *)imageData;
+ (nullable NSData *)dibV5DataFromImageData:(nullable NSData *)imageData;
+ (nullable NSData *)bmpFileDataFromImageData:(nullable NSData *)imageData;

+ (nullable NSData *)pngDataFromStandardImageData:(nullable NSData *)imageData;
+ (nullable NSData *)pngDataFromDibData:(nullable NSData *)dibData;

+ (NSInteger)writeText:(nullable NSString *)text
                  html:(nullable NSString *)html
               pngData:(nullable NSData *)pngData
          toPasteboard:(nullable NSPasteboard *)pasteboard;

@end

NS_ASSUME_NONNULL_END
