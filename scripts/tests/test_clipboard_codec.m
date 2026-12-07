//
//  test_clipboard_codec.m
//  Automated unit tests for ClipboardCodec and FreeRDP 3.34.2 headers.
//

#import <Cocoa/Cocoa.h>
#import <ImageIO/ImageIO.h>
#include <stdio.h>
#include <string.h>
#include <stdlib.h>
#include <freerdp/version.h>
#import "ClipboardCodec.h"

static int gFailures = 0;

#define ASSERT_TRUE(cond, msg) do { \
    if (!(cond)) { \
        fprintf(stderr, "FAIL [%s:%d]: %s\n", __FILE__, __LINE__, (msg)); \
        gFailures++; \
    } \
} while (0)

#define ASSERT_EQ_INT(actual, expected, msg) do { \
    long long _a = (long long)(actual); \
    long long _e = (long long)(expected); \
    if (_a != _e) { \
        fprintf(stderr, "FAIL [%s:%d]: %s (got %lld, expected %lld)\n", __FILE__, __LINE__, (msg), _a, _e); \
        gFailures++; \
    } \
} while (0)

static void WriteU16LE(uint8_t *p, uint16_t v)
{
    p[0] = (uint8_t)(v & 0xFFu);
    p[1] = (uint8_t)((v >> 8) & 0xFFu);
}

static void WriteU32LE(uint8_t *p, uint32_t v)
{
    p[0] = (uint8_t)(v & 0xFFu);
    p[1] = (uint8_t)((v >> 8) & 0xFFu);
    p[2] = (uint8_t)((v >> 16) & 0xFFu);
    p[3] = (uint8_t)((v >> 24) & 0xFFu);
}

static void WriteI32LE(uint8_t *p, int32_t v)
{
    WriteU32LE(p, (uint32_t)v);
}

static NSData *CreateTestPNG(size_t width, size_t height, const uint8_t *rgbaPixels)
{
    NSData *raw = [NSData dataWithBytes:rgbaPixels length:width * height * 4];
    CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGDataProviderRef prov = CGDataProviderCreateWithCFData((__bridge CFDataRef)raw);
    CGImageRef img = CGImageCreate(width, height, 8, 32, width * 4, cs,
                                   kCGBitmapByteOrder32Big | kCGImageAlphaLast,
                                   prov, NULL, false, kCGRenderingIntentDefault);
    NSMutableData *out = [NSMutableData data];
    CGImageDestinationRef dest = CGImageDestinationCreateWithData((__bridge CFMutableDataRef)out,
                                                                CFSTR("public.png"), 1, NULL);
    CGImageDestinationAddImage(dest, img, NULL);
    CGImageDestinationFinalize(dest);
    CFRelease(dest);
    CGImageRelease(img);
    CGDataProviderRelease(prov);
    CGColorSpaceRelease(cs);
    return out;
}

