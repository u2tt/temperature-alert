#import "TemperatureMonitorApp.hpp"

#import <AppKit/AppKit.h>

#include "MonitorSettings.hpp"
#include "SensorNames.hpp"
#include "StatusItemController.hpp"
#include "TemperatureMonitorService.hpp"

#include <cmath>
#include <optional>
#include <vector>

using namespace temperature_alert;

namespace {
NSString* sensorTitleForKey(std::uint32_t key) {
    const auto text = sensorDisplayName(key);
    return [[NSString alloc] initWithBytes:text.data() length:text.size() encoding:NSUTF8StringEncoding];
}

NSString* accessLabel(NotificationAccess access) {
    switch (access) {
        case NotificationAccess::NotDetermined: return @"通知权限：尚未在 macOS 中授权。启用提醒时将询问；若已启用仍未授权，将在启动时继续询问。";
        case NotificationAccess::Denied: return @"通知已关闭，监控仍在运行，但提醒不会显示。请在系统设置中允许「高温提醒」。";
        case NotificationAccess::Authorized: return @"通知已允许。";
        case NotificationAccess::Quiet: return @"通知已允许，但横幅已关闭，提醒会进入通知中心。";
        case NotificationAccess::Legacy: return @"通知样式由 macOS 的「通知」偏好设置控制。";
        case NotificationAccess::Unavailable: return @"无法取得通知权限状态。";
    }
    return @"无法取得通知权限状态。";
}

NSString* formatDisplayValue(double celsius, TemperatureUnit unit) {
    const double value = celsiusToDisplay(celsius, unit);
    return [NSString localizedStringWithFormat:@"%.1f", value];
}
}

@interface TemperatureMonitorApp : NSObject <NSApplicationDelegate, TemperatureMonitorServiceDelegate, TemperatureMonitorAppProbe, NSTextFieldDelegate>
- (instancetype)initWithDefaults:(NSUserDefaults*)defaults;
@end

@implementation TemperatureMonitorApp {
    NSUserDefaults* _defaults;
    TemperatureMonitorService* _service;
    StatusItemController* _statusItemController;
    NSWindow* _window;
    NSTextField* _reading;
    NSTextField* _monitorStatus;
    NSTextField* _lastUpdated;
    NSTextField* _threshold;
    NSTextField* _thresholdUnitLabel;
    NSSegmentedControl* _unitControl;
    NSTextField* _accessStatus;
    NSTextField* _feedback;
    NSPopUpButton* _sensor;
    NSButton* _enabled;
    NSButton* _loginItem;
    NSButton* _showMenuBarTemperature;
    NSButton* _showDockIcon;
    NSButton* _scanButton;
    NSButton* _saveButton;
    NSNumberFormatter* _numberFormat;
    NSArray<NSNumber*>* _populatedSensors;
    BOOL _controlsDirty;
    BOOL _loginEdited;
    BOOL _showTempEdited;
    BOOL _dockEdited;
    NSString* _feedbackOverride;
}

- (instancetype)initWithDefaults:(NSUserDefaults*)defaults {
    self = [super init];
    if (self) _defaults = defaults;
    return self;
}

#pragma mark - 生命周期

- (void)applicationDidFinishLaunching:(NSNotification*)notification {
    (void)notification;
    _service = [[TemperatureMonitorService alloc] initWithDefaults:_defaults];
    _service.delegate = self;
    _numberFormat = [[NSNumberFormatter alloc] init];
    _numberFormat.numberStyle = NSNumberFormatterDecimalStyle;
    _numberFormat.usesGroupingSeparator = NO;
    _numberFormat.minimumFractionDigits = 0;
    _numberFormat.maximumFractionDigits = 15;

    __weak TemperatureMonitorApp* weakSelf = self;
    _statusItemController = [[StatusItemController alloc]
        initWithService:_service
          openDashboard:^{
              [weakSelf showWindow];
          }
       openNotifications:^{
           [weakSelf openNotificationSettings];
       }
            showAbout:^{
                [weakSelf showAboutPanel];
            }];

    [self installApplicationMenu];
    [self makeWindow];
    [_service start];
    [self refreshUI];

    // 登录启动不自动弹出窗口；手动启动仍显示窗口便于首次使用。
    // SMAppService 登录启动无法通过参数区分，这里用「登录项已开启且系统刚启动不久」判断。
    const BOOL launchedAtLoginArg = [NSProcessInfo.processInfo.arguments containsObject:@"--launched-at-login"];
    const NSTimeInterval uptime = NSProcessInfo.processInfo.systemUptime;
    const BOOL likelyLoginLaunch = _service.loginItemEnabled && !_service.firstLaunch && uptime < 180;
    if (!launchedAtLoginArg && !likelyLoginLaunch) {
        [self showWindow];
    }
}

