#import "TemperatureNotificationService.hpp"
#import <AppKit/AppKit.h>
#import <UserNotifications/UserNotifications.h>

using temperature_alert::NotificationAccess;

namespace {
NotificationAccess classify(UNNotificationSettings* settings) API_AVAILABLE(macos(10.14)) {
    switch (settings.authorizationStatus) {
        case UNAuthorizationStatusNotDetermined: return NotificationAccess::NotDetermined;
        case UNAuthorizationStatusDenied: return NotificationAccess::Denied;
        case UNAuthorizationStatusAuthorized:
        case UNAuthorizationStatusProvisional:
            if (settings.alertSetting == UNNotificationSettingEnabled) return NotificationAccess::Authorized;
            if (settings.notificationCenterSetting == UNNotificationSettingEnabled) return NotificationAccess::Quiet;
            return NotificationAccess::Denied;
        default: return NotificationAccess::Unavailable;
    }
}
}

#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
@interface TemperatureNotificationService () <UNUserNotificationCenterDelegate, NSUserNotificationCenterDelegate>
@end

@implementation TemperatureNotificationService {
    BOOL _requestInFlight;
    NSMutableArray<void (^)(NotificationAccess)>* _pendingPermissionCompletions;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _pendingPermissionCompletions = [NSMutableArray array];
        if (@available(macOS 10.14, *)) {
            [UNUserNotificationCenter currentNotificationCenter].delegate = self;
        } else {
            [NSUserNotificationCenter defaultUserNotificationCenter].delegate = self;
        }
    }
    return self;
}

- (void)refreshAccess:(void (^)(NotificationAccess))completion {
    if (@available(macOS 10.14, *)) {
        UNUserNotificationCenter* center = [UNUserNotificationCenter currentNotificationCenter];
        if (!center) {
            completion(NotificationAccess::Unavailable);
            return;
        }
        [center getNotificationSettingsWithCompletionHandler:^(UNNotificationSettings* settings) {
            dispatch_async(dispatch_get_main_queue(), ^{
                completion(settings ? classify(settings) : NotificationAccess::Unavailable);
            });
        }];
    } else {
        completion([NSUserNotificationCenter defaultUserNotificationCenter] ? NotificationAccess::Legacy
                                                                           : NotificationAccess::Unavailable);
    }
}

- (void)requestIfEnablingFrom:(BOOL)wasEnabled to:(BOOL)enabled
                  completion:(void (^)(NotificationAccess))completion {
    [self refreshAccess:^(NotificationAccess access) {
        if (@available(macOS 10.14, *)) {
            if (temperature_alert::shouldAskForNotifications(wasEnabled, enabled, access)) {
                if (self->_requestInFlight) {
                    // 已有授权请求在途：排队等待其结果，不得以未决状态提前回调让上层误判已结束。
                    [self->_pendingPermissionCompletions addObject:[completion copy]];
                    return;
                }
                self->_requestInFlight = YES;
                UNUserNotificationCenter* center = [UNUserNotificationCenter currentNotificationCenter];
                [center requestAuthorizationWithOptions:UNAuthorizationOptionAlert
                                      completionHandler:^(BOOL granted, NSError* error) {
                    (void)granted;
                    dispatch_async(dispatch_get_main_queue(), ^{
                        self->_requestInFlight = NO;
                        NSMutableArray* completions = [NSMutableArray arrayWithArray:self->_pendingPermissionCompletions];
                        [self->_pendingPermissionCompletions removeAllObjects];
                        [completions addObject:[completion copy]];
                        if (error) {
                            NSLog(@"温度提醒：无法请求通知权限：%@", error.localizedDescription);
                            for (void (^pending)(NotificationAccess) in completions) {
                                pending(NotificationAccess::Unavailable);
                            }
                        } else {
                            [self refreshAccess:^(NotificationAccess result) {
                                for (void (^pending)(NotificationAccess) in completions) {
                                    pending(result);
                                }
                            }];
                        }
                    });
                }];
                return;
            }
        }
        completion(access);
    }];
}

- (void)requestAuthorizationIfNeeded:(void (^)(NotificationAccess))completion {
    // 启动修复路径：配置已启用但授权仍未决定时（例如首次授权时退出过 App）继续询问。
    [self requestIfEnablingFrom:NO to:YES completion:completion];
}

- (void)sendTitle:(NSString*)title body:(NSString*)body
          ifCurrent:(BOOL (^)(void))isCurrent
         completion:(void (^)(BOOL submitted, NSString* reason))completion {
    [self refreshAccess:^(NotificationAccess access) {
        if (!isCurrent()) return;
        if (!temperature_alert::canSendNotification(access)) {
            completion(NO, @"没有可用的通知权限。");
            return;
        }
        if (@available(macOS 10.14, *)) {
            UNMutableNotificationContent* content = [[UNMutableNotificationContent alloc] init];
            content.title = title;
            content.body = body;
            UNNotificationRequest* request = [UNNotificationRequest requestWithIdentifier:NSUUID.UUID.UUIDString
                                                                                  content:content trigger:nil];
            [[UNUserNotificationCenter currentNotificationCenter] addNotificationRequest:request
                                                                    withCompletionHandler:^(NSError* error) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    if (isCurrent()) completion(error == nil, error.localizedDescription);
                });
            }];
        } else {
            NSUserNotification* notice = [[NSUserNotification alloc] init];
            notice.title = title;
            notice.informativeText = body;
            [[NSUserNotificationCenter defaultUserNotificationCenter] deliverNotification:notice];
            completion(YES, nil);
        }
    }];
}

- (void)userNotificationCenter:(UNUserNotificationCenter*)center
       willPresentNotification:(UNNotification*)notification
         withCompletionHandler:(void (^)(UNNotificationPresentationOptions))completion API_AVAILABLE(macos(10.14)) {
    (void)center;
    (void)notification;
    if (@available(macOS 11.0, *)) {
        completion(UNNotificationPresentationOptionBanner | UNNotificationPresentationOptionList);
    } else {
        completion(UNNotificationPresentationOptionAlert);
    }
}

- (BOOL)userNotificationCenter:(NSUserNotificationCenter*)center
     shouldPresentNotification:(NSUserNotification*)notification {
    (void)center;
    (void)notification;
    return YES;
}
@end
#pragma clang diagnostic pop
