/*
 * runtime/SaveSyncManager.m
 *
 * Local-first bidirectional save sync between Factorio's fast local container
 * (Documents/Factorio/user/saves/) and a user-picked iCloud Drive folder
 * (persisted via security-scoped bookmark — same proven pattern as switch-2 CloudSaves.m).
 *
 * Never stalls Factorio's atomic *.tmp.zip writes on evicted .icloud stubs!
 */
#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#include <fcntl.h>
#include <stdio.h>
#include <unistd.h>

#import "FactorioRuntime.h"

static NSString *const kBookmarkKey = @"fios_cloud_saves_bookmark";
static NSString *const kMetaKey = @"fios_cloud_saves_meta";

@interface FIOSSavePickerDelegate : NSObject <UIDocumentPickerDelegate, UIAdaptivePresentationControllerDelegate>
@property(nonatomic, copy) void (^completion)(NSString *status);
@end

@implementation FIOSSavePickerDelegate
- (void)presentationControllerDidDismiss:(UIPresentationController *)presentationController {
    (void)presentationController;
    if (self.completion) {
        void (^cb)(NSString *) = self.completion;
        self.completion = nil;
        cb(@"Cancelled");
    }
}

- (void)documentPicker:(UIDocumentPickerViewController *)controller didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    (void)controller;
    NSURL *url = urls.firstObject;
    void (^cb)(NSString *) = self.completion;
    self.completion = nil;
    if (!url) {
        if (cb) cb(@"Cancelled");
        return;
    }
    BOOL scoped = [url startAccessingSecurityScopedResource];
    NSError *err = nil;
    NSData *bookmark = [url bookmarkDataWithOptions:0
                     includingResourceValuesForKeys:nil
                                      relativeToURL:nil
                                              error:&err];
    if (scoped) [url stopAccessingSecurityScopedResource];
    if (!bookmark) {
        NSString *msg = [NSString stringWithFormat:@"Bookmark failed: %@", err.localizedDescription ?: @"unknown"];
        if (cb) cb(msg);
        return;
    }
    [NSUserDefaults.standardUserDefaults setObject:bookmark forKey:kBookmarkKey];
    FIOSSaveSyncNow(YES, cb);
}

- (void)documentPickerWasCancelled:(UIDocumentPickerViewController *)controller {
    (void)controller;
    void (^cb)(NSString *) = self.completion;
    self.completion = nil;
    if (cb) cb(@"Cancelled");
}
@end

static NSString *g_local_saves_path = nil;
static NSURL *g_opened_cloud_url = nil;
static NSString *g_status_text = @"Not configured";
static dispatch_queue_t g_sync_queue = nil;
static const char kSyncQueueKey = 0;
static dispatch_source_t g_dir_watch = nil;
static dispatch_block_t g_pending_sync = nil;
static FIOSSavePickerDelegate *g_picker_delegate = nil;
static int g_watch_fd = -1;

static void fios_close_scope(void) {
    if (g_opened_cloud_url) {
        [g_opened_cloud_url stopAccessingSecurityScopedResource];
        g_opened_cloud_url = nil;
    }
}

static NSURL *fios_resolve_cloud_url(BOOL *outStale) {
    if (outStale) *outStale = NO;
    NSData *bookmark = [NSUserDefaults.standardUserDefaults dataForKey:kBookmarkKey];
    if (bookmark.length == 0) {
        fios_close_scope();
        return nil;
    }
    BOOL stale = NO;
    NSError *err = nil;
    NSURL *url = [NSURL URLByResolvingBookmarkData:bookmark
                                           options:0
                                     relativeToURL:nil
                               bookmarkDataIsStale:&stale
                                             error:&err];
    if (!url) {
        fios_close_scope();
        if (outStale) *outStale = YES;
        fprintf(stderr, "FIOS sync: bookmark resolve failed: %s\n", err.localizedDescription.UTF8String ?: "?");
        return nil;
    }
    if (g_opened_cloud_url && ![g_opened_cloud_url.path isEqualToString:url.path]) {
        fios_close_scope();
    }
    if (!g_opened_cloud_url) {
        if (![url startAccessingSecurityScopedResource]) {
            if (outStale) *outStale = YES;
            fprintf(stderr, "FIOS sync: startAccessingSecurityScopedResource failed\n");
            return nil;
        }
        g_opened_cloud_url = url;
    }
    if (stale) {
        NSData *fresh = [url bookmarkDataWithOptions:0 includingResourceValuesForKeys:nil relativeToURL:nil error:nil];
        if (fresh) {
            [NSUserDefaults.standardUserDefaults setObject:fresh forKey:kBookmarkKey];
        }
    }
    return url;
}