- (void)applicationDidBecomeActive:(NSNotification*)notification {
    (void)notification;
    [_service refreshNotificationAccess];
}

- (BOOL)applicationShouldHandleReopen:(NSApplication*)sender hasVisibleWindows:(BOOL)visible {
    (void)sender;
    if (!visible) [self showWindow];
    return YES;
}

- (void)applicationWillTerminate:(NSNotification*)notification {
    (void)notification;
    [_service stop];
}

- (void)showWindow {
    if (!_window) [self makeWindow];
    [NSApp activateIgnoringOtherApps:YES];
    [_window makeKeyAndOrderFront:nil];
    [self refreshUI];
}

- (nullable NSString*)statusItemTitle {
    return [_statusItemController statusItemTitle];
}

- (BOOL)hasStatusItem {
    return [_statusItemController hasStatusItem];
}

- (NSInteger)loginItemStatus {
    return static_cast<NSInteger>(_service.loginItemStatus);
}

#pragma mark - 菜单

- (NSMenuItem*)menuItemWithTitle:(NSString*)title action:(SEL)action keyEquivalent:(NSString*)key {
    NSMenuItem* item = [[NSMenuItem alloc] initWithTitle:title action:action keyEquivalent:key];
    item.target = self;
    return item;
}

- (void)installApplicationMenu {
    NSMenu* menu = [[NSMenu alloc] initWithTitle:@""];

    NSMenu* appMenu = [[NSMenu alloc] initWithTitle:@"高温提醒"];
    [appMenu addItem:[self menuItemWithTitle:@"关于高温提醒" action:@selector(showAboutPanel) keyEquivalent:@""]];
    [appMenu addItem:[NSMenuItem separatorItem]];
    [appMenu addItem:[self menuItemWithTitle:@"打开主窗口" action:@selector(showWindow) keyEquivalent:@"o"]];
    [appMenu addItem:[NSMenuItem separatorItem]];
    NSMenuItem* quit = [[NSMenuItem alloc] initWithTitle:@"退出高温提醒" action:@selector(terminate:) keyEquivalent:@"q"];
    [appMenu addItem:quit];
    NSMenuItem* appItem = [[NSMenuItem alloc] init];
    appItem.submenu = appMenu;
    [menu addItem:appItem];

    NSMenu* editMenu = [[NSMenu alloc] initWithTitle:@"编辑"];
    [editMenu addItemWithTitle:@"剪切" action:@selector(cut:) keyEquivalent:@"x"];
    [editMenu addItemWithTitle:@"复制" action:@selector(copy:) keyEquivalent:@"c"];
    [editMenu addItemWithTitle:@"粘贴" action:@selector(paste:) keyEquivalent:@"v"];
    [editMenu addItemWithTitle:@"全选" action:@selector(selectAll:) keyEquivalent:@"a"];
    NSMenuItem* editItem = [[NSMenuItem alloc] init];
    editItem.submenu = editMenu;
    [menu addItem:editItem];

    NSMenu* windowMenu = [[NSMenu alloc] initWithTitle:@"窗口"];
    [windowMenu addItem:[self menuItemWithTitle:@"打开主窗口" action:@selector(showWindow) keyEquivalent:@"o"]];
    NSMenuItem* windowItem = [[NSMenuItem alloc] init];
    windowItem.submenu = windowMenu;
    [menu addItem:windowItem];

    NSApp.mainMenu = menu;
}

- (void)showAboutPanel {
    NSString* version = [[NSBundle mainBundle] objectForInfoDictionaryKey:@"CFBundleShortVersionString"] ?: @"1.0";
    NSAlert* alert = [[NSAlert alloc] init];
    alert.messageText = @"高温提醒";
    alert.informativeText = [NSString stringWithFormat:
        @"版本 %@\n\n只读监控所选的硬件温度传感器，达到阈值时发送一条系统通知。\n不会写入 SMC、不会控制风扇，也不会联网。",
        version];
    alert.alertStyle = NSAlertStyleInformational;
    [alert addButtonWithTitle:@"好"];
    if (_window.isVisible) {
        [alert beginSheetModalForWindow:_window completionHandler:nil];
    } else {
        [alert runModal];
    }
}

