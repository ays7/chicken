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

#import <AppKit/AppKit.h>
#import "ConnectionWaiter.h"
#import "RemoteConnection.h"
#import "rfbproto.h"

@class ByteBlockReader;
@class ByteReader;
@class ClipboardSnapshot;
@class EventFilter;
@class FrameBuffer;
@class Profile;
@class RFBHandshaker;
@class RFBProtocol;
@class RFBView;
@class ServerInitMessage;
@class Session;
@class SshTunnel;
@protocol IServerData;

#define RFB_HOST		@"Host"
#define RFB_PASSWORD		@"Password"
#define RFB_REMEMBER		@"RememberPassword"
#define RFB_DISPLAY		@"Display"
#define RFB_SHARED		@"Shared"

#define RFB_PORT		5900

#define rfbExtClipUTF8      (1u << 0)
#define rfbExtClipRTF       (1u << 1)
#define rfbExtClipHTML      (1u << 2)
#define rfbExtClipDIB       (1u << 3)
#define rfbExtClipCaps      0x01000000u
#define rfbExtClipRequest   0x02000000u
#define rfbExtClipPeek      0x04000000u
#define rfbExtClipNotify    0x08000000u
#define rfbExtClipProvide   0x10000000u

#define	DEFAULT_HOST	@"localhost"

#define NUM_BUTTON_EMU_KEYS	2

// jason added the following constants for fullscreen display
#define kTrackingRectThickness		10.0
#define kAutoscrollInterval			0.05

@interface RFBConnection : NSObject <RemoteConnection>
{
    __weak Session     *session;
    IBOutlet __weak RFBView *rfbView;
    FrameBuffer *frameBuffer;
    NSFileHandle    *socketHandler;
	EventFilter     *_eventFilter;
    ByteReader      *currentReader;
    RFBHandshaker	*handshaker;
    id<IServerData> server_;
    NSString        *password;
    NSString        *username;
    RFBProtocol     *rfbProtocol;
    CARD16  lastMouseX; // location of last mouse position we sent
    CARD16  lastMouseY;
    NSDate  *lastMouseMovement;
    unichar highSurrogate[2];

    SshTunnel   *sshTunnel;
    Profile *_profile;

	NSTrackingRectTag _mouseMovedTrackingTag;
	float _frameBufferUpdateSeconds; // how much to delay update requests
	NSTimer *_frameUpdateTimer; // timer for update request
    NSDate  *_lastUpdateRequestDate; // time of last update request

    BOOL isReceivingUpdate; // middle of receiving frame buffer update?
	BOOL _hasManualFrameBufferUpdates;
    double    bytesReceived; // number of framebuffer update bytes received
	
	int serverMajorVersion;
	int serverMinorVersion;
	BOOL _serverSupportsSetDesktopSize;
	NSSize lastDesktopSizeSent;	// Track last size sent to server
	NSDate *lastDesktopSizeTime;	// Track when last size was sent (for debouncing)
	NSTimeInterval lastDesktopSizeSentTimestamp;
	int desktopResizeAttempts;
	BOOL _receivedExternalResize;	// YES when server resized to a size not requested by this client

    unsigned char   *writeBuffer;
    int             bufferLen;
    int             lastBufferedIsMouseMovement;
    
    BOOL            serverSupportsExtendedClipboard;
    uint32_t        serverClipboardFlags;
    BOOL            isAppleServer;
    ClipboardSnapshot *localClipboardSnapshot;
    NSInteger       lastSyncedPasteboardChangeCount;
    BOOL            hasSyncedPasteboard;
    BOOL            pendingAutoPaste;
    NSTimer         *autoPasteFallbackTimer;
}

- (id)initWithFileHandle:(NSFileHandle*)file server:(id<IServerData>)server;

- (void)dealloc;

- (void)closeConnection;
- (int)fileDescriptor;
- (id<IServerData>)server;

