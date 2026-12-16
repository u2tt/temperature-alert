#pragma once

#import <AppKit/AppKit.h>
#import "TemperatureMonitorService.hpp"

NS_ASSUME_NONNULL_BEGIN

// 菜单栏常驻控制器：显示当前温度与监控状态，并提供快捷操作菜单。
@interface StatusItemController : NSObject <TemperatureMonitorServiceDelegate>
- (instancetype)initWithService:(TemperatureMonitorService*)service
                    openDashboard:(void (^)(void))openDashboard
                 openNotifications:(void (^)(void))openNotifications
                      showAbout:(void (^)(void))showAbout;
- (nullable NSString*)statusItemTitle;
- (BOOL)hasStatusItem;
@end

NS_ASSUME_NONNULL_END