static BOOL fios_should_sync_zip(NSString *name) {
    if (!name.length) return NO;
    if ([name hasPrefix:@"."]) return NO;
    if ([name hasSuffix:@".tmp.zip"] || [name hasSuffix:@".tmp"]) return NO;
    if ([name isEqualToString:@"probe-map.zip"]) return NO;
    return [name.pathExtension.lowercaseString isEqualToString:@"zip"];
}

static NSString *fios_real_name_for_icloud(NSString *name) {
    // Convert ".foo.zip.icloud" -> "foo.zip"
    if ([name hasPrefix:@"."] && [name hasSuffix:@".icloud"]) {
        NSString *inner = [name substringWithRange:NSMakeRange(1, name.length - 8)];
        return inner;
    }
    return name;
}

static void fios_atomic_copy(NSURL *src, NSURL *dst, NSDate *mtime, NSError **outErr) {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSURL *tmp = [dst.URLByDeletingLastPathComponent URLByAppendingPathComponent:
                  [NSString stringWithFormat:@".%@.fios-tmp", dst.lastPathComponent]];
    [fm removeItemAtURL:tmp error:nil];
    if (![fm copyItemAtURL:src toURL:tmp error:outErr]) {
        return;
    }
    if (mtime) {
        [fm setAttributes:@{NSFileModificationDate: mtime} ofItemAtPath:tmp.path error:nil];
    }
    NSURL *replaced = nil;
    if ([fm fileExistsAtPath:dst.path]) {
        if (![fm replaceItemAtURL:dst withItemAtURL:tmp backupItemName:nil options:0 resultingItemURL:&replaced error:outErr]) {
            [fm removeItemAtURL:tmp error:nil];
            return;
        }
    } else {
        if (![fm moveItemAtURL:tmp toURL:dst error:outErr]) {
            [fm removeItemAtURL:tmp error:nil];
            return;
        }
    }
}

