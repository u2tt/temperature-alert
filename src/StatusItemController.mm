#import "StatusItemController.hpp"

#include "SensorNames.hpp"

using namespace temperature_alert;

@implementation StatusItemController {
    NSStatusItem* _statusItem;
    TemperatureMonitorService* _service;
    void (^_openDashboard)(void);
    void (^_openNotifications)(void);
    void (^_showAbout)(void);
    NSMenuItem* _summaryItem;
    NSMenuItem* _toggleItem;
    NSMenuItem* _loginItem;
    NSMenuItem* _showTempItem;
    NSMenuItem* _dockItem;
}

- (instancetype)initWithService:(TemperatureMonitorService*)service
                    openDashboard:(void (^)(void))openDashboard
                 openNotifications:(void (^)(void))openNotifications
                      showAbout:(void (^)(void))showAbout {
    self = [super init];
    if (self) {
        _service = service;
        _openDashboard = [openDashboard copy];
        _openNotifications = [openNotifications copy];
        _showAbout = [showAbout copy];
        _statusItem = [[NSStatusBar systemStatusBar] statusItemWithLength:NSVariableStatusItemLength];
        NSStatusBarButton* button = _statusItem.button;
        button.image = [NSImage imageWithSystemSymbolName:@"thermometer.medium" accessibilityDescription:@"高温提醒"];
        button.imagePosition = NSImageLeft;
        button.toolTip = @"高温提醒";
        _statusItem.menu = [self buildMenu];
        // delegate 由 App 转发（同一服务同时驱动菜单栏与主窗口）。
        [self refresh];
    }
    return self;
}

- (BOOL)hasStatusItem { return _statusItem != nil; }

- (NSString*)statusItemTitle {
    return _statusItem.button.title;
}

- (NSString*)displayTemperatureText {
    const auto settings = _service.currentSettings;
    NSNumber* reading = _service.currentReadingCelsius;
    if (!settings.showMenuBarTemperature) return @"";
    if (!settings.enabled || !settings.sensor) return @"";
    if (!reading) return @"—";
    const double display = celsiusToDisplay(reading.doubleValue, settings.unit);
    return [NSString stringWithFormat:@" %.0f°", display];
}

- (NSString*)statusSummaryText {
    const auto settings = _service.currentSettings;
    if (!settings.enabled || !settings.sensor) return @"状态：未启用监控";
    const auto name = sensorDisplayName(*settings.sensor);
    NSString* sensorName = [NSString stringWithUTF8String:name.c_str()];
    NSNumber* reading = _service.currentReadingCelsius;
    if (!reading) return [NSString stringWithFormat:@"状态：%@ 当前不可读取", sensorName];
    const double display = celsiusToDisplay(reading.doubleValue, settings.unit);
    const double threshold = celsiusToDisplay(settings.thresholdCelsius, settings.unit);
    return [NSString stringWithFormat:@"监控中 · %@ · %.1f %@（阈值 %.0f %@）",
            sensorName, display, @(temperatureUnitSymbol(settings.unit)), threshold,
            @(temperatureUnitSymbol(settings.unit))];
}

- (void)refresh {
    NSStatusBarButton* button = _statusItem.button;
    button.title = [self displayTemperatureText];
    const auto settings = _service.currentSettings;
    if (settings.enabled && settings.sensor) {
        const auto name = sensorDisplayName(*settings.sensor);
        button.toolTip = [NSString stringWithFormat:@"高温提醒：%@", [NSString stringWithUTF8String:name.c_str()]];
    } else {
        button.toolTip = @"高温提醒：未启用监控";
    }
    // 菜单只更新已有条目，避免监控刷新时重建菜单导致已打开的菜单闪烁关闭。
    _summaryItem.title = [self statusSummaryText];
    _toggleItem.title = settings.enabled ? @"停止监控" : @"启用监控";
    // 无传感器且未启用时该项不可点击，避免点了无任何反应的死菜单项（引导在菜单里改为打开主窗口）。
    _toggleItem.enabled = settings.enabled || settings.sensor.has_value();
    _loginItem.state = settings.launchAtLogin ? NSControlStateValueOn : NSControlStateValueOff;
    _showTempItem.state = settings.showMenuBarTemperature ? NSControlStateValueOn : NSControlStateValueOff;
    _dockItem.state = settings.showDockIcon ? NSControlStateValueOn : NSControlStateValueOff;
}

