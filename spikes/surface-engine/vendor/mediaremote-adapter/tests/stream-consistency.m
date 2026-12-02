// SPIKE regression checks. MIT; the included adapter retains its BSD notice.
#import <AppKit/AppKit.h>
#import "adapter/globals.h"
#import "utility/helpers.h"

static void testRunLoop(void);
static bool testAppForPID(int pid, void (^block)(NSRunningApplication *));
static void capturePayload(NSString *message);

// Exercise the production stream and observers with controlled callbacks.
#define CFRunLoopRun testRunLoop
#define appForPID testAppForPID
#define printOutUnique capturePayload
#import "../src/adapter/stream.m"
#undef CFRunLoopRun
#undef appForPID
#undef printOutUnique

MediaRemote *g_mediaRemote;
dispatch_queue_t g_serialdispatchQueue;
static NSMutableArray *pidReplies, *clientReplies, *playingReplies, *infoReplies;
static NSMutableArray<NSDictionary *> *emitted;

@interface TestClient : NSObject
@property(nonatomic, copy) NSString *bundleIdentifier;
@property(nonatomic, copy) NSString *parentApplicationBundleIdentifier;
@end
@implementation TestClient
@end

@interface TestProcess : NSObject
@property int processIdentifier;
@property(nonatomic, copy) NSString *bundleIdentifier;
@end
@implementation TestProcess
@end

static bool testAppForPID(int pid, void (^block)(NSRunningApplication *)) {
    if (pid <= 0) return false;
    TestProcess *process = [TestProcess new];
    process.processIdentifier = pid;
    process.bundleIdentifier = pid == 101 ? @"com.google.Chrome" : @"test.player";
    block((NSRunningApplication *)process);
    return true;
}

static void capturePayload(NSString *message) {
    NSDictionary *envelope = [NSJSONSerialization JSONObjectWithData:
        [message dataUsingEncoding:NSUTF8StringEncoding] options:0 error:NULL];
    [emitted addObject:envelope[@"payload"]];
}

static void readPID(dispatch_queue_t queue, MRMediaRemoteGetNowPlayingApplicationPIDCompletion_t reply) {
    [pidReplies addObject:[reply copy]];
}
static void readClient(dispatch_queue_t queue, MRMediaRemoteGetNowPlayingClientCompletion_t reply) {
    [clientReplies addObject:[reply copy]];
}
static void readPlaying(dispatch_queue_t queue, MRMediaRemoteGetNowPlayingApplicationIsPlayingCompletion_t reply) {
    [playingReplies addObject:[reply copy]];
}
static void readInfo(dispatch_queue_t queue, MRMediaRemoteGetNowPlayingInfoCompletion_t reply) {
    [infoReplies addObject:[reply copy]];
}
static void registerNotifications(dispatch_queue_t queue) {}
static void unregisterNotifications(void) {}

@interface TestRemote : NSObject
@end
@implementation TestRemote
- (MRMediaRemoteGetNowPlayingApplicationPID_t)getNowPlayingApplicationPID { return readPID; }
- (MRMediaRemoteGetNowPlayingClient_t)getNowPlayingClient { return readClient; }
- (MRMediaRemoteGetNowPlayingApplicationIsPlaying_t)getNowPlayingApplicationIsPlaying { return readPlaying; }
- (MRMediaRemoteGetNowPlayingInfo_t)getNowPlayingInfo { return readInfo; }
- (MRMediaRemoteRegisterForNowPlayingNotifications_t)registerForNowPlayingNotifications { return registerNotifications; }
- (MRMediaRemoteUnregisterForNowPlayingNotifications_t)unregisterForNowPlayingNotifications { return unregisterNotifications; }
@end

static void require(BOOL condition, NSString *message) {
    if (!condition) {
        fprintf(stderr, "Stream regression failed: %s\n", message.UTF8String);
        exit(1);
    }
}

static id take(NSMutableArray *replies) {
    NSString *name = replies == pidReplies ? @"PID" : replies == infoReplies ? @"metadata" :
        replies == clientReplies ? @"client" : @"playback state";
    require(replies.count > 0, [@"expected a pending " stringByAppendingString:name]);
    id reply = replies.firstObject;
    [replies removeObjectAtIndex:0];
    return reply;
}

static void answerPID(int pid) {
    void (^reply)(int) = take(pidReplies);
    reply(pid);
}

// Flush queued callbacks and zero-delay debounces without using the real API.
static void drain(void) {
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_MSEC), g_serialdispatchQueue, ^{
        dispatch_semaphore_signal(done);
    });
    require(dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC)) == 0,
        @"test queue failed to drain");
    dispatch_sync(g_serialdispatchQueue, ^{});
}

