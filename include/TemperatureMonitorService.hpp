#pragma once

#import <Foundation/Foundation.h>

#include "LoginItemService.hpp"
#include "MonitorSettings.hpp"
#include "NotificationPolicy.hpp"

@class TemperatureMonitorService;

NS_ASSUME_NONNULL_BEGIN

@protocol TemperatureMonitorServiceDelegate <NSObject>
- (void)monitorServiceDidUpdate:(TemperatureMonitorService*)service;
@end

// 独立于窗口生命周期的监控引擎：独占采样定时器、传感器扫描/读取、
// 阈值状态机与通知协调，并通过 delegate 向菜单栏和主窗口发布状态。
@interface TemperatureMonitorService : NSObject

@property (nonatomic, weak) id<TemperatureMonitorServiceDelegate> delegate;
@property (nonatomic, readonly) NSArray<NSNumber*>* sensors;
@property (nonatomic, readonly, nullable) NSNumber* currentReadingCelsius;
@property (nonatomic, readonly, nullable) NSDate* lastReadingAt;
@property (nonatomic, readonly, nullable) NSDate* lastSuccessfulScanAt;
@property (nonatomic, readonly) BOOL scanInProgress;
@property (nonatomic, readonly) temperature_alert::NotificationAccess notificationAccess;
@property (nonatomic, readonly, nullable) NSString* feedbackMessage;
@property (nonatomic, readonly) BOOL loginItemEnabled;
@property (nonatomic, readonly) LoginItemStatus loginItemStatus;
@property (nonatomic, readonly) BOOL firstLaunch;

- (instancetype)initWithDefaults:(NSUserDefaults*)defaults;
- (temperature_alert::MonitorSettings)currentSettings;

- (void)start;
- (void)stop;
- (void)scanSensors;
- (void)sampleNow;
- (void)refreshNotificationAccess;
// 保存并应用新设置；登录项期望值会与系统实际状态对账。返回是否保存成功。
- (BOOL)applySettings:(const temperature_alert::MonitorSettings&)next;
// 菜单栏快捷开关：不改变传感器与阈值，仅切换启用状态。
- (void)setMonitoringEnabled:(BOOL)enabled;

@end

NS_ASSUME_NONNULL_END
