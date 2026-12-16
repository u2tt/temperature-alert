#import "MonitorSettings.hpp"
#import <CoreFoundation/CoreFoundation.h>

#include "SensorTemperature.hpp"
#include <cmath>

namespace temperature_alert {
namespace {
NSString* const settingsKey = @"TemperatureAlertConfiguration";

bool validThreshold(double value) {
    return std::isfinite(value) && value >= minimumThreshold && value <= maximumThreshold;
}

bool isBoolean(id value) {
    return [value isKindOfClass:NSNumber.class] &&
           CFGetTypeID((__bridge CFTypeRef)value) == CFBooleanGetTypeID();
}

// 读取可选的 schema v2 布尔字段：缺失或类型错误时回退默认值（该字段独立挽救，
// 不再连带丢弃传感器/阈值/启用状态等核心配置）。
bool optionalBoolean(NSDictionary* stored, NSString* key, bool fallback) {
    id value = stored[key];
    if (!value || !isBoolean(value)) return fallback;
    return [value boolValue];
}

// 核心字段损坏时仍尽量挽救登录项期望值，避免启动对账误注销已有登录项。
bool salvagedLaunchAtLogin(NSDictionary* stored) {
    return optionalBoolean(stored, @"launchAtLogin", false);
}

MonitorSettings coreFallback(NSDictionary* stored) {
    MonitorSettings result;
    result.launchAtLogin = salvagedLaunchAtLogin(stored);
    return result;
}
}

double celsiusToDisplay(double celsius, TemperatureUnit unit) {
    return unit == TemperatureUnit::Fahrenheit ? celsius * 9.0 / 5.0 + 32.0 : celsius;
}

double displayToCelsius(double displayValue, TemperatureUnit unit) {
    return unit == TemperatureUnit::Fahrenheit ? (displayValue - 32.0) * 5.0 / 9.0 : displayValue;
}

const char* temperatureUnitSymbol(TemperatureUnit unit) {
    return unit == TemperatureUnit::Fahrenheit ? "°F" : "°C";
}

MonitorSettings loadMonitorSettings(NSUserDefaults* defaults) {
    id value = [defaults objectForKey:settingsKey];
    if (![value isKindOfClass:NSDictionary.class]) return {};
    NSDictionary* stored = value;
    id enabled = stored[@"enabled"];
    id threshold = stored[@"thresholdCelsius"];
    if (!isBoolean(enabled) || ![threshold isKindOfClass:NSNumber.class] ||
        isBoolean(threshold) || !validThreshold([threshold doubleValue])) return coreFallback(stored);

    id sensorText = stored[@"sensor"];
    std::optional<std::uint32_t> sensor;
    if (sensorText) {
        if (![sensorText isKindOfClass:NSString.class]) return coreFallback(stored);
        NSData* bytes = [sensorText dataUsingEncoding:NSUTF8StringEncoding];
        if (bytes.length != 4) return coreFallback(stored);
        sensor = parseTemperatureKey({static_cast<const char*>(bytes.bytes), bytes.length});
        if (!sensor) return coreFallback(stored);
    }
    if ([enabled boolValue] && !sensor) return coreFallback(stored);

    MonitorSettings result;
    result.sensor = sensor;
    result.thresholdCelsius = [threshold doubleValue];
    result.enabled = [enabled boolValue];

    // schemaVersion 缺失的旧配置（v1）平滑升级：新字段取默认值。
    // 版本高于当前、类型错误或非整数时不整份丢弃：挽救核心字段，新字段取默认值
    //（降级运行旧版或单个字段写坏时，传感器与阈值设置不丢失）。
    id schemaVersion = stored[@"schemaVersion"];
    const bool recognized =
        schemaVersion && [schemaVersion isKindOfClass:NSNumber.class] && !isBoolean(schemaVersion) &&
        [schemaVersion doubleValue] == static_cast<double>(currentSettingsSchemaVersion);
    if (recognized) {
        result.launchAtLogin = optionalBoolean(stored, @"launchAtLogin", false);
        result.showMenuBarTemperature = optionalBoolean(stored, @"showMenuBarTemperature", true);
        result.showDockIcon = optionalBoolean(stored, @"showDockIcon", false);
        id unit = stored[@"unit"];
        if ([unit isKindOfClass:NSString.class] && [unit isEqualToString:@"fahrenheit"]) {
            result.unit = TemperatureUnit::Fahrenheit;
        } else {
            // 未知单位取值（如未来版本新增）回退摄氏度显示，不丢弃其余设置。
            result.unit = TemperatureUnit::Celsius;
        }
    }
    return result;
}

bool saveMonitorSettings(NSUserDefaults* defaults, const MonitorSettings& settings) {
    if (!defaults || !validThreshold(settings.thresholdCelsius) ||
        (settings.enabled && !settings.sensor)) return false;
    NSMutableDictionary* stored = [@{@"enabled": @(static_cast<BOOL>(settings.enabled)),
                                     @"thresholdCelsius": @(settings.thresholdCelsius),
                                     @"schemaVersion": @(currentSettingsSchemaVersion),
                                     @"launchAtLogin": @(static_cast<BOOL>(settings.launchAtLogin)),
                                     @"showMenuBarTemperature": @(static_cast<BOOL>(settings.showMenuBarTemperature)),
                                     @"showDockIcon": @(static_cast<BOOL>(settings.showDockIcon)),
                                     @"unit": settings.unit == TemperatureUnit::Fahrenheit ? @"fahrenheit" : @"celsius"} mutableCopy];
    if (settings.sensor) {
        const auto name = sensorKeyText(*settings.sensor);
        if (!parseTemperatureKey(name)) return false;
        stored[@"sensor"] = [[NSString alloc] initWithBytes:name.data() length:name.size()
                                                  encoding:NSASCIIStringEncoding];
    }
    [defaults setObject:stored forKey:settingsKey];
    return true;
}
}
