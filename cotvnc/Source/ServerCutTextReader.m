/* ServerCutTextReader.m created by helmut on Wed 17-Jun-1998 */

/* Copyright (C) 1998-2000  Helmut Maierhofer <helmut.maierhofer@chello.at>
 *
 * This program is free software; you can redistribute it and/or modify
 * it under the terms of the GNU General Public License as published by
 * the Free Software Foundation; either version 2 of the License, or
 * (at your option) any later version.
 *
 * This program is distributed in the hope that it will be useful,
 * but WITHOUT ANY WARRANTY; without even the implied warranty of
 * MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
 * GNU General Public License for more details.
 *
 * You should have received a copy of the GNU General Public License
 * along with this program; if not, write to the Free Software
 * Foundation, Inc., 59 Temple Place, Suite 330, Boston, MA  02111-1307  USA
 *
 */

#import "ServerCutTextReader.h"
#import "RFBStringReader.h"
#import "ByteBlockReader.h"
#import "CARD32Reader.h"
#import "RFBConnection.h"
#import "RFBProtocol.h"
#import "ClipboardCodec.h"
#import <zlib.h>

static NSData *decompressZlib(NSData *compressedData) {
    if ([compressedData length] == 0) return compressedData;
    
    z_stream strm;
    memset(&strm, 0, sizeof(strm));
    strm.next_in = (Bytef *)[compressedData bytes];
    strm.avail_in = (uInt)[compressedData length];
    
    int initStatus = inflateInit(&strm);
    if (initStatus != Z_OK) {
        NSLog(@"decompressZlib: inflateInit failed with status %d", initStatus);
        return nil;
    }
    
    NSMutableData *decompressed = [NSMutableData dataWithCapacity:[compressedData length] * 2];
    unsigned char buffer[4096];
    int status = Z_OK;
    
    while (strm.avail_in > 0) {
        do {
            strm.next_out = buffer;
            strm.avail_out = sizeof(buffer);
            status = inflate(&strm, Z_SYNC_FLUSH);

            if (status == Z_OK || status == Z_STREAM_END) {
                NSUInteger produced = sizeof(buffer) - strm.avail_out;
                if ([decompressed length] + produced > kClipboardCodecMaxPayloadBytes) {
                    inflateEnd(&strm);
                    return nil;
                }
                [decompressed appendBytes:buffer length:produced];
            } else if (status == Z_BUF_ERROR) {
                break;
            } else {
                NSLog(@"decompressZlib: inflate failed with status %d", status);
                inflateEnd(&strm);
                return nil;
            }
        } while (strm.avail_out == 0 && status != Z_STREAM_END);

        if (status == Z_STREAM_END) {
            break;
        }
    }
    
    inflateEnd(&strm);
    
    if (strm.avail_in == 0 && [decompressed length] > 0) {
        return decompressed;
    }
    
    NSLog(@"decompressZlib: failed to decompress. avail_in: %u, decompressed length: %lu, status: %d", 
          strm.avail_in, (unsigned long)[decompressed length], status);
    return nil;
}

@implementation ServerCutTextReader

- (id)initWithProtocol: (RFBProtocol *)aProtocol connection: (RFBConnection *)aConnection;
{
	if (self = [super init]) {
        protocol = aProtocol;
        connection = aConnection;
		dummyReader = [[ByteBlockReader alloc] initTarget:self action:@selector(padding:) size:3];
        textReader = [[RFBStringReader alloc] initTarget:self
                action:@selector(setText:) connection:connection
              encoding:NSISOLatin1StringEncoding];
	}
    return self;
}

- (void)readMessage
{
    [connection setReader:dummyReader];
}

- (void)padding:(NSData*)pad
{
    CARD32Reader *lengthReader = [[CARD32Reader alloc] initTarget:self action:@selector(setLength:)];
    [connection setReader:lengthReader];
}

- (void)setLength:(NSNumber *)theLength
{
    unsigned lengthVal = [theLength unsignedIntValue];
    
    if (lengthVal & 0x80000000) {
        // Extended clipboard!
        int32_t slen = (int32_t)lengthVal;
        slen = -slen;
        
        if (slen <= 0 || slen > 1024 * 1024 * 64) { // 64MB limit sanity check
            [protocol messageReaderDone];
            return;
        }
        
        ByteBlockReader *contentReader = [[ByteBlockReader alloc] initTarget:self
                                                                     action:@selector(setExtendedClipboardContent:)
                                                                       size:slen];
        [connection setReader:contentReader];
    } else {
        // Standard CutText
        if (lengthVal == 0) {
            [self setText:@""];
            return;
        }
        ByteBlockReader *contentReader = [[ByteBlockReader alloc] initTarget:self
                                                                     action:@selector(setStandardClipboardContent:)
                                                                       size:lengthVal];
        [connection setReader:contentReader];
    }
}

