#import "TemperatureMonitorService.hpp"

#import <AppKit/AppKit.h>

#include "LoginItemService.hpp"
#include "SensorNames.hpp"
#include "SensorTemperature.hpp"
#include "SmcTemperatureReader.hpp"
#include "TemperatureAlertState.hpp"
#include "TemperatureNotificationService.hpp"

#include <cmath>
#include <optional>
#include <vector>

using namespace temperature_alert;

namespace {
NSString* const hasLaunchedKey = @"TemperatureAlertHasLaunched";
}

@implementation TemperatureMonitorService {
    NSUserDefaults* _defaults;
    NSTimer* _timer;
    TemperatureNotificationService* _notifications;
    LoginItemService* _loginItemService;
    dispatch_queue_t _sensorQueue;
    SmcTemperatureReader _reader;
    MonitorSettings _settings;
    std::string _hardwareModel;
    std::optional<TemperatureAlertState> _state;
    std::vector<std::uint32_t> _sensorKeys;
    std::optional<double> _currentReading;
    NSDate* _lastReadingAt;
    NSDate* _lastSuccessfulScanAt;
    NSString* _feedbackMessage;
    NotificationAccess _notificationAccess;
    BOOL _scanning;
    BOOL _polling;
    BOOL _awaitingPermission;
    BOOL _started;
    BOOL _firstLaunch;
    BOOL _loginItemEnabled;
    LoginItemStatus _loginItemStatus;
    BOOL _feedbackFromScan;
    std::uint64_t _permissionAttempt;
    double _awaitingSinceUptime;
    std::uint64_t _revision;
    id _wakeObserver;
}

@synthesize delegate = _delegate;

- (instancetype)initWithDefaults:(NSUserDefaults*)defaults {
    self = [super init];
    if (self) {
        _defaults = defaults;
        _settings = loadMonitorSettings(_defaults);
        _hardwareModel = currentHardwareModel();
        _state.emplace(AlertConfig{_settings.enabled, _settings.sensor.value_or(0), _settings.thresholdCelsius});
        _notifications = [[TemperatureNotificationService alloc] init];
        _loginItemService = [[LoginItemService alloc] init];
        _loginItemStatus = [_loginItemService status];
        _loginItemEnabled = _loginItemStatus == LoginItemStatus::Enabled;
        _sensorQueue = dispatch_queue_create("local.temperaturealert.sensor", DISPATCH_QUEUE_SERIAL);
        _notificationAccess = NotificationAccess::Unavailable;
        _firstLaunch = ![_defaults boolForKey:hasLaunchedKey];
        if (_firstLaunch) [_defaults setBool:YES forKey:hasLaunchedKey];

        id workspaceObserver = NSWorkspace.sharedWorkspace.notificationCenter;
        __weak TemperatureMonitorService* weakSelf = self;
        _wakeObserver = [workspaceObserver addObserverForName:NSWorkspaceDidWakeNotification object:nil queue:nil
                                   usingBlock:^(NSNotification* note) {
                                       (void)note;
                                       TemperatureMonitorService* strongSelf = weakSelf;
                                       if (strongSelf) [strongSelf handleWake];
                                   }];
    }
    return self;
}

- (void)dealloc {
    [NSWorkspace.sharedWorkspace.notificationCenter removeObserver:_wakeObserver];
    [_timer invalidate];
}

#pragma mark - 只读状态

- (NSArray<NSNumber*>*)sensors {
    NSMutableArray<NSNumber*>* result = [NSMutableArray arrayWithCapacity:_sensorKeys.size()];
    for (const auto key : _sensorKeys) [result addObject:@(key)];
    return result;
}

- (NSNumber*)currentReadingCelsius {
    return _currentReading ? @(*_currentReading) : nil;
}

