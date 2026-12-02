// Copyright (c) 2025 Jonas van den Berg
// This file is licensed under the BSD 3-Clause License.

#import <AppKit/AppKit.h>
#import <CoreFoundation/CoreFoundation.h>
#import <Foundation/Foundation.h>

#import "MediaRemoteAdapter.h"
#import "adapter/env.h"
#import "adapter/globals.h"
#import "adapter/keys.h"
#import "adapter/now_playing.h"
#import "private/MediaRemote.h"
#import "utility/Debounce.h"
#import "utility/helpers.h"

#ifndef DEBOUNCE_DELAY_MILLIS
#define DEBOUNCE_DELAY_MILLIS 0
#endif

static CFRunLoopRef g_runLoop = NULL;

static NSString *serializeData(NSDictionary *data, BOOL diff, BOOL pretty) {
    return serializeJsonDictionarySafe(
        @{
            @"type" : @"data",
            @"diff" : @(diff),
            @"payload" : data ?: @{},
        },
        pretty);
}

static NSDictionary *createDiff(NSDictionary *a, NSDictionary *b) {
    NSMutableDictionary *diff = [NSMutableDictionary dictionary];
    NSMutableSet *allKeys = [NSMutableSet setWithArray:a.allKeys];
    [allKeys addObjectsFromArray:b.allKeys];
    for (id key in allKeys) {
        id oldValue = a[key];
        id newValue = b[key];
        BOOL valuesDiffer = NO;
        if (oldValue == nil && newValue != nil) {
            valuesDiffer = YES;
        } else if (oldValue != nil && newValue == nil) {
            valuesDiffer = YES;
        } else if (![oldValue isEqual:newValue]) {
            valuesDiffer = YES;
        }
        if (valuesDiffer) {
            diff[key] = newValue ?: [NSNull null];
        }
    }
    return [diff copy];
}

static BOOL isSameItemIdentity(NSDictionary *a, NSDictionary *b) {
    NSArray<NSString *> *keys = identifyingPayloadKeys();
    for (NSString *key in keys) {
        id aValue = a[key];
        id bValue = b[key];
        if (aValue == nil && bValue == nil) {
            continue;
        }
        if (aValue == nil || bValue == nil) {
            return NO;
        }
        if (![aValue isEqual:bValue]) {
            return NO;
        }
    }
    return YES;
}

static NSDictionary *previousData = nil;

static void printData(NSDictionary *data, BOOL diff, BOOL pretty) {
    NSString *serialized = nil;
    if (diff && previousData != nil && isSameItemIdentity(previousData, data)) {
        NSDictionary *result = createDiff(previousData, data);
        if ([result count] == 0) {
            return;
        }
        serialized = serializeData(result, YES, pretty);
    } else {
        serialized = serializeData(data, NO, pretty);
    }
    if (serialized != nil) {
        if (diff) {
            previousData = [data copy];
        }
        // Print the serialized data without duplicates. Note that while this
        // can fail when the key order in the serialized JSON output changes,
        // it practically won't because if it did, there would also be a change
        // in values that needs to be reported.
        printOutUnique(serialized);
    }
    if (!diff) {
        previousData = nil;
    }
}

typedef struct MetadataStats {
    BOOL trackTitleChanged;
    int identifyingTrackKeysIdentical;
    int identifyingTrackKeysChanged;
} MetadataStats;

static MetadataStats createMetadataStats() {
    MetadataStats stats = {
        .trackTitleChanged = NO,
        .identifyingTrackKeysIdentical = 0,
        .identifyingTrackKeysChanged = 0,
    };
    return stats;
}

static MetadataStats compareIdentifyingTrackKeys(NSDictionary *prev,
                                                 NSDictionary *next) {
    MetadataStats stats = createMetadataStats();
    for (NSString *key in @[ kMRATitle, kMRAArtist, kMRAAlbum ]) {
        id a = prev[key], b = next[key];
        if (a == nil || b == nil)
            continue;
        if ([a isEqual:b]) {
            stats.identifyingTrackKeysIdentical++;
        } else {
            stats.identifyingTrackKeysChanged++;
            if ([key isEqualToString:kMRATitle]) {
                stats.trackTitleChanged = YES;
            }
        }
    }
    return stats;
}