static BOOL DecodePNGToRGBA(NSData *pngData, size_t *outW, size_t *outH, NSMutableData **outRGBA)
{
    if (!pngData) return NO;
    CGImageSourceRef src = CGImageSourceCreateWithData((__bridge CFDataRef)pngData, NULL);
    if (!src || CGImageSourceGetCount(src) == 0)
    {
        if (src) CFRelease(src);
        return NO;
    }
    CGImageRef img = CGImageSourceCreateImageAtIndex(src, 0, NULL);
    CFRelease(src);
    if (!img) return NO;

    size_t w = CGImageGetWidth(img);
    size_t h = CGImageGetHeight(img);
    NSMutableData *rgba = [NSMutableData dataWithLength:w * h * 4];
    CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef ctx = CGBitmapContextCreate([rgba mutableBytes], w, h, 8, w * 4, cs,
                                             kCGBitmapByteOrder32Big | kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(cs);
    CGContextClearRect(ctx, CGRectMake(0, 0, w, h));
    CGContextDrawImage(ctx, CGRectMake(0, 0, w, h), img);
    CGContextRelease(ctx);
    CGImageRelease(img);

    if (outW) *outW = w;
    if (outH) *outH = h;
    if (outRGBA) *outRGBA = rgba;
    return YES;
}

static void testFreeRDPVersion(void)
{
    ASSERT_EQ_INT(FREERDP_VERSION_MAJOR, 3, "FreeRDP major version");
    ASSERT_EQ_INT(FREERDP_VERSION_MINOR, 34, "FreeRDP minor version");
    ASSERT_EQ_INT(FREERDP_VERSION_REVISION, 2, "FreeRDP revision");
    ASSERT_TRUE(strcmp(FREERDP_VERSION_FULL, "3.34.2") == 0, "FREERDP_VERSION_FULL should be 3.34.2");
}

static void testTextCodecs(void)
{
    NSString *src = @"Hello Привіт 🚀\nLine 2";
    NSData *uni = [ClipboardCodec unicodeClipboardDataFromString:src];
    ASSERT_TRUE(uni != nil, "unicodeClipboardDataFromString non-nil");
    const uint8_t *ub = (const uint8_t *)[uni bytes];
    ASSERT_TRUE([uni length] >= 2 && ub[[uni length] - 2] == 0 && ub[[uni length] - 1] == 0,
                "CF_UNICODETEXT ends with 2-byte NUL");

    // Append garbage after NUL and an odd stray byte to verify safe truncation
    NSMutableData *padded = [NSMutableData dataWithData:uni];
    const uint8_t extra[5] = { 'X', 0, 'Y', 0, 0x7F };
    [padded appendBytes:extra length:sizeof(extra)];
    NSString *roundTrip = [ClipboardCodec stringFromUnicodeClipboardData:padded];
    ASSERT_TRUE([roundTrip isEqualToString:src], "CF_UNICODETEXT stops at NUL and normalizes CRLF");

    NSData *utf8 = [ClipboardCodec utf8CrLfClipboardDataFromString:src];
    ASSERT_TRUE(utf8 != nil && ((const uint8_t *)[utf8 bytes])[[utf8 length] - 1] == 0,
                "UTF-8 clipboard payload is NUL-terminated");
    NSString *utf8RoundTrip = [ClipboardCodec stringFromUtf8ClipboardData:utf8];
    ASSERT_TRUE([utf8RoundTrip isEqualToString:src], "UTF-8 clipboard round-trip");
}

static void testHtmlCodecs(void)
{
    NSString *snippet = @"<b>Bold Привіт 🚀 日本語</b>";
    NSData *cfHtml = [ClipboardCodec cfHtmlDataFromHtmlString:snippet];
    ASSERT_TRUE(cfHtml != nil && [cfHtml length] > 0, "cfHtmlDataFromHtmlString non-nil");
    const uint8_t *cb = (const uint8_t *)[cfHtml bytes];
    ASSERT_TRUE(cb[[cfHtml length] - 1] == 0, "CF_HTML ends with NUL byte");

    NSString *cfStr = [[NSString alloc] initWithBytes:cb length:[cfHtml length] - 1 encoding:NSUTF8StringEncoding];
    ASSERT_TRUE([cfStr containsString:@"Version:0.9\r\n"], "CF_HTML Version header present");

    // Verify exact UTF-8 byte offsets
    NSRange shRange = [cfStr rangeOfString:@"StartHTML:"];
    NSRange ehRange = [cfStr rangeOfString:@"EndHTML:"];
    NSRange sfRange = [cfStr rangeOfString:@"StartFragment:"];
    NSRange efRange = [cfStr rangeOfString:@"EndFragment:"];
    long startHTML = strtol([[cfStr substringWithRange:NSMakeRange(NSMaxRange(shRange), 10)] UTF8String], NULL, 10);
    long endHTML = strtol([[cfStr substringWithRange:NSMakeRange(NSMaxRange(ehRange), 10)] UTF8String], NULL, 10);
    long startFrag = strtol([[cfStr substringWithRange:NSMakeRange(NSMaxRange(sfRange), 10)] UTF8String], NULL, 10);
    long endFrag = strtol([[cfStr substringWithRange:NSMakeRange(NSMaxRange(efRange), 10)] UTF8String], NULL, 10);

    ASSERT_TRUE(startHTML > 0 && endHTML == (long)([cfHtml length] - 1), "EndHTML matches UTF-8 payload end");
    NSString *frag = [[NSString alloc] initWithBytes:cb + startFrag length:(NSUInteger)(endFrag - startFrag) encoding:NSUTF8StringEncoding];
    ASSERT_TRUE([frag isEqualToString:snippet], "StartFragment..EndFragment slices exact multi-byte UTF-8 snippet");

    NSString *decoded = [ClipboardCodec htmlStringFromCfHtmlData:cfHtml];
    ASSERT_TRUE([decoded containsString:snippet], "htmlStringFromCfHtmlData extracts HTML");

    // Windows CF_HTML with StartHTML:-1 and <style> block
    const char *fragOnly =
        "Version:0.9\r\nStartHTML:-1\r\nEndHTML:-1\r\nStartFragment:0000000083\r\nEndFragment:0000000105\r\n"
        "<span>Hi 🚀</span>";
    // Compute real offsets cleanly
    NSString *fragHeader = @"Version:0.9\r\nStartHTML:-1\r\nEndHTML:-1\r\nStartFragment:0000000086\r\nEndFragment:0000000103\r\n";
    NSMutableData *fragData = [NSMutableData dataWithData:[fragHeader dataUsingEncoding:NSUTF8StringEncoding]];
    NSUInteger sOff = [fragData length];
    [fragData appendData:[@"<span>Hi!</span>" dataUsingEncoding:NSUTF8StringEncoding]];
    NSUInteger eOff = [fragData length];
    NSString *realFragHdr = [NSString stringWithFormat:@"Version:0.9\r\nStartHTML:-1\r\nEndHTML:-1\r\nStartFragment:%010lu\r\nEndFragment:%010lu\r\n",
                             (unsigned long)sOff, (unsigned long)eOff];
    NSMutableData *realFragData = [NSMutableData dataWithData:[realFragHdr dataUsingEncoding:NSUTF8StringEncoding]];
    // Recompute with actual header length
    realFragHdr = [NSString stringWithFormat:@"Version:0.9\r\nStartHTML:-1\r\nEndHTML:-1\r\nStartFragment:%010lu\r\nEndFragment:%010lu\r\n",
                   (unsigned long)[realFragHdr length], (unsigned long)([realFragHdr length] + 16)];
    realFragData = [NSMutableData dataWithData:[realFragHdr dataUsingEncoding:NSUTF8StringEncoding]];
    [realFragData appendData:[@"<span>Hi!</span>" dataUsingEncoding:NSUTF8StringEncoding]];
    (void)fragOnly;
    NSString *fragDecoded = [ClipboardCodec htmlStringFromCfHtmlData:realFragData];
    ASSERT_TRUE([fragDecoded isEqualToString:@"<span>Hi!</span>"], "StartHTML:-1 falls back to fragment slice");

    // Headerless text/html
    NSData *rawHtml = [@"<p>Linux HTML</p>\0" dataUsingEncoding:NSUTF8StringEncoding];
    NSString *rawDecoded = [ClipboardCodec htmlStringFromCfHtmlData:rawHtml];
    ASSERT_TRUE([rawDecoded isEqualToString:@"<p>Linux HTML</p>"], "Headerless text/html decoded");

    NSString *plainFallback = [ClipboardCodec plainTextFromHtmlString:@"<p>Hello <b>World</b></p>"];
    ASSERT_TRUE([plainFallback containsString:@"Hello"] && [plainFallback containsString:@"World"],
                "plainTextFromHtmlString extracts readable text");
}

static void testImageCodecs(void)
{
    // 2x2 asymmetric RGBA image:
    // (0,0) top-left = Red opaque
    // (1,0) top-right = Green opaque
    // (0,1) bottom-left = Blue opaque
    // (1,1) bottom-right = Yellow semi-transparent (A=128)
    const uint8_t srcPixels[16] = {
        255,   0,   0, 255,
          0, 255,   0, 255,
          0,   0, 255, 255,
        255, 255,   0, 128
    };
    NSData *srcPng = CreateTestPNG(2, 2, srcPixels);

    // 1. CF_DIB round-trip (orientation + opaque alpha)
    NSData *dib = [ClipboardCodec dibDataFromImageData:srcPng];
    ASSERT_TRUE(dib != nil && [dib length] == 40 + 16, "CF_DIB size is 40 + 2x2x4");
    NSData *pngFromDib = [ClipboardCodec pngDataFromDibData:dib];
    size_t w = 0, h = 0;
    NSMutableData *rgba = nil;
    ASSERT_TRUE(DecodePNGToRGBA(pngFromDib, &w, &h, &rgba), "Decode PNG from CF_DIB");
    ASSERT_EQ_INT(w, 2, "CF_DIB width");
    ASSERT_EQ_INT(h, 2, "CF_DIB height");
    const uint8_t *p = (const uint8_t *)[rgba bytes];
    ASSERT_TRUE(p[0] > 240 && p[1] < 15 && p[2] < 15 && p[3] == 255, "CF_DIB top-left pixel is opaque red");
    ASSERT_TRUE(p[8] < 15 && p[9] < 15 && p[10] > 240 && p[11] == 255, "CF_DIB bottom-left pixel is opaque blue");

    // 2. CF_DIBV5 round-trip (alpha preservation)
    NSData *dibV5 = [ClipboardCodec dibV5DataFromImageData:srcPng];
    ASSERT_TRUE(dibV5 != nil && [dibV5 length] == 124 + 16, "CF_DIBV5 size is 124 + 2x2x4");
    NSData *pngFromDibV5 = [ClipboardCodec pngDataFromDibData:dibV5];
    NSMutableData *rgbaV5 = nil;
    ASSERT_TRUE(DecodePNGToRGBA(pngFromDibV5, &w, &h, &rgbaV5), "Decode PNG from CF_DIBV5");
    const uint8_t *pv5 = (const uint8_t *)[rgbaV5 bytes];
    ASSERT_TRUE(pv5[15] >= 120 && pv5[15] <= 136, "CF_DIBV5 preserves semi-transparent alpha (~128)");

    // 3. BMP file round-trip
    NSData *bmp = [ClipboardCodec bmpFileDataFromImageData:srcPng];
    ASSERT_TRUE(bmp != nil && [bmp length] == 14 + 40 + 16, "image/bmp size is 14 + 40 + 16");
    NSData *pngFromBmp = [ClipboardCodec pngDataFromStandardImageData:bmp];
    ASSERT_TRUE(DecodePNGToRGBA(pngFromBmp, &w, &h, &rgba), "Decode PNG from image/bmp");
    ASSERT_EQ_INT(w, 2, "BMP width");
    ASSERT_EQ_INT(h, 2, "BMP height");

    // 4. Windows GDI 32-bit BI_RGB with all-zero alpha (BGRX) -> promoted to opaque 255
    NSMutableData *gdiZeroAlpha = [NSMutableData dataWithLength:40 + 16];
    uint8_t *gb = (uint8_t *)[gdiZeroAlpha mutableBytes];
    WriteU32LE(gb + 0, 40);
    WriteI32LE(gb + 4, 2);
    WriteI32LE(gb + 8, 2);
    WriteU16LE(gb + 12, 1);
    WriteU16LE(gb + 14, 32);
    WriteU32LE(gb + 16, 0); // BI_RGB
    // Bottom row first (y=1): Blue, Green; Top row (y=0): Red, White; all alpha bytes = 0x00!
    uint8_t bgrx[16] = {
        255,   0,   0, 0,   0, 255,   0, 0,
          0,   0, 255, 0, 255, 255, 255, 0
    };
    memcpy(gb + 40, bgrx, 16);
    NSData *pngGdi = [ClipboardCodec pngDataFromDibData:gdiZeroAlpha];
    ASSERT_TRUE(DecodePNGToRGBA(pngGdi, &w, &h, &rgba), "Decode 32-bit GDI zero-alpha DIB");
    const uint8_t *pg = (const uint8_t *)[rgba bytes];
    ASSERT_EQ_INT(pg[3], 255, "GDI zero-alpha byte promoted to 255");
    ASSERT_EQ_INT(pg[15], 255, "GDI zero-alpha bottom-right promoted to 255");

    // 5. Odd-width 3x1 24-bit BI_RGB with 4-byte row padding (3*3=9 -> padded to 12 bytes)
    NSMutableData *dib24 = [NSMutableData dataWithLength:40 + 12];
    uint8_t *b24 = (uint8_t *)[dib24 mutableBytes];
    WriteU32LE(b24 + 0, 40);
    WriteI32LE(b24 + 4, 3);
    WriteI32LE(b24 + 8, -1); // Top-down negative height
    WriteU16LE(b24 + 12, 1);
    WriteU16LE(b24 + 14, 24);
    WriteU32LE(b24 + 16, 0);
    // BGR triplets: Red, Green, Blue + 3 padding bytes
    uint8_t row24[12] = { 0, 0, 255,  0, 255, 0,  255, 0, 0,  0, 0, 0 };
    memcpy(b24 + 40, row24, 12);
    NSData *png24 = [ClipboardCodec pngDataFromDibData:dib24];
    ASSERT_TRUE(DecodePNGToRGBA(png24, &w, &h, &rgba), "Decode 3x1 24-bit top-down DIB");
    ASSERT_EQ_INT(w, 3, "24-bit DIB width");
    ASSERT_EQ_INT(h, 1, "24-bit DIB height");
    const uint8_t *p24 = (const uint8_t *)[rgba bytes];
    ASSERT_TRUE(p24[0] > 240 && p24[5] > 240 && p24[10] > 240, "24-bit BGR -> RGB pixels match");

    // 6. 8-bit palettized 2x1 DIB
    NSMutableData *dib8 = [NSMutableData dataWithLength:40 + 8 + 4];
    uint8_t *b8 = (uint8_t *)[dib8 mutableBytes];
    WriteU32LE(b8 + 0, 40);
    WriteI32LE(b8 + 4, 2);
    WriteI32LE(b8 + 8, 1);
    WriteU16LE(b8 + 12, 1);
    WriteU16LE(b8 + 14, 8);
    WriteU32LE(b8 + 16, 0);
    WriteU32LE(b8 + 32, 2); // biClrUsed = 2
    // Palette: [0] = Blue (255,0,0,0), [1] = Red (0,0,255,0)
    b8[40] = 255; b8[41] = 0; b8[42] = 0; b8[43] = 0;
    b8[44] = 0;   b8[45] = 0; b8[46] = 255; b8[47] = 0;
    b8[48] = 0; b8[49] = 1; b8[50] = 0; b8[51] = 0;
    NSData *png8 = [ClipboardCodec pngDataFromDibData:dib8];
    ASSERT_TRUE(DecodePNGToRGBA(png8, &w, &h, &rgba), "Decode 8-bit palettized DIB");
    const uint8_t *p8 = (const uint8_t *)[rgba bytes];
    ASSERT_TRUE(p8[2] > 240 && p8[4] > 240, "8-bit palettized colors match");

    // 7. Malformed / truncated guards
    NSData *truncated = [dib subdataWithRange:NSMakeRange(0, 44)];
    ASSERT_TRUE([ClipboardCodec pngDataFromDibData:truncated] == nil, "Truncated DIB rejected safely");
    ASSERT_TRUE([ClipboardCodec pngDataFromDibData:[NSData dataWithBytes:"bad" length:3]] == nil, "Tiny DIB rejected");
}

static void testPasteboardSnapshots(void)
{
    NSPasteboard *pb = [NSPasteboard pasteboardWithUniqueName];
    const uint8_t redPixels[4] = { 255, 0, 0, 255 };
    NSData *redPng = CreateTestPNG(1, 1, redPixels);
    const uint8_t bluePixels[4] = { 0, 0, 255, 255 };
    NSData *bluePng = CreateTestPNG(1, 1, bluePixels);

    // 1. Mixed Text + HTML + PNG -> omits auxiliary image
    NSPasteboardItem *mixed = [[NSPasteboardItem alloc] init];
    [mixed setString:@"CellText" forType:NSPasteboardTypeString];
    [mixed setString:@"<table><tr><td>CellText</td></tr></table>" forType:NSPasteboardTypeHTML];
    [mixed setData:redPng forType:NSPasteboardTypePNG];
    [pb clearContents];
    [pb writeObjects:@[mixed]];

    ClipboardSnapshot *mixedSnap = [ClipboardCodec snapshotFromPasteboard:pb];
    ASSERT_TRUE([mixedSnap hasText] && [mixedSnap hasHtml] && ![mixedSnap hasImage],
                "Mixed text+HTML+PNG copy omits auxiliary image");

    // 2. Write remote image -> NSPasteboardTypePNG only
    NSInteger c1 = [ClipboardCodec writeText:nil html:nil pngData:redPng toPasteboard:pb];
    ASSERT_EQ_INT(c1, [pb changeCount], "writeText:html:pngData: returns updated changeCount");
    NSArray<NSPasteboardType> *itemTypes = [[[pb pasteboardItems] firstObject] types];
    ASSERT_TRUE([[pb types] containsObject:NSPasteboardTypePNG], "Remote image writes NSPasteboardTypePNG");
    ASSERT_TRUE([itemTypes count] == 1 && [itemTypes containsObject:NSPasteboardTypePNG],
                "PasteboardItem explicitly provides NSPasteboardTypePNG only");

    ClipboardSnapshot *imgSnap = [ClipboardCodec snapshotFromPasteboard:pb];
    ASSERT_TRUE([imgSnap hasImage] && ![imgSnap hasText] && ![imgSnap hasHtml],
                "Image-only snapshot captures PNG");

    // 3. Finder file URL: single .png image file loads real file pixels instead of icon TIFF
    NSString *tmpDir = NSTemporaryDirectory();
    NSString *imgPath = [tmpDir stringByAppendingPathComponent:@"chicken_test_clip.png"];
    NSString *txtPath = [tmpDir stringByAppendingPathComponent:@"chicken_test_clip.txt"];
    [bluePng writeToFile:imgPath atomically:YES];
    [@"hello" writeToFile:txtPath atomically:YES encoding:NSUTF8StringEncoding error:nil];

    NSPasteboardItem *finderImgItem = [[NSPasteboardItem alloc] init];
    [finderImgItem setString:[[NSURL fileURLWithPath:imgPath] absoluteString] forType:NSPasteboardTypeFileURL];
    [finderImgItem setString:@"chicken_test_clip.png" forType:NSPasteboardTypeString];
    [finderImgItem setData:redPng forType:NSPasteboardTypePNG];
    [pb clearContents];
    [pb writeObjects:@[finderImgItem]];

    ClipboardSnapshot *finderImgSnap = [ClipboardCodec snapshotFromPasteboard:pb];
    ASSERT_TRUE([finderImgSnap hasImage] && ![finderImgSnap hasText],
                "Single Finder image file produces image-only snapshot");
    NSMutableData *decodedFinder = nil;
    BOOL finderDecoded = DecodePNGToRGBA([finderImgSnap pngData], NULL, NULL, &decodedFinder);
    ASSERT_TRUE(finderDecoded && decodedFinder != nil, "Decode Finder image PNG");
    if (finderDecoded && decodedFinder)
    {
        const uint8_t *fb = (const uint8_t *)[decodedFinder bytes];
        ASSERT_TRUE(fb[2] > 240 && fb[0] < 15, "Finder image snapshot loaded blue file pixels, not dummy icon");
    }

    // 4. Finder non-image file: ignores Finder icon TIFF
    NSPasteboardItem *finderTxtItem = [[NSPasteboardItem alloc] init];
    [finderTxtItem setString:[[NSURL fileURLWithPath:txtPath] absoluteString] forType:NSPasteboardTypeFileURL];
    [finderTxtItem setString:@"chicken_test_clip.txt" forType:NSPasteboardTypeString];
    NSImage *iconImg = [[NSImage alloc] initWithData:redPng];
    [finderTxtItem setData:[iconImg TIFFRepresentation] forType:NSPasteboardTypeTIFF];
    [pb clearContents];
    [pb writeObjects:@[finderTxtItem]];

    ClipboardSnapshot *finderTxtSnap = [ClipboardCodec snapshotFromPasteboard:pb];
    ASSERT_TRUE(![finderTxtSnap hasImage] && [[finderTxtSnap plainText] isEqualToString:@"chicken_test_clip.txt"],
                "Non-image Finder file ignores icon TIFF and preserves filename text");

    [[NSFileManager defaultManager] removeItemAtPath:imgPath error:nil];
    [[NSFileManager defaultManager] removeItemAtPath:txtPath error:nil];
    [pb releaseGlobally];
}

int main(int argc, const char *argv[])
{
    @autoreleasepool
    {
        (void)argc;
        (void)argv;
        testFreeRDPVersion();
        testTextCodecs();
        testHtmlCodecs();
        testImageCodecs();
        testPasteboardSnapshots();
    }

    if (gFailures == 0)
    {
        printf("ALL CLIPBOARD CODEC TESTS PASSED\n");
        return 0;
    }
    fprintf(stderr, "%d test(s) FAILED\n", gFailures);
    return 1;
}
