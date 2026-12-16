#import <AppKit/AppKit.h>
#import "TemperatureMonitorApp.hpp"

#include "MonitorSettings.hpp"
#include "SensorTemperature.hpp"
#include "SensorNames.hpp"
#include "SmcTemperatureReader.hpp"
#include <cstdlib>
#include <iostream>

using namespace temperature_alert;

namespace {
NSView* findView(NSView* root, BOOL (^matches)(NSView*)) {
    if (matches(root)) return root;
    for (NSView* view in root.subviews) {
        if (NSView* found = findView(view, matches)) return found;
    }
    return nil;
}

bool waitFor(BOOL (^condition)(void)) {
    const auto deadline = NSProcessInfo.processInfo.systemUptime + 10;
    while (!condition()) {
        if (NSProcessInfo.processInfo.systemUptime >= deadline) return false;
        [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
    }
    return true;
}

int testControls(NSUserDefaults* defaults, NSString* imagePath) {
    SmcTemperatureReader reader;
    const auto sensors = reader.discoverNamedForModel("MacBookPro18,1");
    if (sensors.size() < 2) {
        std::cerr << "GUI smoke test needs at least two readable temperature sensors\n";
        return EXIT_FAILURE;
    }
    if (!saveMonitorSettings(defaults, {sensors.front(), 150, true})) return EXIT_FAILURE;
    NSApplication* app = NSApplication.sharedApplication;
    id<NSApplicationDelegate> delegate __attribute__((objc_precise_lifetime)) = makeTemperatureMonitorApp(defaults);
    app.delegate = delegate;
    [app setActivationPolicy:NSApplicationActivationPolicyRegular];
    // 手动完成图形测试的初始化，无需把应用的主循环交给测试进程。
    [delegate applicationDidFinishLaunching:[NSNotification notificationWithName:NSApplicationDidFinishLaunchingNotification object:app]];

    NSWindow* window = nil;
    for (NSWindow* candidate in app.windows) {
        if ([candidate.title isEqualToString:@"高温提醒"]) {
            window = candidate;
            break;
        }
    }
    NSView* root = window.contentView;
    NSPopUpButton* sensor = (NSPopUpButton*)findView(root, ^BOOL(NSView* view) {
        return [view isKindOfClass:NSPopUpButton.class] && [view.accessibilityLabel isEqualToString:@"温度传感器"];
    });
    NSTextField* reading = (NSTextField*)findView(root, ^BOOL(NSView* view) {
        return [view isKindOfClass:NSTextField.class] && [view.accessibilityLabel isEqualToString:@"当前温度"];
    });
    NSTextField* threshold = (NSTextField*)findView(root, ^BOOL(NSView* view) {
        return [view isKindOfClass:NSTextField.class] && [view.accessibilityLabel isEqualToString:@"提醒阈值（摄氏度）"];
    });
    NSButton* checkbox = (NSButton*)findView(root, ^BOOL(NSView* view) {
        return [view isKindOfClass:NSButton.class] && [((NSButton*)view).title isEqualToString:@"启用高温通知"];
    });
    NSButton* apply = (NSButton*)findView(root, ^BOOL(NSView* view) {
        return [view isKindOfClass:NSButton.class] && [((NSButton*)view).title isEqualToString:@"应用设置"];
    });
    NSButton* loginCheckbox = (NSButton*)findView(root, ^BOOL(NSView* view) {
        return [view isKindOfClass:NSButton.class] && [((NSButton*)view).title isEqualToString:@"开机时自动启动"];
    });
    NSButton* showTempCheckbox = (NSButton*)findView(root, ^BOOL(NSView* view) {
        return [view isKindOfClass:NSButton.class] && [((NSButton*)view).title isEqualToString:@"菜单栏显示温度"];
    });
    NSButton* dockCheckbox = (NSButton*)findView(root, ^BOOL(NSView* view) {
        return [view isKindOfClass:NSButton.class] && [((NSButton*)view).title isEqualToString:@"在程序坞显示图标"];
    });
    NSSegmentedControl* unitControl = (NSSegmentedControl*)findView(root, ^BOOL(NSView* view) {
        return [view isKindOfClass:NSSegmentedControl.class] && [view.accessibilityLabel isEqualToString:@"温度单位"];
    });
    if (!root || !window.isVisible || !sensor || !reading || !threshold || !checkbox || !apply ||
        !loginCheckbox || !showTempCheckbox || !dockCheckbox || !unitControl) {
        std::cerr << "Missing visible window/controls: " << bool(window.isVisible) << '/' << bool(sensor)
                  << bool(reading) << bool(threshold) << bool(checkbox) << bool(apply)
                  << '/' << bool(loginCheckbox) << bool(showTempCheckbox) << bool(dockCheckbox)
                  << bool(unitControl) << '\n';
        return EXIT_FAILURE;
    }
    // 默认不驻留程序坞：启动后激活策略应为 Accessory，且程序坞复选框默认未勾选。
    if (app.activationPolicy != NSApplicationActivationPolicyAccessory || dockCheckbox.state == NSControlStateValueOn) {
        std::cerr << "Dock icon should be hidden by default; policy=" << app.activationPolicy
                  << ", checkbox=" << dockCheckbox.state << '\n';
        return EXIT_FAILURE;
    }
    std::cout << "PASS: dock icon hidden by default (Accessory)\n";
    id<TemperatureMonitorAppProbe> probe = (id<TemperatureMonitorAppProbe>)delegate;
    if (![probe hasStatusItem]) {
        std::cerr << "Menu bar status item was not created\n";
        return EXIT_FAILURE;
    }
    std::cout << "PASS: menu bar status item and complete-app controls present\n";
    if (!waitFor(^BOOL{ return sensor.numberOfItems > 2 && ![reading.stringValue isEqualToString:@"— °C"]; })) {
        std::cerr << "AppKit window did not display real sensor data; menu entries=" << sensor.numberOfItems
                  << ", reading=" << reading.stringValue.UTF8String << '\n';
        return EXIT_FAILURE;
    }
    NSNumber* selected = sensor.selectedItem.representedObject;
    if (!selected || selected.unsignedIntValue != sensors.front()) {
        std::cerr << "AppKit controls did not restore the saved selection\n";
        return EXIT_FAILURE;
    }
    for (NSMenuItem* item in sensor.itemArray) {
        NSNumber* key = item.representedObject;
        if (!key) continue;
        const auto readable = sensorDisplayName(key.unsignedIntValue);
        NSString* title = [NSString stringWithUTF8String:readable.c_str()];
        if ([item.title isEqualToString:title]) {
            continue;
        }
        std::cerr << "Menu item has wrong localized label\n";
        return EXIT_FAILURE;
    }
    std::cout << "PASS: window showed real readings and readable sensor titles with stable keys\n";

    // 菜单栏状态项：有读数时标题含温度数字；登录项状态可查询且在已定义范围内。
    if (!waitFor(^BOOL {
            NSString* title = [probe statusItemTitle];
            return title.length > 0 && [title containsString:@"°"];
        })) {
        std::cerr << "Status item title did not show a temperature, title="
                  << ([probe statusItemTitle] ?: @"<nil>").UTF8String << '\n';
        return EXIT_FAILURE;
    }
    const NSInteger loginStatusValue = [probe loginItemStatus];
    if (loginStatusValue < 0 || loginStatusValue > 3) {
        std::cerr << "Login item status out of defined range: " << loginStatusValue << '\n';
        return EXIT_FAILURE;
    }
    std::cout << "PASS: status item shows temperature and login item status is queryable\n";

    // 关闭「菜单栏显示温度」并应用：状态项标题必须变为空。
    [showTempCheckbox performClick:nil];
    [apply performClick:nil];
    if (loadMonitorSettings(defaults).showMenuBarTemperature) {
        std::cerr << "Apply did not save showMenuBarTemperature=NO\n";
        return EXIT_FAILURE;
    }
    if (!waitFor(^BOOL{ return [probe statusItemTitle].length == 0; })) {
        std::cerr << "Status item title did not clear after disabling menu-bar temperature\n";
        return EXIT_FAILURE;
    }
    [showTempCheckbox performClick:nil];
    [apply performClick:nil];
    std::cout << "PASS: menu-bar temperature visibility toggle works\n";

    // 登录项路径演练：开→应用→关→应用（恢复测试包自身状态），且不污染其他设置。
    // 注册结果因运行环境而异（成功/待批准/失败回滚均合法），这里只断言核心设置不被改动。
    [loginCheckbox performClick:nil];
    [apply performClick:nil];
    [loginCheckbox performClick:nil];
    [apply performClick:nil];
    const auto afterLoginToggle = loadMonitorSettings(defaults);
    if (afterLoginToggle.sensor != sensors.front() || afterLoginToggle.thresholdCelsius != 150 ||
        !afterLoginToggle.enabled) {
        std::cerr << "Login-item toggle path corrupted core settings\n";
        return EXIT_FAILURE;
    }
    std::cout << "PASS: login-item toggle path preserves core settings\n";

    // 程序坞图标开关：勾选并应用后策略变 Regular 且设置保存；再关回 Accessory。
    [dockCheckbox performClick:nil];
    [apply performClick:nil];
    if (!loadMonitorSettings(defaults).showDockIcon ||
        app.activationPolicy != NSApplicationActivationPolicyRegular) {
        std::cerr << "Enabling dock icon did not take effect\n";
        return EXIT_FAILURE;
    }
    [dockCheckbox performClick:nil];
    [apply performClick:nil];
    if (loadMonitorSettings(defaults).showDockIcon ||
        app.activationPolicy != NSApplicationActivationPolicyAccessory) {
        std::cerr << "Disabling dock icon did not take effect\n";
        return EXIT_FAILURE;
    }
    std::cout << "PASS: dock icon toggle switches activation policy\n";

    if (imagePath) {
        [root layoutSubtreeIfNeeded];
        NSBitmapImageRep* image = [root bitmapImageRepForCachingDisplayInRect:root.bounds];
        if (!image) return EXIT_FAILURE;
        [root cacheDisplayInRect:root.bounds toBitmapImageRep:image];
        if (![[image representationUsingType:NSBitmapImageFileTypePNG properties:@{}]
              writeToFile:imagePath atomically:YES]) return EXIT_FAILURE;
    }

    [sensor selectItemAtIndex:0];
    [apply performClick:nil];
    if (loadMonitorSettings(defaults).sensor != sensors.front()) {
        std::cerr << "Apply accepted an enabled configuration with no sensor\n";
        return EXIT_FAILURE;
    }

    const auto wanted = sensors[1];
    NSInteger wantedIndex = [sensor indexOfItemWithRepresentedObject:@(wanted)];
    if (wantedIndex < 0) {
        std::cerr << "Readable sensor missing from menu\n";
        return EXIT_FAILURE;
    }
    [sensor selectItemAtIndex:wantedIndex];
    checkbox.state = NSControlStateValueOff;
    threshold.stringValue = [NSString localizedStringWithFormat:@"%.1f", 86.5];
    [apply performClick:nil];
    const auto saved = loadMonitorSettings(defaults);
    if (saved.enabled || saved.sensor != wanted || saved.thresholdCelsius != 86.5) {
        std::cerr << "Apply failed to save the selected sensor, threshold and switch\n";
        return EXIT_FAILURE;
    }
    std::cout << "PASS: Apply validates and saves the selected sensor and threshold\n";

    // 单位切换：86.5 °C 应换算显示为 187.7 °F，保存后仍以摄氏度持久化。
    [unitControl setSelectedSegment:1];
    [unitControl sendAction:unitControl.action to:unitControl.target];
    const double shownF = threshold.stringValue.doubleValue;
    if (shownF < 187.6 || shownF > 187.8) {
        std::cerr << "Unit switch did not convert threshold, shown=" << threshold.stringValue.UTF8String << '\n';
        return EXIT_FAILURE;
    }
    threshold.stringValue = @"187.7";
    checkbox.state = NSControlStateValueOff;
    [apply performClick:nil];
    const auto savedF = loadMonitorSettings(defaults);
    if (savedF.unit != TemperatureUnit::Fahrenheit || savedF.thresholdCelsius < 86.4 ||
        savedF.thresholdCelsius > 86.6 || savedF.sensor != wanted) {
        std::cerr << "Fahrenheit threshold did not round-trip as Celsius\n";
        return EXIT_FAILURE;
    }
    std::cout << "PASS: unit switch converts display and persists Celsius\n";
    [window close];
    return EXIT_SUCCESS;
}
}

int main(int argc, const char* argv[]) {
    @autoreleasepool {
        NSString* suite = [@"local.temperaturealert.ui-smoke." stringByAppendingString:NSUUID.UUID.UUIDString];
        NSUserDefaults* defaults = [[NSUserDefaults alloc] initWithSuiteName:suite];
        const int status = testControls(defaults, argc > 1 ? [NSString stringWithUTF8String:argv[1]] : nil);
        [defaults removePersistentDomainForName:suite];
        return status;
    }
}