- (void)openNotificationSettings {
    NSString* urlString = @"x-apple.systempreferences:com.apple.preference.notifications";
    NSURL* url = [NSURL URLWithString:urlString];
    if (url) [[NSWorkspace sharedWorkspace] openURL:url];
}

#pragma mark - 主窗口

- (void)makeWindow {
    if (_window) return;
    const auto settings = _service.currentSettings;
    _window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 580, 555)
                                        styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskMiniaturizable
                                          backing:NSBackingStoreBuffered defer:NO];
    _window.title = @"高温提醒";
    _window.releasedWhenClosed = NO;
    _window.minSize = NSMakeSize(520, 490);
    [_window center];

    _reading = [NSTextField labelWithString:@"— °C"];
    _reading.font = [NSFont monospacedDigitSystemFontOfSize:37 weight:NSFontWeightMedium];
    [_reading setAccessibilityLabel:@"当前温度"];
    _monitorStatus = [NSTextField labelWithString:@""];
    _monitorStatus.textColor = NSColor.secondaryLabelColor;
    _lastUpdated = [NSTextField labelWithString:@""];
    _lastUpdated.textColor = NSColor.secondaryLabelColor;
    _lastUpdated.font = [NSFont systemFontOfSize:NSFont.smallSystemFontSize];

    _sensor = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
    _sensor.accessibilityLabel = @"温度传感器";
    _sensor.target = self;
    _sensor.action = @selector(controlsChanged:);
    [_sensor addItemWithTitle:@"请选择传感器"];
    _scanButton = [NSButton buttonWithTitle:@"重新扫描" target:self action:@selector(scanSensors:)];

    _threshold = [[NSTextField alloc] initWithFrame:NSZeroRect];
    _threshold.accessibilityLabel = settings.unit == TemperatureUnit::Fahrenheit ? @"提醒阈值（华氏度）" : @"提醒阈值（摄氏度）";
    _threshold.stringValue = [_numberFormat stringFromNumber:@(celsiusToDisplay(settings.thresholdCelsius, settings.unit))];
    _threshold.alignment = NSTextAlignmentRight;
    _threshold.delegate = self;
    _thresholdUnitLabel = [NSTextField labelWithString:@(temperatureUnitSymbol(settings.unit))];
    _thresholdUnitLabel.textColor = NSColor.secondaryLabelColor;

    _unitControl = [NSSegmentedControl segmentedControlWithLabels:@[@"°C", @"°F"]
                                                   trackingMode:NSSegmentSwitchTrackingSelectOne
                                                             target:self action:@selector(unitChanged:)];
    _unitControl.accessibilityLabel = @"温度单位";
    _unitControl.selectedSegment = settings.unit == TemperatureUnit::Fahrenheit ? 1 : 0;

    _enabled = [NSButton checkboxWithTitle:@"启用高温通知" target:self action:@selector(controlsChanged:)];
    _enabled.state = settings.enabled ? NSControlStateValueOn : NSControlStateValueOff;
    _loginItem = [NSButton checkboxWithTitle:@"开机时自动启动" target:self action:@selector(controlsChanged:)];
    // 复选框显示用户期望值（待批准时也为开）；实际状态由服务反馈提示，两者不一致时以对账结果回写期望。
    _loginItem.state = settings.launchAtLogin ? NSControlStateValueOn : NSControlStateValueOff;
    _showMenuBarTemperature = [NSButton checkboxWithTitle:@"菜单栏显示温度" target:self action:@selector(controlsChanged:)];
    _showMenuBarTemperature.state = settings.showMenuBarTemperature ? NSControlStateValueOn : NSControlStateValueOff;
    _showDockIcon = [NSButton checkboxWithTitle:@"在程序坞显示图标" target:self action:@selector(controlsChanged:)];
    _showDockIcon.state = settings.showDockIcon ? NSControlStateValueOn : NSControlStateValueOff;
    _saveButton = [NSButton buttonWithTitle:@"应用设置" target:self action:@selector(saveSettings:)];
    _saveButton.keyEquivalent = @"\r";

    NSTextField* behavior = [NSTextField wrappingLabelWithString:@"只监控所选传感器。达到阈值提醒一次，回落 5 °C 后才会再次提醒。关闭窗口后监控仍在菜单栏后台运行，只有退出应用才停止。"];
    behavior.textColor = NSColor.secondaryLabelColor;

    _accessStatus = [NSTextField wrappingLabelWithString:@"正在检查通知权限…"];
    _accessStatus.textColor = NSColor.secondaryLabelColor;
    NSButton* openSettings = [NSButton buttonWithTitle:@"打开通知设置" target:self action:@selector(openNotificationSettings)];
    _feedback = [NSTextField wrappingLabelWithString:@""];
    _feedback.textColor = NSColor.secondaryLabelColor;

    NSTextField* sensorLabel = [NSTextField labelWithString:@"温度传感器"];
    NSTextField* thresholdLabel = [NSTextField labelWithString:@"提醒阈值"];
    [sensorLabel.widthAnchor constraintEqualToConstant:84].active = YES;
    [thresholdLabel.widthAnchor constraintEqualToConstant:84].active = YES;
    [_sensor.widthAnchor constraintEqualToConstant:235].active = YES;
    [_threshold.widthAnchor constraintEqualToConstant:86].active = YES;

    NSStackView* sensorRow = [NSStackView stackViewWithViews:@[sensorLabel, _sensor, _scanButton]];
    NSStackView* thresholdRow = [NSStackView stackViewWithViews:@[thresholdLabel, _threshold, _thresholdUnitLabel, _unitControl]];
    NSStackView* accessRow = [NSStackView stackViewWithViews:@[_accessStatus, openSettings]];
    for (NSStackView* row in @[sensorRow, thresholdRow, accessRow]) {
        row.orientation = NSUserInterfaceLayoutOrientationHorizontal;
        row.alignment = NSLayoutAttributeCenterY;
        row.spacing = 12;
    }
    NSBox* rule = [[NSBox alloc] initWithFrame:NSZeroRect];
    rule.boxType = NSBoxSeparator;
    NSStackView* content = [NSStackView stackViewWithViews:@[_reading, _monitorStatus, _lastUpdated, rule,
                                                            sensorRow, thresholdRow, _enabled, _loginItem,
                                                            _showMenuBarTemperature, _showDockIcon, _saveButton,
                                                            behavior, accessRow, _feedback]];
    content.orientation = NSUserInterfaceLayoutOrientationVertical;
    content.alignment = NSLayoutAttributeLeading;
    content.spacing = 10;
    content.translatesAutoresizingMaskIntoConstraints = NO;
    NSView* root = _window.contentView;
    [root addSubview:content];
    [NSLayoutConstraint activateConstraints:@[
        [content.leadingAnchor constraintEqualToAnchor:root.leadingAnchor constant:24],
        [content.trailingAnchor constraintEqualToAnchor:root.trailingAnchor constant:-24],
        [content.topAnchor constraintEqualToAnchor:root.topAnchor constant:20],
        [content.bottomAnchor constraintLessThanOrEqualToAnchor:root.bottomAnchor constant:-16],
        [rule.widthAnchor constraintEqualToAnchor:content.widthAnchor],
        [behavior.widthAnchor constraintEqualToAnchor:content.widthAnchor],
        [accessRow.widthAnchor constraintEqualToAnchor:content.widthAnchor],
        [_feedback.widthAnchor constraintEqualToAnchor:content.widthAnchor],
        [_feedback.heightAnchor constraintGreaterThanOrEqualToConstant:17],
    ]];
}