static void announce(NSString *name, int pid) {
    [[NSNotificationCenter defaultCenter] postNotificationName:name object:nil userInfo:@{
        kMRMediaRemoteNowPlayingApplicationPIDUserInfoKey: @(pid),
        kMRMediaRemoteNowPlayingApplicationIsPlayingUserInfoKey: @YES
    }];
    drain();
}

static void beginRead(void) {
    drain();
    dispatch_sync(g_serialdispatchQueue, ^{
        if (pidReplies.count) answerPID(101);
    });
    drain();
}

static NSDictionary *metadata(NSString *title, NSString *item) {
    return @{
        kMRMediaRemoteNowPlayingInfoTitle: title,
        kMRMediaRemoteNowPlayingInfoArtist: @"Creator",
        kMRMediaRemoteNowPlayingInfoContentItemIdentifier: item,
        kMRMediaRemoteNowPlayingInfoArtworkData: [@"pixels" dataUsingEncoding:NSUTF8StringEncoding],
        kMRMediaRemoteNowPlayingInfoElapsedTime: @42,
        kMRMediaRemoteNowPlayingInfoDuration: @180
    };
}

static void finishReadForPID(NSDictionary *information, BOOL playing, int pid) {
    dispatch_sync(g_serialdispatchQueue, ^{
        void (^info)(NSDictionary *) = take(infoReplies);
        info(information);
        void (^state)(bool) = take(playingReplies);
        state(playing);
        void (^client)(id) = take(clientReplies);
        TestClient *owner = [TestClient new];
        owner.bundleIdentifier = pid == 101 ? @"com.google.Chrome" : @"test.player";
        client(owner);
    });
    drain();
    dispatch_sync(g_serialdispatchQueue, ^{
        if (pidReplies.count) answerPID(pid);
    });
    drain();
}

static void finishRead(NSDictionary *information, BOOL playing) {
    finishReadForPID(information, playing, 101);
}

