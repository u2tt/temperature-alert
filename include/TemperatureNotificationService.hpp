#pragma once

#import <Foundation/Foundation.h>
#include "NotificationPolicy.hpp"

@interface TemperatureNotificationService : NSObject
- (void)refreshAccess:(void (^)(temperature_alert::NotificationAccess))completion;
// 若权限尚未决定则请求系统授权（不重复打扰已拒绝的用户）。
- (void)requestAuthorizationIfNeeded:(void (^)(temperature_alert::NotificationAccess))completion;
- (void)requestIfEnablingFrom:(BOOL)wasEnabled to:(BOOL)enabled
                  completion:(void (^)(temperature_alert::NotificationAccess))completion;
- (void)sendTitle:(NSString*)title body:(NSString*)body
          ifCurrent:(BOOL (^)(void))isCurrent
         completion:(void (^)(BOOL submitted, NSString* reason))completion;
@end