static void fios_perform_sync(void (^completion)(NSString *status)) {
    if (!g_local_saves_path) {
        if (completion) dispatch_async(dispatch_get_main_queue(), ^{ completion(@"No local dir"); });
        return;
    }

    BOOL stale = NO;
    NSURL *cloudURL = fios_resolve_cloud_url(&stale);
    if (!cloudURL) {
        g_status_text = stale ? @"Re-pick folder" : @"No folder picked";
        if (completion) dispatch_async(dispatch_get_main_queue(), ^{ completion(g_status_text); });
        return;
    }

    g_status_text = @"Syncing…";
    NSFileManager *fm = NSFileManager.defaultManager;
    NSURL *localURL = [NSURL fileURLWithPath:g_local_saves_path isDirectory:YES];
    [fm createDirectoryAtURL:localURL withIntermediateDirectories:YES attributes:nil error:nil];

    NSMutableDictionary<NSString *, NSDictionary *> *meta =
        [[NSUserDefaults.standardUserDefaults dictionaryForKey:kMetaKey] mutableCopy] ?: [NSMutableDictionary dictionary];

    __block int pulled = 0;
    __block int pushed = 0;
    __block int downloading = 0;
    __block int conflicts = 0;

    NSError *coordErr = nil;
    NSFileCoordinator *coord = [[NSFileCoordinator alloc] initWithFilePresenter:nil];
    [coord coordinateReadingItemAtURL:cloudURL
                              options:NSFileCoordinatorReadingWithoutChanges
                                error:&coordErr
                           byAccessor:^(NSURL *safeCloud) {
        NSArray<NSString *> *localNames = [fm contentsOfDirectoryAtPath:localURL.path error:nil] ?: @[];
        NSArray<NSString *> *cloudNames = [fm contentsOfDirectoryAtPath:safeCloud.path error:nil] ?: @[];

        NSMutableDictionary<NSString *, NSNumber *> *localMap = [NSMutableDictionary dictionary];
        for (NSString *n in localNames) {
            if (fios_should_sync_zip(n)) localMap[n] = @YES;
        }

        NSMutableDictionary<NSString *, NSString *> *cloudMap = [NSMutableDictionary dictionary];
        for (NSString *n in cloudNames) {
            NSString *real = fios_real_name_for_icloud(n);
            if (fios_should_sync_zip(real)) {
                cloudMap[real] = n;
            }
        }

        NSMutableSet<NSString *> *allNames = [NSMutableSet setWithArray:localMap.allKeys];
        [allNames addObjectsFromArray:cloudMap.allKeys];

        for (NSString *name in allNames) {
            NSURL *lFile = [localURL URLByAppendingPathComponent:name];
            NSString *cloudActualName = cloudMap[name] ?: name;
            NSURL *cFile = [safeCloud URLByAppendingPathComponent:name];
            BOOL isEvicted = ![cloudActualName isEqualToString:name];

            if (isEvicted) {
                NSError *dlErr = nil;
                [fm startDownloadingUbiquitousItemAtURL:cFile error:&dlErr];
                downloading++;
                continue;
            }

            NSDictionary *lAttr = localMap[name] ? [fm attributesOfItemAtPath:lFile.path error:nil] : nil;
            NSDictionary *cAttr = cloudMap[name] ? [fm attributesOfItemAtPath:cFile.path error:nil] : nil;

            NSDate *lDate = lAttr[NSFileModificationDate];
            NSDate *cDate = cAttr[NSFileModificationDate];
            unsigned long long lSize = [lAttr[NSFileSize] unsignedLongLongValue];
            unsigned long long cSize = [cAttr[NSFileSize] unsignedLongLongValue];

            if (lAttr && !cAttr) {
                NSError *err = nil;
                fios_atomic_copy(lFile, cFile, lDate, &err);
                if (!err) {
                    pushed++;
                    meta[name] = @{@"mtime": @(lDate.timeIntervalSince1970), @"size": @(lSize)};
                }
            } else if (!lAttr && cAttr) {
                NSError *err = nil;
                fios_atomic_copy(cFile, lFile, cDate, &err);
                if (!err) {
                    pulled++;
                    meta[name] = @{@"mtime": @(cDate.timeIntervalSince1970), @"size": @(cSize)};
                }
            } else if (lAttr && cAttr) {
                NSTimeInterval lt = lDate.timeIntervalSince1970;
                NSTimeInterval ct = cDate.timeIntervalSince1970;
                if (fabs(lt - ct) < 1.5 && lSize == cSize) {
                    continue; /* Already identical */
                }
                NSDictionary *prev = meta[name];
                double lastSync = [prev[@"mtime"] doubleValue];
                BOOL localChanged = (lastSync > 0.0) && (lt > lastSync + 1.5);
                BOOL cloudChanged = (lastSync > 0.0) && (ct > lastSync + 1.5);

                if (localChanged && cloudChanged) {
                    // Preserve the older copy as a conflict zip so zero progress is ever lost.
                    NSString *stem = name.stringByDeletingPathExtension;
                    NSString *conflictName = [NSString stringWithFormat:@"%@-conflict-ios.zip", stem];
                    NSURL *conflictURL = [safeCloud URLByAppendingPathComponent:conflictName];
                    [fm copyItemAtURL:lFile toURL:conflictURL error:nil];
                    fios_atomic_copy(cFile, lFile, cDate, nil);
                    meta[name] = @{@"mtime": @(ct), @"size": @(cSize)};
                    conflicts++;
                } else if (lt > ct + 1.5) {
                    NSError *err = nil;
                    fios_atomic_copy(lFile, cFile, lDate, &err);
                    if (!err) {
                        pushed++;
                        meta[name] = @{@"mtime": @(lt), @"size": @(lSize)};
                    }
                } else if (ct > lt + 1.5) {
                    NSError *err = nil;
                    fios_atomic_copy(cFile, lFile, cDate, &err);
                    if (!err) {
                        pulled++;
                        meta[name] = @{@"mtime": @(ct), @"size": @(cSize)};
                    }
                }
            }
        }
    }];

    [NSUserDefaults.standardUserDefaults setObject:meta forKey:kMetaKey];

    if (coordErr) {
        g_status_text = @"Sync error";
        fprintf(stderr, "FIOS sync error: %s\n", coordErr.localizedDescription.UTF8String);
    } else if (downloading > 0) {
        g_status_text = [NSString stringWithFormat:@"Fetching %d…", downloading];
    } else if (conflicts > 0) {
        g_status_text = [NSString stringWithFormat:@"Synced (%d conflict saved)", conflicts];
    } else if (pulled > 0 || pushed > 0) {
        g_status_text = [NSString stringWithFormat:@"Synced ↓%d ↑%d", pulled, pushed];
    } else {
        NSDateFormatter *df = [NSDateFormatter new];
        df.dateFormat = @"HH:mm";
        g_status_text = [NSString stringWithFormat:@"Synced %@", [df stringFromDate:NSDate.date]];
    }

    NSString *finalStatus = g_status_text;
    if (completion) {
        dispatch_async(dispatch_get_main_queue(), ^{ completion(finalStatus); });
    }
}

static void fios_schedule_debounced_sync(void) {
    if (!g_sync_queue) return;
    dispatch_async(g_sync_queue, ^{
        if (g_pending_sync) {
            dispatch_block_cancel(g_pending_sync);
            g_pending_sync = nil;
        }
        g_pending_sync = dispatch_block_create(0, ^{
            fios_perform_sync(nil);
        });
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.0 * NSEC_PER_SEC)), g_sync_queue, g_pending_sync);
    });
}