- (NSDate*)lastReadingAt { return _lastReadingAt; }
- (NSDate*)lastSuccessfulScanAt { return _lastSuccessfulScanAt; }
- (BOOL)scanInProgress { return _scanning; }
- (NotificationAccess)notificationAccess { return _notificationAccess; }
- (NSString*)feedbackMessage { return _feedbackMessage; }
- (BOOL)loginItemEnabled { return _loginItemEnabled; }
- (LoginItemStatus)loginItemStatus { return _loginItemStatus; }
- (BOOL)firstLaunch { return _firstLaunch; }
- (MonitorSettings)currentSettings { return _settings; }

#pragma mark - 程序坞图标策略

// 默认不驻留程序坞（Accessory）：仅菜单栏图标活动；开启设置后恢复为普通 Dock 应用。
- (void)applyActivationPolicy {
    const NSApplicationActivationPolicy desired = _settings.showDockIcon
                                                      ? NSApplicationActivationPolicyRegular
                                                      : NSApplicationActivationPolicyAccessory;
    if (NSApp.activationPolicy != desired) {
        [NSApp setActivationPolicy:desired];
    }
}

#pragma mark - 生命周期

- (void)start {
    if (_started) return;
    _started = YES;
    [self applyActivationPolicy];
    [self synchronizeLoginItem];
    [self refreshNotificationAccess];
    [self scanSensors];
    __weak TemperatureMonitorService* weakSelf = self;
    _timer = [NSTimer scheduledTimerWithTimeInterval:3.0 repeats:YES block:^(NSTimer* timer) {
        (void)timer;
        [weakSelf sampleNow];
    }];
    _timer.tolerance = 0.4;
}

- (void)stop {
    [_timer invalidate];
    _timer = nil;
    _started = NO;
    // 作废所有在途队列回调与授权回调，避免停机后仍采样或发通知。
    ++_revision;
    ++_permissionAttempt;
    _awaitingPermission = NO;
    _polling = NO;
    _scanning = NO;
}

- (void)handleWake {
    if (!_started) return;
    // 作废睡眠前已排队的主队列采样结果，唤醒后以新鲜读数为准。
    ++_revision;
    // 系统唤醒后重建 SMC 连接；传感器列表为空时补扫一次，并立即刷新状态。
    dispatch_async(_sensorQueue, ^{
        self->_reader.resetConnection();
    });
    [self refreshNotificationAccess];
    if (_sensorKeys.empty()) {
        [self scanSensors];
    } else {
        [self sampleNow];
    }
    [self notifyDelegate];
}

#pragma mark - 登录项对账

- (void)synchronizeLoginItem {
    const BOOL desired = _settings.launchAtLogin;
    LoginItemStatus status = [_loginItemService status];
    _loginItemStatus = status;
    _loginItemEnabled = status == LoginItemStatus::Enabled;
    // 已处于期望状态时不重复注册，避免无谓同步调用与瞬时失败回滚。
    if ((desired && status == LoginItemStatus::Enabled) ||
        (!desired && status == LoginItemStatus::Disabled)) return;
    NSError* error = nil;
    if (![_loginItemService setEnabled:desired error:&error]) {
        status = [_loginItemService status];
        _loginItemStatus = status;
        _loginItemEnabled = status == LoginItemStatus::Enabled;
        // 只有系统给出确定状态时才回写期望值；未知状态保留用户意图，等待下次启动再对账。
        if (status == LoginItemStatus::Enabled || status == LoginItemStatus::Disabled) {
            _settings.launchAtLogin = _loginItemEnabled;
            saveMonitorSettings(_defaults, _settings);
        }
        _feedbackMessage = [NSString stringWithFormat:@"开机自启未生效：%@",
                            error.localizedDescription ?: @"系统登录项不可用。"];
        _feedbackFromScan = NO;
        return;
    }
    status = [_loginItemService status];
    _loginItemStatus = status;
    _loginItemEnabled = status == LoginItemStatus::Enabled;
    if (desired && status == LoginItemStatus::RequiresApproval) {
        // 已登记但需用户在系统设置中批准：保留期望值，不回滚。
        _feedbackMessage = @"开机自启已登记，等待系统批准（系统设置 → 通用 → 登录项）。";
        _feedbackFromScan = NO;
        return;
    }
    if (_loginItemEnabled != desired &&
        (status == LoginItemStatus::Enabled || status == LoginItemStatus::Disabled)) {
        _settings.launchAtLogin = _loginItemEnabled;
        saveMonitorSettings(_defaults, _settings);
        _feedbackMessage = @"开机自启状态未按预期生效，已恢复为系统实际状态。";
        _feedbackFromScan = NO;
    }
}