static void testRunLoop(void) {
    beginRead();
    finishRead(metadata(@"Podcast", @"podcast"), YES);
    require([emitted.lastObject[kMRATitle] isEqual:@"Podcast"], @"initial complete read");
    NSUInteger count = emitted.count;

    // Same process, different item. New metadata must wait for its own state.
    announce(kMRMediaRemoteNowPlayingInfoDidChangeNotification, 101);
    beginRead();
    dispatch_sync(g_serialdispatchQueue, ^{
        void (^info)(NSDictionary *) = take(infoReplies);
        info(metadata(@"Other video", @"other"));
    });
    drain();
    require(emitted.count == count, @"new title inherited the previous playing state");
    dispatch_sync(g_serialdispatchQueue, ^{
        void (^state)(bool) = take(playingReplies);
        state(false);
        void (^client)(id) = take(clientReplies);
        client(nil);
    });
    drain();
    dispatch_sync(g_serialdispatchQueue, ^{ answerPID(101); });
    drain();
    require([emitted.lastObject[kMRATitle] isEqual:@"Other video"] &&
            [emitted.lastObject[kMRAPlaying] isEqual:@NO], @"fresh state was not published together");

    // A newer event must supersede every callback from the older request.
    announce(kMRMediaRemoteNowPlayingInfoDidChangeNotification, 101);
    beginRead();
    __block void (^lateInfo)(NSDictionary *);
    __block void (^lateState)(bool);
    __block void (^lateClient)(id);
    dispatch_sync(g_serialdispatchQueue, ^{
        lateInfo = take(infoReplies);
        lateState = take(playingReplies);
        lateClient = take(clientReplies);
    });
    announce(kMRMediaRemoteNowPlayingInfoDidChangeNotification, 101);
    beginRead();
    finishRead(metadata(@"Current video", @"current"), YES);
    count = emitted.count;
    dispatch_sync(g_serialdispatchQueue, ^{
        lateInfo(metadata(@"Late video", @"late"));
        lateState(false);
        lateClient(nil);
    });
    drain();
    require(emitted.count == count, @"superseded read overwrote the latest video");

    // A notification from another process cannot relabel global metadata.
    announce(kMRMediaRemoteNowPlayingApplicationIsPlayingDidChangeNotification, 202);
    beginRead();
    finishRead(metadata(@"Current video", @"current"), YES);
    require([emitted.lastObject[kMRABundleIdentifier] isEqual:@"com.google.Chrome"],
            @"notification process replaced the getter's actual source");

    // A state-only refresh keeps same-item artwork without carrying old state.
    announce(kMRMediaRemoteNowPlayingApplicationIsPlayingDidChangeNotification, 101);
    beginRead();
    NSMutableDictionary *withoutArt = [metadata(@"Current video", @"current") mutableCopy];
    [withoutArt removeObjectForKey:kMRMediaRemoteNowPlayingInfoArtworkData];
    finishRead(withoutArt, NO);
    require(emitted.lastObject[kMRAArtworkData] != nil &&
            [emitted.lastObject[kMRAPlaying] isEqual:@NO], @"same-item pause lost its artwork");

    // Different items must never inherit the old cover.
    announce(kMRMediaRemoteNowPlayingInfoDidChangeNotification, 101);
    beginRead();
    withoutArt[kMRMediaRemoteNowPlayingInfoTitle] = @"Next video";
    withoutArt[kMRMediaRemoteNowPlayingInfoContentItemIdentifier] = @"next";
    finishRead(withoutArt, YES);
    require([emitted.lastObject[kMRATitle] isEqual:@"Next video"] &&
            emitted.lastObject[kMRAArtworkData] == nil, @"new item inherited an old cover");

    // PID changes during a read must not publish the candidate's title.
    announce(kMRMediaRemoteNowPlayingInfoDidChangeNotification, 101);
    beginRead();
    dispatch_sync(g_serialdispatchQueue, ^{
        void (^info)(NSDictionary *) = take(infoReplies);
        info(metadata(@"Mixed candidate", @"mixed"));
        void (^state)(bool) = take(playingReplies);
        state(true);
        void (^client)(id) = take(clientReplies);
        client(nil);
    });
    drain();
    dispatch_sync(g_serialdispatchQueue, ^{ answerPID(202); });
    drain();
    require(![emitted.lastObject[kMRATitle] isEqual:@"Mixed candidate"], @"PID changed during read");
    // The last handoff event is sufficient to read the new owner.
    dispatch_sync(g_serialdispatchQueue, ^{ answerPID(202); });
    drain();
    finishReadForPID(metadata(@"New owner", @"new-owner"), YES, 202);
    require([emitted.lastObject[kMRATitle] isEqual:@"New owner"] &&
            [emitted.lastObject[kMRABundleIdentifier] isEqual:@"test.player"], @"handoff did not recover");

    // An unanswered getter clears the old card, then rejects late callbacks.
    announce(kMRMediaRemoteNowPlayingInfoDidChangeNotification, 101);
    beginRead();
    dispatch_semaphore_t timeout = dispatch_semaphore_create(0);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2100 * NSEC_PER_MSEC),
                   g_serialdispatchQueue, ^{ dispatch_semaphore_signal(timeout); });
    require(dispatch_semaphore_wait(timeout, dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC)) == 0,
        @"read timeout did not finish");
    require(emitted.lastObject.count == 0, @"unanswered read kept stale metadata");
    count = emitted.count;
    dispatch_sync(g_serialdispatchQueue, ^{
        void (^info)(NSDictionary *) = take(infoReplies);
        info(metadata(@"Timed out video", @"timeout"));
        void (^state)(bool) = take(playingReplies);
        state(true);
        void (^client)(id) = take(clientReplies);
        client(nil);
    });
    drain();
    require(emitted.count == count, @"late callback revived a timed out read");

    announce(kMRMediaRemoteNowPlayingInfoDidChangeNotification, 101);
    beginRead();
    finishRead(metadata(@"Before unavailable", @"before-unavailable"), YES);
    for (int i = 0; i < 6; i++) {
        announce(kMRMediaRemoteNowPlayingInfoDidChangeNotification, 101);
        dispatch_semaphore_t tick = dispatch_semaphore_create(0);
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 400 * NSEC_PER_MSEC),
                       g_serialdispatchQueue, ^{ dispatch_semaphore_signal(tick); });
        require(dispatch_semaphore_wait(tick, dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC)) == 0,
            @"test notification interval did not finish");
    }
    require(emitted.lastObject.count == 0, @"repeated invalidations postponed the failure deadline");

    puts("Helper stream checks passed: coherent state, stale callbacks, notification/PID identity, artwork, handoff and bounded failure deadline; no system media calls.");
}

int main(void) {
    @autoreleasepool {
        pidReplies = [NSMutableArray new];
        clientReplies = [NSMutableArray new];
        playingReplies = [NSMutableArray new];
        infoReplies = [NSMutableArray new];
        emitted = [NSMutableArray new];
        g_serialdispatchQueue = dispatch_queue_create("test.media.stream", DISPATCH_QUEUE_SERIAL);
        g_mediaRemote = (MediaRemote *)[TestRemote new];
        setenv("MEDIAREMOTEADAPTER_OPTION_no_diff", "", 1);
        setenv("MEDIAREMOTEADAPTER_OPTION_debounce", "0", 1);
        adapter_stream();
    }
}
