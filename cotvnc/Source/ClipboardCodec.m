//
//  ClipboardCodec.m
//  Chicken
//
//  Shared macOS pasteboard <-> RDP/VNC wire-format codec for Unicode/UTF-8 text,
//  HTML (CF_HTML / text/html), and images (PNG, BMP, CF_DIB, CF_DIBV5).
//

#import "ClipboardCodec.h"
#import <ImageIO/ImageIO.h>
#import <CoreGraphics/CoreGraphics.h>

const NSUInteger kClipboardCodecMaxPayloadBytes = 64u * 1024u * 1024u;
const NSUInteger kClipboardCodecMaxImageDimension = 16384u;

static inline uint16_t ReadUInt16LE(const uint8_t *p)
{
    return (uint16_t)((uint16_t)p[0] | ((uint16_t)p[1] << 8));
}

static inline uint32_t ReadUInt32LE(const uint8_t *p)
{
    return (uint32_t)p[0] |
           ((uint32_t)p[1] << 8) |
           ((uint32_t)p[2] << 16) |
           ((uint32_t)p[3] << 24);
}

static inline int32_t ReadInt32LE(const uint8_t *p)
{
    return (int32_t)ReadUInt32LE(p);
}

static inline void WriteUInt16LE(uint8_t *p, uint16_t v)
{
    p[0] = (uint8_t)(v & 0xFFu);
    p[1] = (uint8_t)((v >> 8) & 0xFFu);
}

static inline void WriteUInt32LE(uint8_t *p, uint32_t v)
{
    p[0] = (uint8_t)(v & 0xFFu);
    p[1] = (uint8_t)((v >> 8) & 0xFFu);
    p[2] = (uint8_t)((v >> 16) & 0xFFu);
    p[3] = (uint8_t)((v >> 24) & 0xFFu);
}

static inline void WriteInt32LE(uint8_t *p, int32_t v)
{
    WriteUInt32LE(p, (uint32_t)v);
}

static uint8_t ExtractChannelFromMask(uint32_t pixel, uint32_t mask)
{
    if (mask == 0)
        return 0;

    unsigned shift = 0;
    uint32_t tmp = mask;
    while ((tmp & 1u) == 0u)
    {
        tmp >>= 1u;
        shift++;
    }

    unsigned bits = 0;
    uint32_t shiftedMask = tmp;
    while ((shiftedMask & 1u) != 0u)
    {
        shiftedMask >>= 1u;
        bits++;
    }
    if (bits == 0)
        return 0;

    uint32_t raw = (pixel & mask) >> shift;
    if (bits == 8)
        return (uint8_t)raw;
    if (bits > 8)
        return (uint8_t)(raw >> (bits - 8));

    uint32_t maxVal = (1u << bits) - 1u;
    return (uint8_t)((raw * 255u + maxVal / 2u) / maxVal);
}

static CGColorSpaceRef CreateSRGBColorSpace(void)
{
    CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    if (!cs)
        cs = CGColorSpaceCreateDeviceRGB();
    return cs;
}

static CGImageRef CreateCGImageFromData(NSData *imageData)
{
    if (!imageData || [imageData length] == 0 || [imageData length] > kClipboardCodecMaxPayloadBytes)
        return NULL;

    CGImageSourceRef src = CGImageSourceCreateWithData((__bridge CFDataRef)imageData, NULL);
    if (!src)
        return NULL;

    CGImageRef image = NULL;
    if (CGImageSourceGetCount(src) > 0)
    {
        image = CGImageSourceCreateImageAtIndex(src, 0, NULL);
    }
    CFRelease(src);

    if (image)
    {
        size_t w = CGImageGetWidth(image);
        size_t h = CGImageGetHeight(image);
        if (w == 0 || h == 0 || w > kClipboardCodecMaxImageDimension || h > kClipboardCodecMaxImageDimension)
        {
            CGImageRelease(image);
            return NULL;
        }
    }
    return image;
}

static NSData *EncodeCGImageToPNGData(CGImageRef image)
{
    if (!image)
        return nil;

    NSMutableData *outData = [NSMutableData data];
    CGImageDestinationRef dest = CGImageDestinationCreateWithData((__bridge CFMutableDataRef)outData,
                                                                CFSTR("public.png"),
                                                                1,
                                                                NULL);
    if (!dest)
        return nil;

    CGImageDestinationAddImage(dest, image, NULL);
    BOOL ok = CGImageDestinationFinalize(dest);
    CFRelease(dest);

    if (!ok || [outData length] == 0 || [outData length] > kClipboardCodecMaxPayloadBytes)
        return nil;

    return outData;
}

static NSString *DecodeUtf8OrFallback(const uint8_t *bytes, NSUInteger length)
{
    if (!bytes || length == 0)
        return nil;

    NSString *str = [[NSString alloc] initWithBytes:bytes length:length encoding:NSUTF8StringEncoding];
    if (!str)
        str = [[NSString alloc] initWithBytes:bytes length:length encoding:NSWindowsCP1252StringEncoding];
    if (!str)
        str = [[NSString alloc] initWithBytes:bytes length:length encoding:NSISOLatin1StringEncoding];
    return str;
}

static BOOL ParseSignedHeaderOffset(const char *header, const char *key, long long *outValue)
{
    if (!header || !key || !outValue)
        return NO;

    size_t keyLen = strlen(key);
    const char *p = header;
    while (*p != '\0')
    {
        if (strncasecmp(p, key, keyLen) == 0)
        {
            const char *valStart = p + keyLen;
            while (*valStart == ' ' || *valStart == '\t')
                valStart++;
            char *endPtr = NULL;
            long long val = strtoll(valStart, &endPtr, 10);
            if (endPtr != valStart)
            {
                *outValue = val;
                return YES;
            }
        }
        p++;
    }
    return NO;
}