#pragma mark - 服务状态同步

- (void)monitorServiceDidUpdate:(TemperatureMonitorService*)service {
    [_statusItemController monitorServiceDidUpdate:service];
    if (_window) [self refreshUI];
}

- (TemperatureUnit)editingUnit {
    return _unitControl.selectedSegment == 1 ? TemperatureUnit::Fahrenheit : TemperatureUnit::Celsius;
}

- (void)refreshUI {
    const auto settings = _service.currentSettings;
    const TemperatureUnit unit = _controlsDirty ? [self editingUnit] : settings.unit;
    const NSString* symbol = @(temperatureUnitSymbol(unit));

    NSNumber* reading = _service.currentReadingCelsius;
    if (reading) {
        _reading.stringValue = [NSString stringWithFormat:@"%@ %@", formatDisplayValue(reading.doubleValue, unit), symbol];
    } else {
        _reading.stringValue = [NSString stringWithFormat:@"— %@", symbol];
    }

    if (_service.scanInProgress) {
        _monitorStatus.stringValue = @"正在扫描本机温度传感器…";
    } else if (!settings.enabled || !settings.sensor) {
        _monitorStatus.stringValue = @"监控已关闭。启用后，关闭窗口不会停止监控，可从菜单栏随时查看。";
    } else if (!reading) {
        _monitorStatus.stringValue = [NSString stringWithFormat:@"%@ 当前不可读取。可重新扫描或选择其他传感器。",
                                      sensorTitleForKey(*settings.sensor)];
    } else {
        _monitorStatus.stringValue = [NSString stringWithFormat:@"监控 %@，提醒阈值 %@ %@",
                                      sensorTitleForKey(*settings.sensor),
                                      formatDisplayValue(settings.thresholdCelsius, unit), symbol];
    }

    if (_service.lastReadingAt) {
        NSDateFormatter* formatter = [[NSDateFormatter alloc] init];
        formatter.dateFormat = @"HH:mm:ss";
        _lastUpdated.stringValue = [NSString stringWithFormat:@"上次读取：%@", [formatter stringFromDate:_service.lastReadingAt]];
    } else {
        _lastUpdated.stringValue = @"尚未读取到温度。";
    }

    [self populateSensorsIfNeeded];
    _scanButton.enabled = !_service.scanInProgress;
    _accessStatus.stringValue = accessLabel(_service.notificationAccess);
    // 本地输入错误（如阈值非法）在成功应用前优先显示，不被周期采样反馈冲掉。
    _feedback.stringValue = _feedbackOverride ?: (_service.feedbackMessage ?: @"");

    // 菜单栏即时开关的字段：用户未在窗口内改过时跟随服务同步，避免窗口应用时以过期勾选覆盖。
    if (!_loginEdited) {
        _loginItem.state = settings.launchAtLogin ? NSControlStateValueOn : NSControlStateValueOff;
    }
    if (!_showTempEdited) {
        _showMenuBarTemperature.state = settings.showMenuBarTemperature ? NSControlStateValueOn : NSControlStateValueOff;
    }
    if (!_dockEdited) {
        _showDockIcon.state = settings.showDockIcon ? NSControlStateValueOn : NSControlStateValueOff;
    }
    if (_controlsDirty) return;
    // 用户未在修改表单时，其余控件跟随服务状态（菜单栏开关、通知结果等）。
    _enabled.state = settings.enabled ? NSControlStateValueOn : NSControlStateValueOff;
    _unitControl.selectedSegment = settings.unit == TemperatureUnit::Fahrenheit ? 1 : 0;
    _thresholdUnitLabel.stringValue = @(temperatureUnitSymbol(settings.unit));
    _threshold.accessibilityLabel = settings.unit == TemperatureUnit::Fahrenheit ? @"提醒阈值（华氏度）" : @"提醒阈值（摄氏度）";
    _threshold.stringValue = [_numberFormat stringFromNumber:@(celsiusToDisplay(settings.thresholdCelsius, settings.unit))];
}