#pragma mark - 传感器扫描与采样

- (void)scanSensors {
    if (_scanning) return;
    _scanning = YES;
    const auto revision = _revision;
    [self notifyDelegate];
    dispatch_async(_sensorQueue, ^{
        const auto keys = self->_reader.discoverNamedForModel(self->_hardwareModel);
        dispatch_async(dispatch_get_main_queue(), ^{
            self->_scanning = NO;
            if (!self->_started || self->_revision != revision) return;
            self->_sensorKeys = keys;
            // 迟到的扫描结果不得覆盖登录对账、保存等更新的反馈。
            if (!self->_feedbackMessage || self->_feedbackFromScan) {
                if (!keys.empty()) {
                    self->_lastSuccessfulScanAt = [NSDate date];
                    self->_feedbackMessage = [NSString stringWithFormat:@"找到 %zu 个温度传感器。", keys.size()];
                } else {
                    self->_feedbackMessage = @"没有找到可读取的温度传感器。可尝试重新扫描。";
                }
                self->_feedbackFromScan = YES;
            } else if (!keys.empty()) {
                self->_lastSuccessfulScanAt = [NSDate date];
            }
            [self notifyDelegate];
            [self sampleNow];
        });
    });
}

- (void)sampleNow {
    if (!_started) return;
    if (_awaitingPermission) {
        // 授权系统回调异常迟迟不回时，30 秒后放弃等待恢复采样，避免监控停摆。
        if (NSProcessInfo.processInfo.systemUptime - _awaitingSinceUptime > 30.0) {
            _awaitingPermission = NO;
            ++_permissionAttempt;
            [self refreshNotificationAccess];
        } else {
            return;
        }
    }
    if (_scanning || _polling || !_settings.enabled || !_settings.sensor) return;
    const auto sensor = *_settings.sensor;
    const auto revision = _revision;
    _polling = YES;
    dispatch_async(_sensorQueue, ^{
        const auto reading = self->_reader.read(sensor);
        dispatch_async(dispatch_get_main_queue(), ^{
            self->_polling = NO;
            if (self->_revision != revision) return;
            [self acceptReading:reading from:sensor revision:revision];
        });
    });
}

- (void)acceptReading:(std::optional<double>)reading from:(std::uint32_t)sensor revision:(std::uint64_t)revision {
    if (!reading) {
        _currentReading.reset();
        [self notifyDelegate];
        return;
    }
    _currentReading = reading;
    _lastReadingAt = [NSDate date];
    (void)_state->process(sensor, *reading);
    const auto attempt = _state->beginNotificationAttempt(NSProcessInfo.processInfo.systemUptime);
    if (!attempt) {
        [self notifyDelegate];
        return;
    }
    const auto bodyText = temperatureAlertMessage(sensorDisplayName(sensor), *reading, _settings.thresholdCelsius);
    NSString* body = [NSString stringWithUTF8String:bodyText.c_str()];
    [_notifications sendTitle:@"硬件温度达到阈值" body:body ifCurrent:^BOOL{
        return self->_revision == revision && self->_state->isNotificationAttemptActive(*attempt);
    } completion:^(BOOL submitted, NSString* reason) {
        self->_state->finishNotificationAttempt(*attempt, submitted);
        self->_feedbackMessage = submitted ? @"已将高温提醒提交给 macOS。"
            : [NSString stringWithFormat:@"提醒未发送：%@", reason ?: @"系统通知不可用。"];
        self->_feedbackFromScan = NO;
        [self refreshNotificationAccess];
        [self notifyDelegate];
    }];
    [self notifyDelegate];
}