- (NSMenuItem*)menuItemWithTitle:(NSString*)title action:(SEL)action keyEquivalent:(NSString*)key {
    NSMenuItem* item = [[NSMenuItem alloc] initWithTitle:title action:action keyEquivalent:key];
    item.target = self;
    return item;
}

- (NSMenu*)buildMenu {
    const auto settings = _service.currentSettings;
    NSMenu* menu = [[NSMenu alloc] initWithTitle:@"高温提醒"];

    _summaryItem = [menu addItemWithTitle:[self statusSummaryText] action:nil keyEquivalent:@""];
    _summaryItem.enabled = NO;
    [menu addItem:[NSMenuItem separatorItem]];

    [menu addItem:[self menuItemWithTitle:@"打开主窗口" action:@selector(openDashboardClicked:) keyEquivalent:@""]];
    [menu addItem:[self menuItemWithTitle:@"重新扫描传感器" action:@selector(scanClicked:) keyEquivalent:@""]];
    [menu addItem:[NSMenuItem separatorItem]];

    _toggleItem = [self menuItemWithTitle:(settings.enabled ? @"停止监控" : @"启用监控")
                                   action:@selector(toggleMonitoringClicked:) keyEquivalent:@""];
    [menu addItem:_toggleItem];

    _loginItem = [self menuItemWithTitle:@"开机时自动启动" action:@selector(toggleLoginClicked:) keyEquivalent:@""];
    [menu addItem:_loginItem];

    _showTempItem = [self menuItemWithTitle:@"菜单栏显示温度" action:@selector(toggleShowTemperatureClicked:) keyEquivalent:@""];
    [menu addItem:_showTempItem];

    _dockItem = [self menuItemWithTitle:@"在程序坞显示图标" action:@selector(toggleDockClicked:) keyEquivalent:@""];
    [menu addItem:_dockItem];
    [menu addItem:[NSMenuItem separatorItem]];

    [menu addItem:[self menuItemWithTitle:@"打开通知设置" action:@selector(openNotificationsClicked:) keyEquivalent:@""]];
    [menu addItem:[self menuItemWithTitle:@"关于高温提醒" action:@selector(aboutClicked:) keyEquivalent:@""]];
    [menu addItem:[NSMenuItem separatorItem]];
    [menu addItem:[self menuItemWithTitle:@"退出高温提醒" action:@selector(quitClicked:) keyEquivalent:@"q"]];
    return menu;
}

- (void)monitorServiceDidUpdate:(TemperatureMonitorService*)service {
    (void)service;
    [self refresh];
}

- (void)openDashboardClicked:(id)sender { (void)sender; if (_openDashboard) _openDashboard(); }
- (void)scanClicked:(id)sender { (void)sender; [_service scanSensors]; }
- (void)toggleMonitoringClicked:(id)sender {
    (void)sender;
    const auto settings = _service.currentSettings;
    if (!settings.enabled && !settings.sensor) {
        // 尚无已选传感器：打开主窗口引导选择，而不是静默失败。
        if (_openDashboard) _openDashboard();
        return;
    }
    [_service setMonitoringEnabled:!settings.enabled];
}
- (void)toggleLoginClicked:(id)sender {
    (void)sender;
    MonitorSettings next = _service.currentSettings;
    next.launchAtLogin = !next.launchAtLogin;
    [_service applySettings:next];
}
- (void)toggleShowTemperatureClicked:(id)sender {
    (void)sender;
    MonitorSettings next = _service.currentSettings;
    next.showMenuBarTemperature = !next.showMenuBarTemperature;
    [_service applySettings:next];
}
- (void)toggleDockClicked:(id)sender {
    (void)sender;
    MonitorSettings next = _service.currentSettings;
    next.showDockIcon = !next.showDockIcon;
    [_service applySettings:next];
}
- (void)openNotificationsClicked:(id)sender { (void)sender; if (_openNotifications) _openNotifications(); }
- (void)aboutClicked:(id)sender { (void)sender; if (_showAbout) _showAbout(); }
- (void)quitClicked:(id)sender { (void)sender; [NSApp terminate:nil]; }

@end