- (void)setStandardClipboardContent:(NSData *)content
{
    NSString *str = [[NSString alloc] initWithData:content encoding:NSISOLatin1StringEncoding];
    [self setText:str];
}

- (void)setExtendedClipboardContent:(NSData *)content
{
    if ([content length] < 4) {
        [protocol messageReaderDone];
        return;
    }
    
    uint32_t flags;
    [content getBytes:&flags range:NSMakeRange(0, 4)];
    flags = ntohl(flags);
    
    uint32_t action = flags & 0xFF000000;
    
    if (action & rfbExtClipCaps) { // clipboardCaps
        [connection setServerSupportsExtendedClipboard:YES];
        [connection setServerClipboardFlags:flags];
        [connection sendClipboardCaps];
        [connection sendPasteboardToServer:[NSPasteboard generalPasteboard]];
        [protocol messageReaderDone];
    }
    else if (action & rfbExtClipRequest) { // clipboardRequest
        if (![connection viewOnly]) {
            [connection sendClipboardProvideForFormats:(flags & 0x0000FFFFu)];
        }
        [protocol messageReaderDone];
    }
    else if (action & rfbExtClipNotify) { // clipboardNotify
        if (![connection viewOnly]) {
            uint32_t avail = flags & 0x0000FFFFu;
            uint32_t reqMask = 0;
            if (avail & rfbExtClipUTF8)
                reqMask |= rfbExtClipUTF8;
            if (avail & rfbExtClipHTML)
                reqMask |= rfbExtClipHTML;
            if (reqMask == 0 && (avail & rfbExtClipDIB))
                reqMask |= rfbExtClipDIB;
            if (reqMask != 0)
                [connection sendClipboardRequestForFormats:reqMask];
        }
        [protocol messageReaderDone];
    }
    else if (action & rfbExtClipProvide) { // clipboardProvide
        NSData *compressed = [content subdataWithRange:NSMakeRange(4, [content length] - 4)];
        NSData *decompressed = decompressZlib(compressed);
        if (!decompressed) {
            NSLog(@"Failed to decompress extended clipboard data");
            [protocol messageReaderDone];
            return;
        }

        NSString *pendingText = nil;
        NSString *pendingHtml = nil;
        NSData *pendingPng = nil;

        NSUInteger totalLen = [decompressed length];
        NSUInteger offset = 0;
        for (int i = 0; i < 16; i++) {
            uint32_t fmtBit = (1u << i);
            if (flags & fmtBit) {
                if (offset + 4 > totalLen) {
                    break;
                }
                uint32_t itemLen;
                [decompressed getBytes:&itemLen range:NSMakeRange(offset, 4)];
                itemLen = ntohl(itemLen);
                offset += 4;

                if (itemLen > totalLen - offset) {
                    break;
                }

                NSData *itemData = [decompressed subdataWithRange:NSMakeRange(offset, itemLen)];
                if (fmtBit == rfbExtClipUTF8) {
                    pendingText = [ClipboardCodec stringFromUtf8ClipboardData:itemData];
                } else if (fmtBit == rfbExtClipHTML) {
                    pendingHtml = [ClipboardCodec htmlStringFromCfHtmlData:itemData];
                } else if (fmtBit == rfbExtClipDIB) {
                    pendingPng = [ClipboardCodec pngDataFromDibData:itemData];
                }
                offset += itemLen;
            }
        }

        if (![connection viewOnly] && (pendingText || pendingHtml || pendingPng)) {
            RFBConnection *conn = connection;
            void (^applyBlock)(void) = ^{
                NSPasteboard *pb = [NSPasteboard generalPasteboard];
                NSInteger newCount = [ClipboardCodec writeText:pendingText
                                                          html:pendingHtml
                                                       pngData:pendingPng
                                                  toPasteboard:pb];
                [conn recordRemotePasteboardChangeCount:newCount];
            };
            if ([NSThread isMainThread])
                applyBlock();
            else
                dispatch_async(dispatch_get_main_queue(), applyBlock);
        }
        [protocol messageReaderDone];
    }
    else {
        [protocol messageReaderDone];
    }
}

- (void)setText:(NSString*)aText
{
    if (![connection viewOnly]) {
        NSPasteboard* pb = [NSPasteboard generalPasteboard];

        [pb declareTypes:[NSArray arrayWithObject:NSPasteboardTypeString] owner:nil];
        [pb setString:aText forType:NSPasteboardTypeString];
        [connection recordRemotePasteboardChangeCount:[pb changeCount]];
    }
    [protocol messageReaderDone];
}

@end
