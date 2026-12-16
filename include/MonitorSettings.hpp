#pragma once

#import <Foundation/Foundation.h>

#include <cstdint>
#include <optional>

namespace temperature_alert {
inline constexpr double minimumThreshold = 10.0;
inline constexpr double maximumThreshold = 150.0;
inline constexpr int currentSettingsSchemaVersion = 2;

enum class TemperatureUnit { Celsius, Fahrenheit };

double celsiusToDisplay(double celsius, TemperatureUnit unit);
double displayToCelsius(double displayValue, TemperatureUnit unit);
const char* temperatureUnitSymbol(TemperatureUnit unit);

struct MonitorSettings {
    std::optional<std::uint32_t> sensor;
    double thresholdCelsius = 85.0;
    bool enabled = false;
    // 以下为 schema v2 新增字段；旧配置缺失时使用这些默认值。
    bool launchAtLogin = false;
    bool showMenuBarTemperature = true;
    TemperatureUnit unit = TemperatureUnit::Celsius;
    // 程序坞图标默认关闭：应用以菜单栏常驻为主，关闭后仅在菜单栏活动，不在程序坞显示图标。
    bool showDockIcon = false;
};

MonitorSettings loadMonitorSettings(NSUserDefaults* defaults);
bool saveMonitorSettings(NSUserDefaults* defaults, const MonitorSettings& settings);
}