static void fios_start_local_watcher(void) {
    if (g_dir_watch || !g_local_saves_path) return;
    g_watch_fd = open(g_local_saves_path.fileSystemRepresentation, O_EVTONLY);
    if (g_watch_fd < 0) return;
    g_dir_watch = dispatch_source_create(DISPATCH_SOURCE_TYPE_VNODE, (uintptr_t)g_watch_fd, DISPATCH_VNODE_WRITE, g_sync_queue);
    dispatch_source_set_event_handler(g_dir_watch, ^{ fios_schedule_debounced_sync(); });
    dispatch_source_set_cancel_handler(g_dir_watch, ^{
        if (g_watch_fd >= 0) { close(g_watch_fd); g_watch_fd = -1; }
    });
    dispatch_resume(g_dir_watch);
}

void FIOSSaveSyncInitialize(NSString *localSavesPath) {
    g_local_saves_path = [localSavesPath copy];
    if (!g_sync_queue) {
        dispatch_queue_attr_t attr = dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_UTILITY, 0);
        g_sync_queue = dispatch_queue_create("org.factorio-ios.savesync", attr);
        dispatch_queue_set_specific(g_sync_queue, &kSyncQueueKey, (void *)&kSyncQueueKey, NULL);
    }
    [NSFileManager.defaultManager createDirectoryAtPath:g_local_saves_path withIntermediateDirectories:YES attributes:nil error:nil];
    fios_start_local_watcher();

    [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationWillEnterForegroundNotification
                                                    object:nil
                                                     queue:nil
                                                usingBlock:^(NSNotification *n) {
        (void)n;
        FIOSSaveSyncNow(NO, nil);
    }];
    [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationDidEnterBackgroundNotification
                                                    object:nil
                                                     queue:nil
                                                usingBlock:^(NSNotification *n) {
        (void)n;
        __block UIBackgroundTaskIdentifier bg = UIBackgroundTaskInvalid;
        bg = [UIApplication.sharedApplication beginBackgroundTaskWithName:@"fios-save-sync" expirationHandler:^{
            if (bg != UIBackgroundTaskInvalid) {
                [UIApplication.sharedApplication endBackgroundTask:bg];
                bg = UIBackgroundTaskInvalid;
            }
        }];
        FIOSSaveSyncNow(NO, ^(NSString *s) {
            (void)s;
            if (bg != UIBackgroundTaskInvalid) {
                [UIApplication.sharedApplication endBackgroundTask:bg];
                bg = UIBackgroundTaskInvalid;
            }
        });
    }];
}

void FIOSSaveSyncNow(BOOL interactive, void (^completion)(NSString *status)) {
    (void)interactive;
    if (!g_sync_queue) return;
    dispatch_async(g_sync_queue, ^{ fios_perform_sync(completion); });
}

void FIOSSaveSyncFlushSync(void) {
    if (!g_sync_queue || !FIOSSaveSyncHasFolder()) return;
    if (dispatch_get_specific(&kSyncQueueKey) != NULL) {
        fios_perform_sync(nil);
        return;
    }
    dispatch_sync(g_sync_queue, ^{
        if (g_pending_sync) {
            dispatch_block_cancel(g_pending_sync);
            g_pending_sync = nil;
        }
        fios_perform_sync(nil);
    });
}

void FIOSSaveSyncPresentFolderPicker(UIViewController *presenter, void (^completion)(NSString *status)) {
    if (!presenter) {
        if (completion) completion(@"No presenter");
        return;
    }
    dispatch_async(dispatch_get_main_queue(), ^{
        UIDocumentPickerViewController *picker =
            [[UIDocumentPickerViewController alloc] initForOpeningContentTypes:@[UTTypeFolder] asCopy:NO];
        picker.allowsMultipleSelection = NO;
        g_picker_delegate = [FIOSSavePickerDelegate new];
        g_picker_delegate.completion = completion;
        picker.delegate = g_picker_delegate;
        picker.presentationController.delegate = g_picker_delegate;
        [presenter presentViewController:picker animated:YES completion:nil];
    });
}

BOOL FIOSSaveSyncHasFolder(void) {
    NSData *bookmark = [NSUserDefaults.standardUserDefaults dataForKey:kBookmarkKey];
    return bookmark.length > 0;
}

NSString *FIOSSaveSyncStatusText(void) {
    return g_status_text ?: @"Not configured";
}

NSString *FIOSSaveSyncFolderName(void) {
    if (g_opened_cloud_url) {
        return g_opened_cloud_url.lastPathComponent ?: @"saves";
    }
    BOOL stale = NO;
    NSURL *u = fios_resolve_cloud_url(&stale);
    return u ? (u.lastPathComponent ?: @"saves") : @"None";
}