extern void adapter_stream() {

    // Get ADAPTER_TEST_MODE as a boolean and set BOOL isTestMode
    BOOL isTestMode = NO;
    char *testModeEnv = getenv("ADAPTER_TEST_MODE");
    if (testModeEnv && strcmp(testModeEnv, "0") != 0 &&
        strlen(testModeEnv) > 0) {
        isTestMode = YES;
    }

    int debounce_delay_millis = 0;
    NSNumber *debounce_option = getEnvOptionInt(@"debounce");
    if (debounce_option != nil) {
        debounce_delay_millis = [debounce_option intValue];
    }

    NSString *no_diff_option = getEnvOption(@"no_diff");
    NSString *no_artwork_option = getEnvOption(@"no-artwork");
    NSString *micros_option = getEnvOption(@"micros");
    NSString *human_readable_option = getEnvOption(@"human-readable");
    NSString *allow_missing_title_option =
        getEnvOption(@"allow-missing-title");

    // This option is needed for media players which, when changing tracks,
    // update the artist and/or other fields later than e.g. the title, the
    // invalid in-between metadata therefore representing "peculiar" media. The
    // only known player that does this is the TIDAL desktop player with the
    // bundle ID "com.tidal.desktop". This is easy to reproduce when playing
    // media from a playlist with tracks from different artists.
    // FIXME Implement this for any bundle ID, should other players need it.
    // In that case parse any "experimental-peculiar-debounce:*" option.
    NSNumber *peculiar_debounce_option =
        getEnvOptionInt(@"experimental-peculiar-debounce:com.tidal.desktop");
    __block NSString *peculiar_bundle_id = nil;
    __block Debounce *peculiar_debounce = nil;
    __block BOOL did_peculiar_debounce = NO;
    if (peculiar_debounce_option != nil) {
        peculiar_bundle_id = @"com.tidal.desktop";
        int debounce_millis = [peculiar_debounce_option intValue];
        peculiar_debounce =
            [[Debounce alloc] initWithDelay:(debounce_millis / 1000.0)
                                      queue:g_serialdispatchQueue];
    }

    __block NSMutableDictionary *liveData = [NSMutableDictionary dictionary];
    __block MetadataStats liveDataStats = createMetadataStats();
    __block const Debounce *const debounce =
        [[Debounce alloc] initWithDelay:(debounce_delay_millis / 1000.0)
                                  queue:g_serialdispatchQueue];
    __block const BOOL no_diff = (no_diff_option != nil);
    __block const BOOL no_artwork = (no_artwork_option != nil);
    __block const BOOL convert_micros = (micros_option != nil);
    __block const bool human_readable = (human_readable_option != nil);
    // Players that hand MediaRemote an empty metadata dictionary (untagged
    // audio, e.g. a file shared in a chat client) still register a now playing
    // client with a PID and a playback state. Without this option such a
    // session is indistinguishable from "nothing is playing", even though
    // Control Center shows it, using the application name as the label.
    __block const bool allow_missing_title = (allow_missing_title_option != nil);

    void (^localPrintData)(NSDictionary *) = ^(NSDictionary *data) {
      printData(data, !no_diff, human_readable);
    };

    void (^directHandle)() = ^() {
      if (allMandatoryPayloadKeysSet(liveData, allow_missing_title)) {
          if (human_readable) {
              NSMutableDictionary *shallowClone =
                  [NSMutableDictionary dictionaryWithDictionary:liveData];
              makePayloadHumanReadable(shallowClone);
              localPrintData(shallowClone);
          } else {
              localPrintData(liveData);
          }
      } else {
          localPrintData(nil);
      }
    };

    void (^internalHandle)(bool) = ^(bool updatedStats) {
      if (peculiar_debounce == nil ||
          ![peculiar_bundle_id isEqual:liveData[kMRABundleIdentifier]]) {
          directHandle();
          return;
      }
      if (updatedStats && liveDataStats.trackTitleChanged &&
          liveDataStats.identifyingTrackKeysIdentical > 0) {
          did_peculiar_debounce = true;
          [peculiar_debounce call:^{
            did_peculiar_debounce = false;
            directHandle();
          }];
      } else if (did_peculiar_debounce &&
                 (!updatedStats ||
                  liveDataStats.identifyingTrackKeysChanged == 0)) {
          // Ignore this handle call, since there is an active debounce call.
      } else {
          [peculiar_debounce cancel];
          did_peculiar_debounce = false;
          directHandle();
      }
    };

    void (^handle)() = ^() {
      internalHandle(false);
    };

    void (^handleWithUpdatedStats)() = ^() {
      internalHandle(true);
    };

    // Only one completed read may replace liveData. A notification invalidates
    // its predecessor before debouncing, including callbacks still in flight.
    __block NSUInteger readGeneration = 0;
    __block NSUInteger deadlineGeneration = 0;
    __block BOOL awaitingSnapshot = NO;
    __block BOOL stopped = NO;
    __block __weak void (^retryRead)(NSUInteger) = nil;
    void (^requestAll)(NSUInteger) = ^(NSUInteger retries) {
      const NSUInteger token = readGeneration;
      __block BOOL finished = NO;
      BOOL (^isCurrent)(void) = ^BOOL{
        return token == readGeneration && !finished;
      };
      void (^clearCurrent)(void) = ^{
        finished = YES;
        [liveData removeAllObjects];
        handle();
      };
      g_mediaRemote.getNowPlayingApplicationPID(g_serialdispatchQueue, ^(int pid) {
        if (!isCurrent()) return;
        NSMutableDictionary *candidate = [NSMutableDictionary dictionary];
        BOOL found = appForPID(pid, ^(NSRunningApplication *process) {
          candidate[kMRAProcessIdentifier] = @(pid);
          candidate[kMRABundleIdentifier] = process.bundleIdentifier;
        });
        if (!found || candidate[kMRABundleIdentifier] == nil) {
            awaitingSnapshot = NO;
            deadlineGeneration++;
            clearCurrent();
            return;
        }

        dispatch_group_t group = dispatch_group_create();
        __block BOOL excluded = NO;
        __block NSString *clientBundleID = nil;
        dispatch_group_enter(group);
        g_mediaRemote.getNowPlayingClient(g_serialdispatchQueue, ^(id client) {
          if (isCurrent()) {
              if ([client respondsToSelector:@selector(bundleIdentifier)]) {
                  id value = [client bundleIdentifier];
                  if ([value isKindOfClass:[NSString class]]) clientBundleID = value;
              }
              if ([client respondsToSelector:@selector(parentApplicationBundleIdentifier)]) {
                  id value = [client parentApplicationBundleIdentifier];
                  if ([value isKindOfClass:[NSString class]] && [value length] > 0) {
                      candidate[kMRAParentApplicationBundleIdentifier] = value;
                  }
              }
          }
          dispatch_group_leave(group);
        });
        dispatch_group_enter(group);
        g_mediaRemote.getNowPlayingApplicationIsPlaying(g_serialdispatchQueue, ^(bool playing) {
          if (isCurrent()) candidate[kMRAPlaying] = @(playing);
          dispatch_group_leave(group);
        });
        dispatch_group_enter(group);
        g_mediaRemote.getNowPlayingInfo(g_serialdispatchQueue, ^(NSDictionary *information) {
          if (isCurrent()) {
              excluded = !isTestMode && [information[kMRMediaRemoteNowPlayingInfoServiceIdentifier]
                  isEqualToString:@"com.vandenbe.MediaRemoteAdapter.TestClient"];
              [candidate addEntriesFromDictionary:convertNowPlayingInformation(
                  information, convert_micros, false, no_artwork)];
          }
          dispatch_group_leave(group);
        });
        dispatch_group_notify(group, g_serialdispatchQueue, ^{
          if (!isCurrent()) return;
          if (excluded) {
              finished = YES;
              awaitingSnapshot = NO;
              deadlineGeneration++;
              return;
          }
          // Global getters have no transaction API. Check the owner again and
          // reject a read that crossed a process change instead of relabelling it.
          g_mediaRemote.getNowPlayingApplicationPID(g_serialdispatchQueue, ^(int currentPID) {
            if (!isCurrent()) return;
            if (currentPID != pid || (clientBundleID.length > 0 &&
                ![clientBundleID isEqual:candidate[kMRABundleIdentifier]])) {
                clearCurrent();
                // A handoff's last event may already have arrived. Re-read
                // once, sharing the original deadline, without waiting for it.
                void (^retry)(NSUInteger) = retryRead;
                if (retries > 0 && retry) retry(retries - 1);
                return;
            }
            finished = YES;
            awaitingSnapshot = NO;
            deadlineGeneration++;
            // Preserve pixels only for the same source and item. This must not
            // carry a previous title, item identifier or playback state forward.
            if (([candidate[kMRAContentItemIdentifier] isKindOfClass:[NSString class]] ||
                 [candidate[kMRAUniqueIdentifier] isKindOfClass:[NSString class]]) &&
                isSameItemIdentity(liveData, candidate) &&
                liveData[kMRAArtworkData] != nil &&
                liveData[kMRAArtworkData] != [NSNull null] &&
                candidate[kMRAArtworkData] == nil) {
                candidate[kMRAArtworkData] = liveData[kMRAArtworkData];
                if (liveData[kMRAArtworkMimeType] != nil &&
                    liveData[kMRAArtworkMimeType] != [NSNull null] &&
                    candidate[kMRAArtworkMimeType] == nil) {
                    candidate[kMRAArtworkMimeType] = liveData[kMRAArtworkMimeType];
                }
            }
            liveDataStats = compareIdentifyingTrackKeys(liveData, candidate);
            [liveData setDictionary:candidate];
            handleWithUpdatedStats();
          });
        });
      });
    };
    retryRead = requestAll;

    void (^refreshAll)(void) = ^{
      if (stopped) return;
      readGeneration++;
      [peculiar_debounce cancel];
      did_peculiar_debounce = NO;
      // Superseding notifications must not postpone clearing stale metadata
      // indefinitely when a getter never answers or the debounce never settles.
      if (!awaitingSnapshot) {
          awaitingSnapshot = YES;
          const NSUInteger deadline = ++deadlineGeneration;
          dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC),
                         g_serialdispatchQueue, ^{
            if (stopped || !awaitingSnapshot || deadline != deadlineGeneration) return;
            awaitingSnapshot = NO;
            readGeneration++;
            [debounce cancel];
            [peculiar_debounce cancel];
            did_peculiar_debounce = NO;
            [liveData removeAllObjects];
            handle();
          });
      }
      [debounce call:^{ requestAll(1); }];
    };

    NSNotificationCenter *default_center = [NSNotificationCenter defaultCenter];
    NSNotificationCenter *shared_workscape_notification_center =
        [[NSWorkspace sharedWorkspace] notificationCenter];

    // Notifications announce a change. Their PID/state is not a coherent
    // snapshot of the global current client returned by the getters.
    id is_playing_change_observer = [default_center
        addObserverForName:kMRMediaRemoteNowPlayingApplicationIsPlayingDidChangeNotification
                    object:nil queue:nil usingBlock:^(NSNotification *notification) {
          dispatch_async(g_serialdispatchQueue, refreshAll);
        }];
    id info_change_observer = [default_center
        addObserverForName:kMRMediaRemoteNowPlayingInfoDidChangeNotification
                    object:nil queue:nil usingBlock:^(NSNotification *notification) {
          dispatch_async(g_serialdispatchQueue, refreshAll);
        }];

    // Register notifications for when applications are closed.
    id app_termination_observer = [shared_workscape_notification_center
        addObserverForName:NSWorkspaceDidTerminateApplicationNotification
                    object:nil
                     queue:nil
                usingBlock:^(NSNotification *notification) {
                  dispatch_async(g_serialdispatchQueue, ^() {
                    NSDictionary *userInfo = [notification userInfo];
                    id bundleIdentifier =
                        userInfo[@"NSApplicationBundleIdentifier"];
                    if (bundleIdentifier != nil &&
                        [bundleIdentifier
                            isEqual:liveData[kMRABundleIdentifier]]) {
                        // Refresh all data, since the application terminated.
                        refreshAll();
                    }
                  });
                }];

    g_mediaRemote.registerForNowPlayingNotifications(g_serialdispatchQueue);
    dispatch_async(g_serialdispatchQueue, refreshAll);

    CFRunLoopRun();

    dispatch_sync(g_serialdispatchQueue, ^{
      stopped = YES;
      readGeneration++;
      [debounce cancel];
      [peculiar_debounce cancel];
      retryRead = nil;
    });
    g_mediaRemote.unregisterForNowPlayingNotifications();

    [default_center removeObserver:is_playing_change_observer];
    [default_center removeObserver:info_change_observer];
    [shared_workscape_notification_center
        removeObserver:app_termination_observer];
}

extern void adapter_stream_env() { adapter_stream(); }

extern void _adapter_stream_cancel() {
    if (g_runLoop) {
        CFRunLoopStop(g_runLoop);
    }
}

static void handleSignal(int signal) {
    if (signal == SIGINT || signal == SIGTERM) {
        _adapter_stream_cancel();
    }
}

__attribute__((constructor)) static void init() {
    g_runLoop = CFRunLoopGetCurrent();
    signal(SIGINT, handleSignal);
    signal(SIGTERM, handleSignal);
}
__attribute__((destructor)) static void teardown() { _adapter_stream_cancel(); }

// FIXME Fix "peculiar media" (artist is updated later than title). Example:
/*
35.558 Thirteen by Big Star on Camping Songs
36.091 Good Vibrations (Remastered 2001) by Big Star on Camping Songs
36.204 Good Vibrations (Remastered 2001) by Big Star on Camping Songs (+image)
36.624 Good Vibrations (Remastered 2001) by The Beach Boys on Camping Songs
*/