- (void)setRfbView:(RFBView *)view;
- (void)setSession:(Session *)aSession;
- (void)setPassword:(NSString *)password;
- (void)setUsername:(NSString *)aUsername;
- (void)setSshTunnel:(SshTunnel *)tunnel;
- (void)setReader:(ByteReader*)aReader;

- (BOOL)pasteFromPasteboard:(NSPasteboard*)pb;
- (void)sendPasteboardToServer:(NSPasteboard *)pb;
- (void)sendPasteboardToServer:(NSPasteboard *)pb force:(BOOL)force;
- (void)setServerVersion:(NSData*)aVersion;
- (void)setCursor: (NSCursor *)aCursor;
- (BOOL)serverSupportsSetDesktopSize;
- (BOOL)receivedExternalResize;
- (void)terminateConnection:(NSString*)aReason;
- (void)authenticationFailed:(NSString *)aReason;
- (void)promptForPassword;
- (void)promptForUsernameAndPassword;
- (void)sizeDisplay:(NSSize)aSize withPixelFormat:(rfbPixelFormat*)pixf;
- (void)setDisplayName:(NSString*)aName;

- (void)start:(ServerInitMessage*)info;
- (void)invalidateRect:(NSRect)aRect;
- (void)frameBufferUpdateBeginning;
- (void)frameBufferUpdateComplete;
- (void)frameBufferUpdateCompleteWithResize:(NSSize)newSize;
- (void)queueUpdateRequest;
- (void) forceFrameBufferUpdate;
- (IBAction)requestFrameBufferUpdate:(id)sender;
- (void)requestUpdate:(NSRect)frame incremental:(BOOL)aFlag;
- (void)serverMovedMouseTo:(NSPoint)pos;

    // events sent to server
- (void)mouseClickedAt:(NSPoint)thePoint buttons:(unsigned int)mask;
- (void)mouseAt:(NSPoint)thePoint buttons:(unsigned int)mask;
- (void)sendKey:(unichar)key pressed:(BOOL)pressed;
- (void)sendModifier:(unsigned int)m pressed:(BOOL)pressed;
- (void)sendKeyCode:(CARD32)key pressed:(BOOL)pressed;
- (void)writeBytes:(unsigned char*)bytes length:(unsigned int)length;
- (void)writeBufferedBytes:(unsigned char*)bytes length:(unsigned int)length;
- (void)writeRFBString:(NSString *)aString;
- (void)writeBuffer;
- (void)writeSetDesktopSize:(NSSize)size;

- (Profile*)profile;
- (int) protocolMajorVersion;
- (int) protocolMinorVersion;
- (NSString*)password;
- (NSString*)username;
- (BOOL)connectShared;
- (BOOL)viewOnly;
- (EventFilter *)eventFilter;
- (Session *)session;
- (SshTunnel *)sshTunnel;

- (void)viewFrameDidChange:(NSNotification *)aNotification;
- (NSString *)statisticsString;
- (NSString *)infoString;

- (BOOL)isAppleServer;
- (void)setIsAppleServer:(BOOL)flag;
- (BOOL)serverSupportsExtendedClipboard;
- (void)setServerSupportsExtendedClipboard:(BOOL)flag;
- (uint32_t)serverClipboardFlags;
- (void)setServerClipboardFlags:(uint32_t)flags;
- (void)sendClipboardCaps;
- (void)sendClipboardRequest;
- (void)sendClipboardRequestForFormats:(uint32_t)formatsMask;
- (void)sendClipboardNotify:(BOOL)available;
- (void)sendClipboardNotifyForFormats:(uint32_t)formatsMask;
- (void)sendClipboardProvide:(NSString *)str;
- (void)sendClipboardProvideForFormats:(uint32_t)formatsMask;
- (void)recordRemotePasteboardChangeCount:(NSInteger)changeCount;

- (void)installMouseMovedTrackingRect;
- (void)removeMouseMovedTrackingRect;


- (void)setFrameBufferUpdateSeconds: (float)seconds;

@end