static NSString *StripHtmlTagsFallback(NSString *html)
{
    if (!html || [html length] == 0)
        return nil;

    NSString *work = html;
    // Strip style/script blocks first
    NSRegularExpression *blockRegex = [NSRegularExpression regularExpressionWithPattern:@"<(style|script)\\b[^>]*>[\\s\\S]*?</\\1>"
                                                                                options:NSRegularExpressionCaseInsensitive
                                                                                  error:nil];
    if (blockRegex)
    {
        work = [blockRegex stringByReplacingMatchesInString:work options:0 range:NSMakeRange(0, [work length]) withTemplate:@""];
    }

    NSRegularExpression *brRegex = [NSRegularExpression regularExpressionWithPattern:@"<\\s*(br|p|div|tr|li|h[1-6])\\b[^>]*>"
                                                                             options:NSRegularExpressionCaseInsensitive
                                                                               error:nil];
    if (brRegex)
    {
        work = [brRegex stringByReplacingMatchesInString:work options:0 range:NSMakeRange(0, [work length]) withTemplate:@"\n"];
    }

    NSRegularExpression *tagRegex = [NSRegularExpression regularExpressionWithPattern:@"<[^>]+>"
                                                                              options:0
                                                                                error:nil];
    if (tagRegex)
    {
        work = [tagRegex stringByReplacingMatchesInString:work options:0 range:NSMakeRange(0, [work length]) withTemplate:@""];
    }

    work = [[[[[work stringByReplacingOccurrencesOfString:@"&nbsp;" withString:@" "]
               stringByReplacingOccurrencesOfString:@"&amp;" withString:@"&"]
              stringByReplacingOccurrencesOfString:@"&lt;" withString:@"<"]
             stringByReplacingOccurrencesOfString:@"&gt;" withString:@">"]
            stringByReplacingOccurrencesOfString:@"&quot;" withString:@"\""];

    NSString *trimmed = [work stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    return [trimmed length] > 0 ? trimmed : nil;
}

static BOOL IsLocalRasterImageFileURL(NSURL *fileURL, uint64_t *outFileSize)
{
    if (!fileURL || ![fileURL isFileURL])
        return NO;

    NSNumber *isDirectory = nil;
    if ([fileURL getResourceValue:&isDirectory forKey:NSURLIsDirectoryKey error:nil] && [isDirectory boolValue])
        return NO;

    NSNumber *fileSize = nil;
    if (![fileURL getResourceValue:&fileSize forKey:NSURLFileSizeKey error:nil] || !fileSize)
        return NO;

    uint64_t size = [fileSize unsignedLongLongValue];
    if (size == 0 || size > kClipboardCodecMaxPayloadBytes)
        return NO;

    CGImageSourceRef src = CGImageSourceCreateWithURL((__bridge CFURLRef)fileURL, NULL);
    if (!src)
        return NO;

    BOOL isRasterImage = NO;
    if (CGImageSourceGetCount(src) > 0)
    {
        CFStringRef uti = CGImageSourceGetType(src);
        if (uti != NULL && [[NSBitmapImageRep imageTypes] containsObject:(__bridge NSString *)uti])
        {
            isRasterImage = YES;
        }
    }
    CFRelease(src);

    if (isRasterImage && outFileSize)
        *outFileSize = size;

    return isRasterImage;
}

#pragma mark - ClipboardSnapshot

@interface ClipboardSnapshot ()
{
    NSData *_cachedUnicodeTextData;
    BOOL _didComputeUnicodeTextData;

    NSData *_cachedUtf8CrLfData;
    BOOL _didComputeUtf8CrLfData;

    NSData *_cachedCfHtmlData;
    BOOL _didComputeCfHtmlData;

    NSData *_cachedRawHtmlUtf8Data;
    BOOL _didComputeRawHtmlUtf8Data;

    NSData *_cachedPngData;
    BOOL _didComputePngData;

    NSData *_cachedDibData;
    BOOL _didComputeDibData;

    NSData *_cachedDibV5Data;
    BOOL _didComputeDibV5Data;

    NSData *_cachedBmpFileData;
    BOOL _didComputeBmpFileData;
}
@end

@implementation ClipboardSnapshot

- (instancetype)initWithPlainText:(nullable NSString *)plainText
                       htmlString:(nullable NSString *)htmlString
                  sourceImageData:(nullable NSData *)sourceImageData
{
    if ((self = [super init]))
    {
        _plainText = [plainText copy];
        _htmlString = [htmlString copy];
        if (sourceImageData && [sourceImageData length] > 0 && [sourceImageData length] <= kClipboardCodecMaxPayloadBytes)
        {
            _sourceImageData = [sourceImageData copy];
        }
    }
    return self;
}

- (BOOL)hasText
{
    return _plainText != nil && [_plainText length] > 0;
}

- (BOOL)hasHtml
{
    return _htmlString != nil && [_htmlString length] > 0;
}

- (BOOL)hasImage
{
    return _sourceImageData != nil && [_sourceImageData length] > 0;
}

- (BOOL)isEmpty
{
    return ![self hasText] && ![self hasHtml] && ![self hasImage];
}

- (nullable NSData *)unicodeTextData
{
    @synchronized (self)
    {
        if (!_didComputeUnicodeTextData)
        {
            _cachedUnicodeTextData = [ClipboardCodec unicodeClipboardDataFromString:_plainText];
            _didComputeUnicodeTextData = YES;
        }
        return _cachedUnicodeTextData;
    }
}

- (nullable NSData *)utf8CrLfData
{
    @synchronized (self)
    {
        if (!_didComputeUtf8CrLfData)
        {
            _cachedUtf8CrLfData = [ClipboardCodec utf8CrLfClipboardDataFromString:_plainText];
            _didComputeUtf8CrLfData = YES;
        }
        return _cachedUtf8CrLfData;
    }
}

- (nullable NSData *)cfHtmlData
{
    @synchronized (self)
    {
        if (!_didComputeCfHtmlData)
        {
            _cachedCfHtmlData = [ClipboardCodec cfHtmlDataFromHtmlString:_htmlString];
            _didComputeCfHtmlData = YES;
        }
        return _cachedCfHtmlData;
    }
}

- (nullable NSData *)rawHtmlUtf8Data
{
    @synchronized (self)
    {
        if (!_didComputeRawHtmlUtf8Data)
        {
            if (_htmlString && [_htmlString length] > 0)
            {
                NSData *d = [_htmlString dataUsingEncoding:NSUTF8StringEncoding];
                if (d && [d length] <= kClipboardCodecMaxPayloadBytes)
                {
                    _cachedRawHtmlUtf8Data = d;
                }
            }
            _didComputeRawHtmlUtf8Data = YES;
        }
        return _cachedRawHtmlUtf8Data;
    }
}

- (nullable NSData *)pngData
{
    @synchronized (self)
    {
        if (!_didComputePngData)
        {
            _cachedPngData = [ClipboardCodec pngDataFromImageData:_sourceImageData];
            _didComputePngData = YES;
        }
        return _cachedPngData;
    }
}

- (nullable NSData *)dibData
{
    @synchronized (self)
    {
        if (!_didComputeDibData)
        {
            _cachedDibData = [ClipboardCodec dibDataFromImageData:_sourceImageData];
            _didComputeDibData = YES;
        }
        return _cachedDibData;
    }
}

- (nullable NSData *)dibV5Data
{
    @synchronized (self)
    {
        if (!_didComputeDibV5Data)
        {
            _cachedDibV5Data = [ClipboardCodec dibV5DataFromImageData:_sourceImageData];
            _didComputeDibV5Data = YES;
        }
        return _cachedDibV5Data;
    }
}

- (nullable NSData *)bmpFileData
{
    @synchronized (self)
    {
        if (!_didComputeBmpFileData)
        {
            _cachedBmpFileData = [ClipboardCodec bmpFileDataFromImageData:_sourceImageData];
            _didComputeBmpFileData = YES;
        }
        return _cachedBmpFileData;
    }
}

@end

#pragma mark - ClipboardCodec

@implementation ClipboardCodec

+ (ClipboardSnapshot *)snapshotFromPasteboard:(nullable NSPasteboard *)pasteboard
{
    if (!pasteboard)
    {
        return [[ClipboardSnapshot alloc] initWithPlainText:nil htmlString:nil sourceImageData:nil];
    }

    NSArray<NSPasteboardType> *types = [pasteboard types];
    BOOL hasFileURLType = [types containsObject:NSPasteboardTypeFileURL] ||
                          [types containsObject:@"NSFilenamesPboardType"];

    if (hasFileURLType)
    {
        NSArray<NSURL *> *fileURLs = [pasteboard readObjectsForClasses:@[[NSURL class]]
                                                              options:@{NSPasteboardURLReadingFileURLsOnlyKey: @YES}];
        if ([fileURLs count] == 1)
        {
            uint64_t fileSize = 0;
            NSURL *url = fileURLs.firstObject;
            if (IsLocalRasterImageFileURL(url, &fileSize))
            {
                NSData *fileData = [NSData dataWithContentsOfURL:url options:NSDataReadingMappedIfSafe error:nil];
                if (fileData && [fileData length] > 0 && [fileData length] <= kClipboardCodecMaxPayloadBytes)
                {
                    return [[ClipboardSnapshot alloc] initWithPlainText:nil
                                                             htmlString:nil
                                                        sourceImageData:fileData];
                }
            }
        }

        // For non-image files or multi-file selections, ignore Finder's generic file-type icon TIFF.
        NSString *plainText = [pasteboard stringForType:NSPasteboardTypeString];
        NSString *htmlString = [pasteboard stringForType:NSPasteboardTypeHTML];
        if ([plainText length] == 0)
            plainText = nil;
        if ([htmlString length] == 0)
            htmlString = nil;
        return [[ClipboardSnapshot alloc] initWithPlainText:plainText
                                                 htmlString:htmlString
                                            sourceImageData:nil];
    }

    NSString *plainText = [pasteboard stringForType:NSPasteboardTypeString];
    if ([plainText length] == 0)
        plainText = nil;

    NSString *htmlString = [pasteboard stringForType:NSPasteboardTypeHTML];
    if ([htmlString length] == 0)
        htmlString = nil;

    // Mixed text + bitmap copies (e.g. Excel cells): omit auxiliary bitmap preview when plain text exists.
    if (plainText != nil)
    {
        return [[ClipboardSnapshot alloc] initWithPlainText:plainText
                                                 htmlString:htmlString
                                            sourceImageData:nil];
    }

    NSData *imageData = [pasteboard dataForType:NSPasteboardTypePNG];
    if (!imageData || [imageData length] == 0)
        imageData = [pasteboard dataForType:NSPasteboardTypeTIFF];

    if (imageData && [imageData length] > 0 && [imageData length] <= kClipboardCodecMaxPayloadBytes)
    {
        // Image-only paste (screenshots, Preview, browser "Copy Image").
        return [[ClipboardSnapshot alloc] initWithPlainText:nil
                                                 htmlString:nil
                                            sourceImageData:imageData];
    }

    if (htmlString != nil)
    {
        NSString *synthesizedPlain = [self plainTextFromHtmlString:htmlString];
        return [[ClipboardSnapshot alloc] initWithPlainText:synthesizedPlain
                                                 htmlString:htmlString
                                            sourceImageData:nil];
    }

    return [[ClipboardSnapshot alloc] initWithPlainText:nil htmlString:nil sourceImageData:nil];
}

#pragma mark - Text Helpers

+ (nullable NSString *)stringFromUnicodeClipboardData:(nullable NSData *)data
{
    if (!data || [data length] < 2 || [data length] > kClipboardCodecMaxPayloadBytes)
        return nil;

    const uint8_t *bytes = (const uint8_t *)[data bytes];
    NSUInteger evenByteLength = [data length] & ~(NSUInteger)1;
    NSUInteger byteLength = evenByteLength;

    for (NSUInteger i = 0; i < evenByteLength; i += 2)
    {
        if (bytes[i] == 0 && bytes[i + 1] == 0)
        {
            byteLength = i;
            break;
        }
    }

    NSString *text = [[NSString alloc] initWithBytes:bytes
                                              length:byteLength
                                            encoding:NSUTF16LittleEndianStringEncoding];
    if (!text)
        return nil;

    return [text stringByReplacingOccurrencesOfString:@"\r\n" withString:@"\n"];
}

+ (nullable NSData *)unicodeClipboardDataFromString:(nullable NSString *)string
{
    if (!string)
        return nil;

    NSString *normalized = [[[string stringByReplacingOccurrencesOfString:@"\r\n" withString:@"\n"]
                             stringByReplacingOccurrencesOfString:@"\r" withString:@"\n"]
                            stringByReplacingOccurrencesOfString:@"\n" withString:@"\r\n"];
    NSData *encoded = [normalized dataUsingEncoding:NSUTF16LittleEndianStringEncoding];
    if (!encoded || [encoded length] + 2 > kClipboardCodecMaxPayloadBytes)
        return nil;

    NSMutableData *result = [NSMutableData dataWithCapacity:[encoded length] + 2];
    [result appendData:encoded];
    const uint8_t nul[2] = { 0x00, 0x00 };
    [result appendBytes:nul length:2];
    return result;
}

+ (nullable NSString *)stringFromUtf8ClipboardData:(nullable NSData *)data
{
    if (!data || [data length] == 0 || [data length] > kClipboardCodecMaxPayloadBytes)
        return nil;

    const uint8_t *bytes = (const uint8_t *)[data bytes];
    NSUInteger len = [data length];
    for (NSUInteger i = 0; i < len; i++)
    {
        if (bytes[i] == 0)
        {
            len = i;
            break;
        }
    }

    NSString *text = DecodeUtf8OrFallback(bytes, len);
    if (!text)
        return nil;

    return [text stringByReplacingOccurrencesOfString:@"\r\n" withString:@"\n"];
}

+ (nullable NSData *)utf8CrLfClipboardDataFromString:(nullable NSString *)string
{
    if (!string)
        return nil;

    NSString *normalized = [[[string stringByReplacingOccurrencesOfString:@"\r\n" withString:@"\n"]
                             stringByReplacingOccurrencesOfString:@"\r" withString:@"\n"]
                            stringByReplacingOccurrencesOfString:@"\n" withString:@"\r\n"];
    NSData *encoded = [normalized dataUsingEncoding:NSUTF8StringEncoding];
    if (!encoded || [encoded length] + 1 > kClipboardCodecMaxPayloadBytes)
        return nil;

    NSMutableData *result = [NSMutableData dataWithCapacity:[encoded length] + 1];
    [result appendData:encoded];
    const uint8_t nul = 0x00;
    [result appendBytes:&nul length:1];
    return result;
}

+ (nullable NSString *)stringFromAnsiClipboardData:(nullable NSData *)data
{
    if (!data || [data length] == 0 || [data length] > kClipboardCodecMaxPayloadBytes)
        return nil;

    const uint8_t *bytes = (const uint8_t *)[data bytes];
    NSUInteger len = [data length];
    for (NSUInteger i = 0; i < len; i++)
    {
        if (bytes[i] == 0)
        {
            len = i;
            break;
        }
    }

    NSString *text = [[NSString alloc] initWithBytes:bytes length:len encoding:NSWindowsCP1252StringEncoding];
    if (!text)
        text = [[NSString alloc] initWithBytes:bytes length:len encoding:NSISOLatin1StringEncoding];
    if (!text)
        return nil;

    return [text stringByReplacingOccurrencesOfString:@"\r\n" withString:@"\n"];
}

#pragma mark - HTML Helpers (CF_HTML / text/html)

+ (nullable NSData *)cfHtmlDataFromHtmlString:(nullable NSString *)html
{
    if (!html || [html length] == 0)
        return nil;

    NSString *cleaned = html;
    if ([cleaned hasPrefix:@"Version:"])
    {
        NSRange htmlTag = [cleaned rangeOfString:@"<" options:0];
        if (htmlTag.location != NSNotFound)
        {
            cleaned = [cleaned substringFromIndex:htmlTag.location];
        }
    }

    NSString *startMarker = @"<!--StartFragment-->";
    NSString *endMarker = @"<!--EndFragment-->";
    NSRange startRange = [cleaned rangeOfString:startMarker];
    NSRange endRange = [cleaned rangeOfString:endMarker];

    NSString *docHtml = nil;
    if (startRange.location != NSNotFound &&
        endRange.location != NSNotFound &&
        NSMaxRange(startRange) <= endRange.location)
    {
        if ([cleaned rangeOfString:@"<html" options:NSCaseInsensitiveSearch].location != NSNotFound)
        {
            docHtml = cleaned;
        }
        else
        {
            docHtml = [NSString stringWithFormat:@"<html>\r\n<body>\r\n%@\r\n</body>\r\n</html>", cleaned];
        }
    }
    else
    {
        docHtml = [NSString stringWithFormat:@"<html>\r\n<body>\r\n%@%@%@\r\n</body>\r\n</html>",
                   startMarker, cleaned, endMarker];
    }

    NSRange docStartMarker = [docHtml rangeOfString:startMarker];
    NSRange docEndMarker = [docHtml rangeOfString:endMarker];
    if (docStartMarker.location == NSNotFound || docEndMarker.location == NSNotFound)
        return nil;

    NSData *docUtf8 = [docHtml dataUsingEncoding:NSUTF8StringEncoding];
    if (!docUtf8)
        return nil;

    NSString *beforeStartFrag = [docHtml substringToIndex:NSMaxRange(docStartMarker)];
    NSString *beforeEndFrag = [docHtml substringToIndex:docEndMarker.location];
    NSUInteger startFragRelBytes = [beforeStartFrag lengthOfBytesUsingEncoding:NSUTF8StringEncoding];
    NSUInteger endFragRelBytes = [beforeEndFrag lengthOfBytesUsingEncoding:NSUTF8StringEncoding];

    NSString *dummyHeader = @"Version:0.9\r\nStartHTML:0000000000\r\nEndHTML:0000000000\r\nStartFragment:0000000000\r\nEndFragment:0000000000\r\n";
    NSUInteger headerLen = [dummyHeader lengthOfBytesUsingEncoding:NSUTF8StringEncoding];

    unsigned long startHTML = (unsigned long)headerLen;
    unsigned long endHTML = (unsigned long)(headerLen + [docUtf8 length]);
    unsigned long startFrag = (unsigned long)(headerLen + startFragRelBytes);
    unsigned long endFrag = (unsigned long)(headerLen + endFragRelBytes);

    NSString *header = [NSString stringWithFormat:@"Version:0.9\r\nStartHTML:%010lu\r\nEndHTML:%010lu\r\nStartFragment:%010lu\r\nEndFragment:%010lu\r\n",
                        startHTML, endHTML, startFrag, endFrag];
    NSData *headerData = [header dataUsingEncoding:NSUTF8StringEncoding];
    if (!headerData || [headerData length] != headerLen)
        return nil;

    NSUInteger totalLen = [headerData length] + [docUtf8 length] + 1;
    if (totalLen > kClipboardCodecMaxPayloadBytes)
        return nil;

    NSMutableData *result = [NSMutableData dataWithCapacity:totalLen];
    [result appendData:headerData];
    [result appendData:docUtf8];
    const uint8_t nul = 0x00;
    [result appendBytes:&nul length:1];
    return result;
}

+ (nullable NSString *)htmlStringFromCfHtmlData:(nullable NSData *)data
{
    if (!data || [data length] == 0 || [data length] > kClipboardCodecMaxPayloadBytes)
        return nil;

    const uint8_t *bytes = (const uint8_t *)[data bytes];
    NSUInteger effectiveLen = [data length];
    while (effectiveLen > 0 && bytes[effectiveLen - 1] == 0)
    {
        effectiveLen--;
    }
    if (effectiveLen == 0)
        return nil;

    NSUInteger headerProbeLen = MIN(effectiveLen, (NSUInteger)1024);
    char headerBuf[1025];
    memcpy(headerBuf, bytes, headerProbeLen);
    headerBuf[headerProbeLen] = '\0';

    long long startHTML = -1, endHTML = -1, startFrag = -1, endFrag = -1;
    BOOL hasStartHTML = ParseSignedHeaderOffset(headerBuf, "StartHTML:", &startHTML);
    BOOL hasEndHTML = ParseSignedHeaderOffset(headerBuf, "EndHTML:", &endHTML);
    BOOL hasStartFrag = ParseSignedHeaderOffset(headerBuf, "StartFragment:", &startFrag);
    BOOL hasEndFrag = ParseSignedHeaderOffset(headerBuf, "EndFragment:", &endFrag);

    if (hasStartHTML || hasStartFrag)
    {
        if (hasStartHTML && hasEndHTML &&
            startHTML >= 0 && endHTML > startHTML &&
            (uint64_t)endHTML <= (uint64_t)effectiveLen)
        {
            return DecodeUtf8OrFallback(bytes + (NSUInteger)startHTML, (NSUInteger)(endHTML - startHTML));
        }

        if (hasStartFrag && hasEndFrag &&
            startFrag >= 0 && endFrag > startFrag &&
            (uint64_t)endFrag <= (uint64_t)effectiveLen)
        {
            return DecodeUtf8OrFallback(bytes + (NSUInteger)startFrag, (NSUInteger)(endFrag - startFrag));
        }

        // Fallback: start from first '<' tag if offsets were malformed
        for (NSUInteger i = 0; i < effectiveLen; i++)
        {
            if (bytes[i] == '<')
            {
                return DecodeUtf8OrFallback(bytes + i, effectiveLen - i);
            }
        }
        return nil;
    }

    // Headerless text/html payload
    return DecodeUtf8OrFallback(bytes, effectiveLen);
}

+ (nullable NSString *)plainTextFromHtmlString:(nullable NSString *)html
{
    if (!html || [html length] == 0)
        return nil;

    if ([NSThread isMainThread])
    {
        NSData *htmlData = [html dataUsingEncoding:NSUTF8StringEncoding];
        if (htmlData)
        {
            NSDictionary *opts = @{
                NSDocumentTypeDocumentAttribute: NSHTMLTextDocumentType,
                NSCharacterEncodingDocumentAttribute: @(NSUTF8StringEncoding)
            };
            NSAttributedString *attr = [[NSAttributedString alloc] initWithHTML:htmlData
                                                                        options:opts
                                                             documentAttributes:NULL];
            NSString *str = [attr string];
            if ([str length] > 0)
                return str;
        }
    }

    return StripHtmlTagsFallback(html);
}

#pragma mark - Image Encoders (Mac -> Remote)

+ (nullable NSData *)pngDataFromImageData:(nullable NSData *)imageData
{
    CGImageRef image = CreateCGImageFromData(imageData);
    if (!image)
        return nil;

    NSData *png = EncodeCGImageToPNGData(image);
    CGImageRelease(image);
    return png;
}

+ (nullable NSData *)dibDataFromImageData:(nullable NSData *)imageData
{
    CGImageRef image = CreateCGImageFromData(imageData);
    if (!image)
        return nil;

    size_t width = CGImageGetWidth(image);
    size_t height = CGImageGetHeight(image);
    uint64_t pixelBytes64 = (uint64_t)width * (uint64_t)height * 4u;
    if (pixelBytes64 == 0 || 40u + pixelBytes64 > kClipboardCodecMaxPayloadBytes)
    {
        CGImageRelease(image);
        return nil;
    }

    size_t stride = width * 4u;
    NSMutableData *tmpCG = [NSMutableData dataWithLength:height * stride];
    CGColorSpaceRef srgb = CreateSRGBColorSpace();
    CGContextRef ctx = CGBitmapContextCreate([tmpCG mutableBytes],
                                             width,
                                             height,
                                             8,
                                             stride,
                                             srgb,
                                             kCGBitmapByteOrder32Little | kCGImageAlphaNoneSkipFirst);
    CGColorSpaceRelease(srgb);
    if (!ctx)
    {
        CGImageRelease(image);
        return nil;
    }

    // Composite onto opaque white for legacy CF_DIB consumers that ignore alpha.
    CGContextSetRGBFillColor(ctx, 1.0, 1.0, 1.0, 1.0);
    CGContextFillRect(ctx, CGRectMake(0, 0, (CGFloat)width, (CGFloat)height));
    CGContextDrawImage(ctx, CGRectMake(0, 0, (CGFloat)width, (CGFloat)height), image);
    CGContextRelease(ctx);
    CGImageRelease(image);

    NSMutableData *dib = [NSMutableData dataWithLength:(NSUInteger)(40u + pixelBytes64)];
    uint8_t *outBytes = (uint8_t *)[dib mutableBytes];
    WriteUInt32LE(outBytes + 0, 40u);                  // biSize
    WriteInt32LE(outBytes + 4, (int32_t)width);        // biWidth
    WriteInt32LE(outBytes + 8, (int32_t)height);       // biHeight (bottom-up)
    WriteUInt16LE(outBytes + 12, 1u);                  // biPlanes
    WriteUInt16LE(outBytes + 14, 32u);                 // biBitCount
    WriteUInt32LE(outBytes + 16, 0u);                  // biCompression = BI_RGB
    WriteUInt32LE(outBytes + 20, (uint32_t)pixelBytes64); // biSizeImage
    WriteInt32LE(outBytes + 24, 3780);                 // ~96 DPI
    WriteInt32LE(outBytes + 28, 3780);
    WriteUInt32LE(outBytes + 32, 0u);                  // biClrUsed
    WriteUInt32LE(outBytes + 36, 0u);                  // biClrImportant

    const uint8_t *srcPixels = (const uint8_t *)[tmpCG bytes];
    uint8_t *dstPixels = outBytes + 40;
    for (size_t y = 0; y < height; y++)
    {
        const uint8_t *srcRow = srcPixels + (height - 1u - y) * stride;
        uint8_t *dstRow = dstPixels + y * stride;
        memcpy(dstRow, srcRow, stride);
        for (size_t x = 0; x < width; x++)
        {
            dstRow[x * 4u + 3u] = 0xFFu;
        }
    }

    return dib;
}

+ (nullable NSData *)dibV5DataFromImageData:(nullable NSData *)imageData
{
    CGImageRef image = CreateCGImageFromData(imageData);
    if (!image)
        return nil;

    size_t width = CGImageGetWidth(image);
    size_t height = CGImageGetHeight(image);
    uint64_t pixelBytes64 = (uint64_t)width * (uint64_t)height * 4u;
    if (pixelBytes64 == 0 || 124u + pixelBytes64 > kClipboardCodecMaxPayloadBytes)
    {
        CGImageRelease(image);
        return nil;
    }

    size_t stride = width * 4u;
    NSMutableData *tmpCG = [NSMutableData dataWithLength:height * stride];
    CGColorSpaceRef srgb = CreateSRGBColorSpace();
    CGContextRef ctx = CGBitmapContextCreate([tmpCG mutableBytes],
                                             width,
                                             height,
                                             8,
                                             stride,
                                             srgb,
                                             kCGBitmapByteOrder32Little | kCGImageAlphaPremultipliedFirst);
    CGColorSpaceRelease(srgb);
    if (!ctx)
    {
        CGImageRelease(image);
        return nil;
    }

    CGContextClearRect(ctx, CGRectMake(0, 0, (CGFloat)width, (CGFloat)height));
    CGContextDrawImage(ctx, CGRectMake(0, 0, (CGFloat)width, (CGFloat)height), image);
    CGContextRelease(ctx);
    CGImageRelease(image);

    NSMutableData *dibV5 = [NSMutableData dataWithLength:(NSUInteger)(124u + pixelBytes64)];
    uint8_t *outBytes = (uint8_t *)[dibV5 mutableBytes];
    WriteUInt32LE(outBytes + 0, 124u);                    // bV5Size
    WriteInt32LE(outBytes + 4, (int32_t)width);           // bV5Width
    WriteInt32LE(outBytes + 8, (int32_t)height);          // bV5Height (bottom-up)
    WriteUInt16LE(outBytes + 12, 1u);                     // bV5Planes
    WriteUInt16LE(outBytes + 14, 32u);                    // bV5BitCount
    WriteUInt32LE(outBytes + 16, 3u);                     // bV5Compression = BI_BITFIELDS
    WriteUInt32LE(outBytes + 20, (uint32_t)pixelBytes64); // bV5SizeImage
    WriteInt32LE(outBytes + 24, 3780);
    WriteInt32LE(outBytes + 28, 3780);
    WriteUInt32LE(outBytes + 40, 0x00FF0000u);            // bV5RedMask
    WriteUInt32LE(outBytes + 44, 0x0000FF00u);            // bV5GreenMask
    WriteUInt32LE(outBytes + 48, 0x000000FFu);            // bV5BlueMask
    WriteUInt32LE(outBytes + 52, 0xFF000000u);            // bV5AlphaMask
    WriteUInt32LE(outBytes + 56, 0x73524742u);            // bV5CSType = 'sRGB'
    WriteUInt32LE(outBytes + 108, 4u);                    // bV5Intent = LCS_GM_IMAGES

    const uint8_t *srcPixels = (const uint8_t *)[tmpCG bytes];
    uint8_t *dstPixels = outBytes + 124;
    for (size_t y = 0; y < height; y++)
    {
        const uint8_t *srcRow = srcPixels + (height - 1u - y) * stride;
        uint8_t *dstRow = dstPixels + y * stride;
        for (size_t x = 0; x < width; x++)
        {
            uint8_t b = srcRow[x * 4u + 0u];
            uint8_t g = srcRow[x * 4u + 1u];
            uint8_t r = srcRow[x * 4u + 2u];
            uint8_t a = srcRow[x * 4u + 3u];
            if (a == 0u)
            {
                b = g = r = 0u;
            }
            else if (a < 255u)
            {
                unsigned half = a / 2u;
                unsigned ub = ((unsigned)b * 255u + half) / a;
                unsigned ug = ((unsigned)g * 255u + half) / a;
                unsigned ur = ((unsigned)r * 255u + half) / a;
                b = (uint8_t)(ub > 255u ? 255u : ub);
                g = (uint8_t)(ug > 255u ? 255u : ug);
                r = (uint8_t)(ur > 255u ? 255u : ur);
            }
            dstRow[x * 4u + 0u] = b;
            dstRow[x * 4u + 1u] = g;
            dstRow[x * 4u + 2u] = r;
            dstRow[x * 4u + 3u] = a;
        }
    }

    return dibV5;
}

+ (nullable NSData *)bmpFileDataFromImageData:(nullable NSData *)imageData
{
    NSData *dib = [self dibDataFromImageData:imageData];
    if (!dib || 14u + [dib length] > kClipboardCodecMaxPayloadBytes)
        return nil;

    NSMutableData *bmp = [NSMutableData dataWithCapacity:14u + [dib length]];
    uint8_t hdr[14];
    memset(hdr, 0, sizeof(hdr));
    hdr[0] = 'B';
    hdr[1] = 'M';
    WriteUInt32LE(hdr + 2, (uint32_t)(14u + [dib length]));
    WriteUInt32LE(hdr + 10, 14u + 40u);
    [bmp appendBytes:hdr length:14];
    [bmp appendData:dib];
    return bmp;
}

#pragma mark - Image Decoders (Remote -> Mac)

+ (nullable NSData *)pngDataFromStandardImageData:(nullable NSData *)imageData
{
    return [self pngDataFromImageData:imageData];
}

+ (nullable NSData *)pngDataFromDibData:(nullable NSData *)dibData
{
    if (!dibData || [dibData length] < 40u || [dibData length] > kClipboardCodecMaxPayloadBytes)
        return nil;

    const uint8_t *bytes = (const uint8_t *)[dibData bytes];
    NSUInteger len = [dibData length];

    uint32_t biSize = ReadUInt32LE(bytes + 0);
    if (biSize < 40u || biSize > len)
        return nil;

    int32_t rawWidth = ReadInt32LE(bytes + 4);
    int32_t rawHeight = ReadInt32LE(bytes + 8);
    uint16_t planes = ReadUInt16LE(bytes + 12);
    uint16_t bpp = ReadUInt16LE(bytes + 14);
    uint32_t compression = ReadUInt32LE(bytes + 16);
    uint32_t clrUsed = ReadUInt32LE(bytes + 32);

    if (planes != 1u || rawWidth <= 0 || rawHeight == 0)
        return nil;

    NSUInteger width = (NSUInteger)rawWidth;
    BOOL topDown = (rawHeight < 0);
    uint64_t absHeight64 = (rawHeight < 0) ? (uint64_t)(-(int64_t)rawHeight) : (uint64_t)rawHeight;
    if (width > kClipboardCodecMaxImageDimension || absHeight64 > kClipboardCodecMaxImageDimension)
        return nil;
    NSUInteger height = (NSUInteger)absHeight64;

    if (compression != 0u && compression != 3u)
        return nil;

    if (compression == 3u && bpp != 16u && bpp != 32u)
        return nil;

    if (bpp != 1u && bpp != 4u && bpp != 8u && bpp != 16u && bpp != 24u && bpp != 32u)
        return nil;

    uint32_t rMask = 0, gMask = 0, bMask = 0, aMask = 0;
    NSUInteger extraMaskBytes = 0;
    if (compression == 3u)
    {
        if (biSize >= 52u)
        {
            rMask = ReadUInt32LE(bytes + 40);
            gMask = ReadUInt32LE(bytes + 44);
            bMask = ReadUInt32LE(bytes + 48);
            if (biSize >= 56u)
                aMask = ReadUInt32LE(bytes + 52);
        }
        else
        {
            if (biSize + 12u > len)
                return nil;
            rMask = ReadUInt32LE(bytes + biSize + 0);
            gMask = ReadUInt32LE(bytes + biSize + 4);
            bMask = ReadUInt32LE(bytes + biSize + 8);
            extraMaskBytes = 12u;
        }
    }
    else if (bpp == 16u)
    {
        rMask = 0x7C00u;
        gMask = 0x03E0u;
        bMask = 0x001Fu;
        aMask = 0u;
    }
    else if (bpp == 32u)
    {
        rMask = 0x00FF0000u;
        gMask = 0x0000FF00u;
        bMask = 0x000000FFu;
        aMask = 0xFF000000u;
    }

    NSUInteger numColors = 0;
    if (bpp <= 8u)
    {
        numColors = (clrUsed > 0u) ? (NSUInteger)clrUsed : (1u << bpp);
        if (numColors > 256u)
            return nil;
    }
    else if (clrUsed > 0u)
    {
        if (clrUsed > 256u)
            return nil;
        numColors = (NSUInteger)clrUsed;
    }

    uint64_t paletteOffset64 = (uint64_t)biSize + (uint64_t)extraMaskBytes;
    uint64_t paletteBytes64 = (uint64_t)numColors * 4u;
    uint64_t pixelOffset64 = paletteOffset64 + paletteBytes64;
    uint64_t rowStride64 = (((uint64_t)width * (uint64_t)bpp + 31u) / 32u) * 4u;
    uint64_t totalPixelBytes64 = rowStride64 * (uint64_t)height;

    if (pixelOffset64 > len || totalPixelBytes64 > len - pixelOffset64)
        return nil;

    uint64_t rgbaBytes64 = (uint64_t)width * (uint64_t)height * 4u;
    if (rgbaBytes64 == 0 || rgbaBytes64 > kClipboardCodecMaxPayloadBytes)
        return nil;

    const uint8_t *palette = bytes + (NSUInteger)paletteOffset64;
    const uint8_t *srcPixels = bytes + (NSUInteger)pixelOffset64;
    NSUInteger rowStride = (NSUInteger)rowStride64;

    NSMutableData *rgbaData = [NSMutableData dataWithLength:(NSUInteger)rgbaBytes64];
    uint8_t *rgba = (uint8_t *)[rgbaData mutableBytes];
    BOOL anyNonZeroAlpha = NO;

    for (NSUInteger y = 0; y < height; y++)
    {
        NSUInteger srcY = topDown ? y : (height - 1u - y);
        const uint8_t *srcRow = srcPixels + srcY * rowStride;
        uint8_t *dstRow = rgba + y * width * 4u;

        if (bpp == 32u)
        {
            for (NSUInteger x = 0; x < width; x++)
            {
                uint32_t px = ReadUInt32LE(srcRow + x * 4u);
                uint8_t r = ExtractChannelFromMask(px, rMask);
                uint8_t g = ExtractChannelFromMask(px, gMask);
                uint8_t b = ExtractChannelFromMask(px, bMask);
                uint8_t a = (aMask != 0u) ? ExtractChannelFromMask(px, aMask) : 0xFFu;
                if (a != 0u)
                    anyNonZeroAlpha = YES;
                dstRow[x * 4u + 0u] = r;
                dstRow[x * 4u + 1u] = g;
                dstRow[x * 4u + 2u] = b;
                dstRow[x * 4u + 3u] = a;
            }
        }
        else if (bpp == 24u)
        {
            for (NSUInteger x = 0; x < width; x++)
            {
                dstRow[x * 4u + 0u] = srcRow[x * 3u + 2u];
                dstRow[x * 4u + 1u] = srcRow[x * 3u + 1u];
                dstRow[x * 4u + 2u] = srcRow[x * 3u + 0u];
                dstRow[x * 4u + 3u] = 0xFFu;
            }
        }
        else if (bpp == 16u)
        {
            for (NSUInteger x = 0; x < width; x++)
            {
                uint16_t px = ReadUInt16LE(srcRow + x * 2u);
                dstRow[x * 4u + 0u] = ExtractChannelFromMask(px, rMask);
                dstRow[x * 4u + 1u] = ExtractChannelFromMask(px, gMask);
                dstRow[x * 4u + 2u] = ExtractChannelFromMask(px, bMask);
                dstRow[x * 4u + 3u] = (aMask != 0u) ? ExtractChannelFromMask(px, aMask) : 0xFFu;
                if (dstRow[x * 4u + 3u] != 0u)
                    anyNonZeroAlpha = YES;
            }
        }
        else
        {
            for (NSUInteger x = 0; x < width; x++)
            {
                NSUInteger idx = 0;
                if (bpp == 8u)
                {
                    idx = srcRow[x];
                }
                else if (bpp == 4u)
                {
                    uint8_t byteVal = srcRow[x >> 1];
                    idx = (x & 1u) ? (byteVal & 0x0Fu) : ((byteVal >> 4) & 0x0Fu);
                }
                else
                {
                    uint8_t byteVal = srcRow[x >> 3];
                    idx = (byteVal >> (7u - (x & 7u))) & 1u;
                }

                if (idx < numColors)
                {
                    dstRow[x * 4u + 0u] = palette[idx * 4u + 2u];
                    dstRow[x * 4u + 1u] = palette[idx * 4u + 1u];
                    dstRow[x * 4u + 2u] = palette[idx * 4u + 0u];
                }
                else
                {
                    dstRow[x * 4u + 0u] = 0u;
                    dstRow[x * 4u + 1u] = 0u;
                    dstRow[x * 4u + 2u] = 0u;
                }
                dstRow[x * 4u + 3u] = 0xFFu;
            }
        }
    }

    // Windows 32-bit GDI BI_RGB BGRX bitmaps routinely leave the unused alpha byte as 0x00.
    // Promote all-zero alpha to opaque 0xFF so screenshots and Paint copies aren't invisible.
    if ((bpp == 32u || bpp == 16u) && !anyNonZeroAlpha)
    {
        NSUInteger count = width * height;
        for (NSUInteger i = 0; i < count; i++)
        {
            rgba[i * 4u + 3u] = 0xFFu;
        }
    }

    CGColorSpaceRef srgb = CreateSRGBColorSpace();
    CGDataProviderRef provider = CGDataProviderCreateWithCFData((__bridge CFDataRef)rgbaData);
    if (!provider)
    {
        CGColorSpaceRelease(srgb);
        return nil;
    }

    CGImageRef cgImage = CGImageCreate(width,
                                       height,
                                       8,
                                       32,
                                       width * 4u,
                                       srgb,
                                       kCGBitmapByteOrder32Big | kCGImageAlphaLast,
                                       provider,
                                       NULL,
                                       false,
                                       kCGRenderingIntentDefault);
    CGDataProviderRelease(provider);
    CGColorSpaceRelease(srgb);

    if (!cgImage)
        return nil;

    NSData *png = EncodeCGImageToPNGData(cgImage);
    CGImageRelease(cgImage);
    return png;
}

#pragma mark - Pasteboard Writer

+ (NSInteger)writeText:(nullable NSString *)text
                  html:(nullable NSString *)html
               pngData:(nullable NSData *)pngData
          toPasteboard:(nullable NSPasteboard *)pasteboard
{
    if (!pasteboard)
        return 0;

    BOOL hasText = (text != nil && [text length] > 0);
    BOOL hasHtml = (html != nil && [html length] > 0);
    BOOL hasPng = (pngData != nil && [pngData length] > 0);

    if (!hasText && !hasHtml && !hasPng)
        return [pasteboard changeCount];

    NSPasteboardItem *item = [[NSPasteboardItem alloc] init];
    if (hasText || hasHtml)
    {
        NSString *plainOut = hasText ? text : [self plainTextFromHtmlString:html];
        if (plainOut && [plainOut length] > 0)
            [item setString:plainOut forType:NSPasteboardTypeString];
        if (hasHtml)
            [item setString:html forType:NSPasteboardTypeHTML];
    }
    else if (hasPng)
    {
        [item setData:pngData forType:NSPasteboardTypePNG];
    }

    [pasteboard clearContents];
    [pasteboard writeObjects:@[item]];
    return [pasteboard changeCount];
}

@end
