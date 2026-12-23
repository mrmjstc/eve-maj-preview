// Live previews: a ScreenCaptureKit stream per preview, drawn into the layer under the app's own picture.
#import "internal.h"
#import <CoreMedia/CoreMedia.h>
#import <QuartzCore/QuartzCore.h>
#import <ScreenCaptureKit/ScreenCaptureKit.h>

#define FRAMES_PER_SECOND 30

@interface MajCapture : NSObject <SCStreamOutput, SCStreamDelegate>
@property(nonatomic) CGWindowID source;
@property(nonatomic) NSSize size;
@property(nonatomic) BOOL isLost;
@property(nonatomic) BOOL isStopped;
@property(nonatomic) CALayer *layer;
@property(nonatomic) SCStream *stream;
@property(nonatomic) dispatch_queue_t queue;
@end

static NSMutableDictionary<NSNumber *, MajCapture *> *g_captures;
// What waits for the window list, asked for once however many previews start together.
static NSMutableArray<MajCapture *> *g_waiting;

@implementation MajCapture

- (SCStreamConfiguration *)configuration {
    SCStreamConfiguration *configuration = [SCStreamConfiguration new];
    configuration.width = (size_t)MAX(self.size.width, 2);
    configuration.height = (size_t)MAX(self.size.height, 2);
    configuration.scalesToFit = YES;
    configuration.preservesAspectRatio = NO;
    configuration.minimumFrameInterval = CMTimeMake(1, FRAMES_PER_SECOND);
    configuration.queueDepth = 3;
    configuration.showsCursor = NO;
    configuration.ignoreShadowsSingleWindow = YES;
    configuration.pixelFormat = kCVPixelFormatType_32BGRA;
    return configuration;
}

- (void)startWithWindow:(SCWindow *)window {
    if (self.isStopped) return;
    self.queue = dispatch_queue_create("live preview", DISPATCH_QUEUE_SERIAL);
    SCContentFilter *filter = [[SCContentFilter alloc] initWithDesktopIndependentWindow:window];
    self.stream = [[SCStream alloc] initWithFilter:filter configuration:self.configuration delegate:self];
    if (![self.stream addStreamOutput:self type:SCStreamOutputTypeScreen sampleHandlerQueue:self.queue error:nil]) {
        self.isLost = YES;
        return;
    }
    [self.stream startCaptureWithCompletionHandler:^(NSError *error) {
        if (error != nil) [self loseStream];
    }];
}

- (void)loseStream {
    dispatch_async(dispatch_get_main_queue(), ^{ self.isLost = YES; });
}

- (void)stop {
    self.isStopped = YES;
    [self.stream stopCaptureWithCompletionHandler:nil];
    self.stream = nil;
    self.layer.contents = nil;
}

// A frame that shows nothing new, or none at all while the client is hidden, leaves the last one up.
- (void)stream:(SCStream *)stream didOutputSampleBuffer:(CMSampleBufferRef)buffer ofType:(SCStreamOutputType)type {
    (void)stream;
    if (type != SCStreamOutputTypeScreen || !CMSampleBufferIsValid(buffer)) return;
    NSArray *attachments = (__bridge NSArray *)CMSampleBufferGetSampleAttachmentsArray(buffer, false);
    NSNumber *status = attachments.firstObject[SCStreamFrameInfoStatus];
    if (status == nil || status.integerValue != SCFrameStatusComplete) return;
    CVImageBufferRef image = CMSampleBufferGetImageBuffer(buffer);
    IOSurfaceRef surface = image != NULL ? CVPixelBufferGetIOSurface(image) : NULL;
    if (surface == NULL) return;
    id contents = (__bridge id)surface;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (self.isStopped) return;
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        self.layer.contents = contents;
        [CATransaction commit];
    });
}

- (void)stream:(SCStream *)stream didStopWithError:(NSError *)error {
    (void)stream;
    (void)error;
    [self loseStream];
}

@end

static void startWaiting(SCShareableContent *content) {
    NSArray<MajCapture *> *waiting = g_waiting;
    g_waiting = nil;
    for (MajCapture *capture in waiting) {
        SCWindow *source = nil;
        for (SCWindow *window in content.windows) {
            if (window.windowID == capture.source) source = window;
        }
        if (source != nil) [capture startWithWindow:source];
        else capture.isLost = YES;
    }
}

bool maj_capture_start(uintptr_t destination, uintptr_t source, int32_t width, int32_t height) {
    CALayer *layer = maj_window_capture_layer(destination);
    if (layer == nil || !CGPreflightScreenCaptureAccess()) return false;
    if (g_captures == nil) g_captures = [NSMutableDictionary dictionary];
    maj_capture_stop(destination);
    MajCapture *capture = [MajCapture new];
    capture.source = (CGWindowID)source;
    capture.size = NSMakeSize(width, height);
    capture.layer = layer;
    g_captures[@(destination)] = capture;
    if (g_waiting != nil) {
        [g_waiting addObject:capture];
        return true;
    }
    g_waiting = [NSMutableArray arrayWithObject:capture];
    [SCShareableContent getShareableContentExcludingDesktopWindows:YES onScreenWindowsOnly:NO completionHandler:^(SCShareableContent *content, NSError *error) {
        (void)error;
        dispatch_async(dispatch_get_main_queue(), ^{ startWaiting(content); });
    }];
    return true;
}

// The running stream takes the new size, as starting another would flash.
void maj_capture_resize(uintptr_t destination, int32_t width, int32_t height) {
    MajCapture *capture = g_captures[@(destination)];
    if (capture == nil || (capture.size.width == width && capture.size.height == height)) return;
    capture.size = NSMakeSize(width, height);
    [capture.stream updateConfiguration:capture.configuration completionHandler:nil];
}

void maj_capture_stop(uintptr_t destination) {
    [g_captures[@(destination)] stop];
    [g_captures removeObjectForKey:@(destination)];
}

bool maj_capture_is_lost(uintptr_t destination) { return g_captures[@(destination)].isLost; }