- (void)populateSensorsIfNeeded {
    NSArray<NSNumber*>* keys = _service.sensors;
    const BOOL unchanged = [_populatedSensors isEqualToArray:keys];
    if (unchanged && _sensor.numberOfItems > 0) return;
    _populatedSensors = [keys copy];

    NSNumber* currentSelection = _sensor.selectedItem.representedObject;
    const auto settings = _service.currentSettings;
    NSNumber* wanted = currentSelection ?: (settings.sensor ? @(*settings.sensor) : nil);

    [_sensor removeAllItems];
    [_sensor addItemWithTitle:@"请选择传感器"];
    NSInteger index = 0;
    for (NSNumber* key in keys) {
        [_sensor addItemWithTitle:sensorTitleForKey(key.unsignedIntValue)];
        _sensor.lastItem.representedObject = key;
        if (wanted && key.unsignedIntValue == wanted.unsignedIntValue) index = _sensor.numberOfItems - 1;
    }
    if (wanted && index == 0) {
        NSString* title = [sensorTitleForKey(wanted.unsignedIntValue) stringByAppendingString:@"（当前不可读取）"];
        [_sensor addItemWithTitle:title];
        _sensor.lastItem.representedObject = wanted;
        index = _sensor.numberOfItems - 1;
    }
    [_sensor selectItemAtIndex:index];
}

#pragma mark - 表单操作

- (void)controlsChanged:(id)sender {
    if (sender == _loginItem) {
        _loginEdited = YES;
    } else if (sender == _showMenuBarTemperature) {
        _showTempEdited = YES;
    } else if (sender == _showDockIcon) {
        _dockEdited = YES;
    } else {
        _controlsDirty = YES;
    }
}