#pragma mark - 设置与通知权限

- (BOOL)applySettings:(const MonitorSettings&)next {
    if (next.enabled && !next.sensor) {
        _feedbackMessage = @"请先选择要监控的一个传感器。";
        _feedbackFromScan = NO;
        [self notifyDelegate];
        return NO;
    }
    if (!saveMonitorSettings(_defaults, next)) {
        _feedbackMessage = @"无法保存设置；现有监控设置未更改。";
        _feedbackFromScan = NO;
        [self notifyDelegate];
        return NO;
    }
    const auto wasEnabled = _settings.enabled;
    // 阈值比较留容差：华氏文本往返换算的浮点尾差不应被误判为变更而重新布防。
    const auto monitoringChanged = _settings.enabled != next.enabled || _settings.sensor != next.sensor ||
                                   std::fabs(_settings.thresholdCelsius - next.thresholdCelsius) > 0.01;
    _settings = next;
    _feedbackMessage = @"已保存。";
    _feedbackFromScan = NO;
    if (monitoringChanged) {
        ++_revision;
        _state->updateConfig({_settings.enabled, _settings.sensor.value_or(0), _settings.thresholdCelsius});
        _currentReading.reset();
    }
    [self synchronizeLoginItem];
    [self applyActivationPolicy];
    if (monitoringChanged && _settings.enabled && !wasEnabled) {
        // 首次启用等待授权弹窗结束，避免授权期间已高温而消耗本轮提醒。
        [self beginPermissionRequestIfNeeded];
    } else {
        if (!_settings.enabled) {
            // 停用即作废仍在途的授权回调，后续保存不得再被旧回调清标志或触发采样。
            ++_permissionAttempt;
            _awaitingPermission = NO;
        }
        [self refreshNotificationAccess];
        if (!_awaitingPermission) [self sampleNow];
    }
    [self notifyDelegate];
    return YES;
}

- (void)setMonitoringEnabled:(BOOL)enabled {
    if (_settings.enabled == enabled) return;
    MonitorSettings next = _settings;
    next.enabled = enabled;
    [self applySettings:next];
}

- (void)beginPermissionRequestIfNeeded {
    if (_awaitingPermission) return;
    _awaitingPermission = YES;
    _awaitingSinceUptime = NSProcessInfo.processInfo.systemUptime;
    const auto attempt = ++_permissionAttempt;
    [_notifications requestAuthorizationIfNeeded:^(NotificationAccess result) {
        // 旧轮次回调（已停用/已停机/已被新请求取代）不得清除新一轮的等待标志。
        if (self->_permissionAttempt != attempt) return;
        self->_awaitingPermission = NO;
        self->_notificationAccess = result;
        [self notifyDelegate];
        [self sampleNow];
    }];
}

- (void)refreshNotificationAccess {
    if (_awaitingPermission) return;
    const auto revision = _revision;
    [_notifications refreshAccess:^(NotificationAccess access) {
        if (self->_revision != revision || self->_awaitingPermission) return;
        self->_notificationAccess = access;
        // 配置已启用但授权仍未决定（例如首次授权时退出过 App）：继续完成授权。
        if (self->_started && self->_settings.enabled && access == NotificationAccess::NotDetermined) {
            [self beginPermissionRequestIfNeeded];
            [self notifyDelegate];
            return;
        }
        [self notifyDelegate];
    }];
}

- (void)notifyDelegate {
    [self.delegate monitorServiceDidUpdate:self];
}

@end
