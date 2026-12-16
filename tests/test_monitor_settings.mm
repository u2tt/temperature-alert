#import "MonitorSettings.hpp"

#include "SensorTemperature.hpp"
#include <cstdlib>
#include <iostream>
#include <limits>
#include <string>

using namespace temperature_alert;

namespace {
constexpr auto cpu = fourCC("Tp01");
NSString* const settingsKey = @"TemperatureAlertConfiguration";

void expect(bool condition, const char* message) {
    if (!condition) {
        std::cerr << "FAIL: " << message << '\n';
        std::exit(EXIT_FAILURE);
    }
}
}

int main() {
    @autoreleasepool {
        NSString* suite = [@"local.temperaturealert.test." stringByAppendingString:NSUUID.UUID.UUIDString];
        NSUserDefaults* prefs = [[NSUserDefaults alloc] initWithSuiteName:suite];
        expect(prefs != nil, "isolated preferences available");
        const auto defaults = loadMonitorSettings(prefs);
        expect(!defaults.enabled && !defaults.sensor && defaults.thresholdCelsius == 85.0,
               "first launch does not select or monitor a sensor");

        expect(saveMonitorSettings(prefs, {cpu, 83.5, true}), "save a valid setting");
        NSUserDefaults* separateReader = [[NSUserDefaults alloc] initWithSuiteName:suite];
        const auto saved = loadMonitorSettings(separateReader);
        expect(saved.sensor == cpu && saved.thresholdCelsius == 83.5 && saved.enabled,
               "round-trip the stable key, fractional Celsius threshold and switch");
        expect(!saveMonitorSettings(prefs, {std::nullopt, 85, true}),
               "cannot enable monitoring without choosing a sensor");
        expect(!saveMonitorSettings(prefs, {fourCC("F0Ac"), 85, true}),
               "reject non-temperature key on save");
        expect(!saveMonitorSettings(prefs, {cpu, std::numeric_limits<double>::infinity(), false}),
               "reject infinite thresholds even when disabled");
        expect(loadMonitorSettings(prefs).sensor == cpu, "bad input does not overwrite saved settings");

        for (NSDictionary* corrupt in @[
            @{@"sensor": @"Tp01", @"thresholdCelsius": @"85", @"enabled": @YES},
            @{@"sensor": @"Tp01", @"thresholdCelsius": @YES, @"enabled": @YES},
            @{@"sensor": @"Tp01", @"thresholdCelsius": @800, @"enabled": @YES},
            @{@"sensor": @"Tp01", @"thresholdCelsius": @85, @"enabled": @1},
            @{@"sensor": @"F0Ac", @"thresholdCelsius": @85, @"enabled": @YES},
            @{@"thresholdCelsius": @85, @"enabled": @YES},
        ]) {
            [prefs setObject:corrupt forKey:settingsKey];
            const auto invalid = loadMonitorSettings(prefs);
            expect(!invalid.enabled && !invalid.sensor, "corrupt preferences do not monitor a fallback sensor");
        }
        expect(saveMonitorSettings(prefs, {std::nullopt, 90, false}), "save disabled with no selected sensor");
        expect(!loadMonitorSettings(separateReader).enabled, "restore disabled setting");

        // schema v2：往返登录项、菜单栏温度与显示单位。
        MonitorSettings v2;
        v2.sensor = cpu;
        v2.thresholdCelsius = 83.5;
        v2.enabled = true;
        v2.launchAtLogin = true;
        v2.showMenuBarTemperature = false;
        v2.showDockIcon = true;
        v2.unit = TemperatureUnit::Fahrenheit;
        expect(saveMonitorSettings(prefs, v2), "save schema v2 settings");
        const auto roundTrip2 = loadMonitorSettings(prefs);
        expect(roundTrip2.launchAtLogin && !roundTrip2.showMenuBarTemperature && roundTrip2.showDockIcon &&
                   roundTrip2.unit == TemperatureUnit::Fahrenheit && roundTrip2.enabled &&
                   roundTrip2.sensor == cpu && roundTrip2.thresholdCelsius == 83.5,
               "schema v2 fields round-trip");

        // 旧 v1 配置（无 schemaVersion）应平滑加载并补默认值。
        [prefs setObject:@{@"sensor": @"Tp01", @"thresholdCelsius": @88.0, @"enabled": @YES}
                  forKey:settingsKey];
        const auto legacy = loadMonitorSettings(prefs);
        expect(legacy.enabled && legacy.sensor == cpu && legacy.thresholdCelsius == 88.0 &&
                   !legacy.launchAtLogin && legacy.showMenuBarTemperature && !legacy.showDockIcon &&
                   legacy.unit == TemperatureUnit::Celsius,
               "legacy v1 settings load with v2 defaults");

        // v2 单个可选字段类型错误/未知取值：核心字段挽救（传感器、阈值、启用不丢失），
        // 坏字段本身回退默认值；未知 schema 版本同理按核心字段挽救处理。
        for (NSDictionary* corrupt in @[
            @{@"sensor": @"Tp01", @"thresholdCelsius": @85.0, @"enabled": @YES, @"schemaVersion": @2, @"launchAtLogin": @1},
            @{@"sensor": @"Tp01", @"thresholdCelsius": @85.0, @"enabled": @YES, @"schemaVersion": @2, @"showMenuBarTemperature": @1},
            @{@"sensor": @"Tp01", @"thresholdCelsius": @85.0, @"enabled": @YES, @"schemaVersion": @2, @"unit": @"kelvin"},
            @{@"sensor": @"Tp01", @"thresholdCelsius": @85.0, @"enabled": @YES, @"schemaVersion": @2, @"unit": @1},
            @{@"sensor": @"Tp01", @"thresholdCelsius": @85.0, @"enabled": @YES, @"schemaVersion": @99},
            @{@"sensor": @"Tp01", @"thresholdCelsius": @85.0, @"enabled": @YES, @"schemaVersion": @"2"},
            @{@"sensor": @"Tp01", @"thresholdCelsius": @85.0, @"enabled": @YES, @"schemaVersion": @2.9},
        ]) {
            [prefs setObject:corrupt forKey:settingsKey];
            const auto salvaged = loadMonitorSettings(prefs);
            expect(salvaged.enabled && salvaged.sensor == cpu && salvaged.thresholdCelsius == 85.0,
                   "corrupt optional v2 fields salvage core settings");
            expect(!salvaged.launchAtLogin && salvaged.showMenuBarTemperature &&
                       salvaged.unit == TemperatureUnit::Celsius,
                   "corrupt optional v2 fields use safe defaults");
        }

        // 核心字段损坏时监控不启用，但仍挽救登录项期望，避免启动对账误注销已注册登录项。
        [prefs setObject:@{@"sensor": @"Tp01", @"thresholdCelsius": @"85", @"enabled": @YES,
                            @"schemaVersion": @2, @"launchAtLogin": @YES}
                  forKey:settingsKey];
        const auto coreBad = loadMonitorSettings(prefs);
        expect(!coreBad.enabled && !coreBad.sensor && coreBad.launchAtLogin,
               "corrupt core falls back disabled but salvages launchAtLogin");

        // 顶层不是字典时回退默认设置。
        [prefs setObject:@"junk" forKey:settingsKey];
        const auto junk = loadMonitorSettings(prefs);
        expect(!junk.enabled && !junk.sensor, "non-dictionary preferences fall back to defaults");

        expect(celsiusToDisplay(100.0, TemperatureUnit::Celsius) == 100.0, "celsius passthrough");
        expect(celsiusToDisplay(100.0, TemperatureUnit::Fahrenheit) == 212.0, "celsius to fahrenheit");
        expect(displayToCelsius(212.0, TemperatureUnit::Fahrenheit) == 100.0, "fahrenheit to celsius");
        expect(std::string(temperatureUnitSymbol(TemperatureUnit::Celsius)) == "°C", "celsius symbol");
        expect(std::string(temperatureUnitSymbol(TemperatureUnit::Fahrenheit)) == "°F", "fahrenheit symbol");
        [prefs removePersistentDomainForName:suite];
    }
    std::cout << "PASS: isolated configuration, stable identity and corrupt preferences\n";
}