// 阈值文本框每次输入都标记为未保存编辑，周期刷新不得把输入静默还原为已保存值。
- (void)controlTextDidChange:(NSNotification*)notification {
    if (notification.object == _threshold) {
        _controlsDirty = YES;
        _feedbackOverride = nil;
    }
}

- (void)unitChanged:(id)sender {
    (void)sender;
    _controlsDirty = YES;
    // 输入框当前显示的单位以标签为准（用户可能未应用就反复切换）。
    const TemperatureUnit oldUnit = [_thresholdUnitLabel.stringValue isEqualToString:@"°F"]
                                        ? TemperatureUnit::Fahrenheit
                                        : TemperatureUnit::Celsius;
    const TemperatureUnit newUnit = [self editingUnit];
    _thresholdUnitLabel.stringValue = @(temperatureUnitSymbol(newUnit));
    _threshold.accessibilityLabel = newUnit == TemperatureUnit::Fahrenheit ? @"提醒阈值（华氏度）" : @"提醒阈值（摄氏度）";
    if (newUnit == oldUnit) return;
    // 将输入框当前数值按旧单位换算到新单位显示。
    NSString* input = [_threshold.stringValue stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    NSScanner* scanner = [NSScanner scannerWithString:input];
    scanner.locale = NSLocale.currentLocale;
    double value = 0;
    if ([scanner scanDouble:&value] && scanner.isAtEnd) {
        const double celsius = displayToCelsius(value, oldUnit);
        _threshold.stringValue = [_numberFormat stringFromNumber:@(celsiusToDisplay(celsius, newUnit))];
    }
}

- (void)scanSensors:(id)sender {
    (void)sender;
    _feedback.stringValue = @"正在查找本机传感器…";
    [_service scanSensors];
}

- (void)saveSettings:(id)sender {
    (void)sender;
    [_window makeFirstResponder:nil];
    const TemperatureUnit unit = [self editingUnit];
    NSString* input = [_threshold.stringValue stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    NSScanner* scanner = [NSScanner scannerWithString:input];
    scanner.locale = NSLocale.currentLocale;
    double displayValue = 0;
    if (![scanner scanDouble:&displayValue] || !scanner.isAtEnd) {
        _controlsDirty = YES;
        _feedbackOverride = @"请输入有效的提醒阈值。";
        _feedback.stringValue = _feedbackOverride;
        return;
    }
    double thresholdCelsius = displayToCelsius(displayValue, unit);
    if (!(thresholdCelsius >= minimumThreshold && thresholdCelsius <= maximumThreshold)) {
        _controlsDirty = YES;
        _feedbackOverride = @"阈值需在 10 至 150 °C（50 至 302 °F）之间。";
        _feedback.stringValue = _feedbackOverride;
        return;
    }
    // 单位文本往返（如 11.0 °C→51.8 °F→10.999…°C）的浮点尾差吸附回已保存值，避免误判变更重新布防。
    {
        const auto saved = _service.currentSettings;
        if (std::fabs(thresholdCelsius - saved.thresholdCelsius) < 0.01) {
            thresholdCelsius = saved.thresholdCelsius;
        }
    }
    NSNumber* sensor = _sensor.selectedItem.representedObject;
    const bool enabled = _enabled.state == NSControlStateValueOn;
    MonitorSettings next = _service.currentSettings;
    next.sensor = sensor ? std::optional<std::uint32_t>{sensor.unsignedIntValue} : std::nullopt;
    next.thresholdCelsius = thresholdCelsius;
    next.enabled = enabled;
    next.launchAtLogin = _loginItem.state == NSControlStateValueOn;
    next.showMenuBarTemperature = _showMenuBarTemperature.state == NSControlStateValueOn;
    next.showDockIcon = _showDockIcon.state == NSControlStateValueOn;
    next.unit = unit;
    if (![_service applySettings:next]) {
        _controlsDirty = YES;
        _feedbackOverride = nil;
        [self refreshUI];
        return;
    }
    _controlsDirty = NO;
    _loginEdited = NO;
    _showTempEdited = NO;
    _dockEdited = NO;
    _feedbackOverride = nil;
    [self refreshUI];
}

@end

id<NSApplicationDelegate> makeTemperatureMonitorApp(NSUserDefaults* defaults) {
    return [[TemperatureMonitorApp alloc] initWithDefaults:defaults];
}
