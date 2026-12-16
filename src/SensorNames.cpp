#include "SensorNames.hpp"
#include "SensorTemperature.hpp"

#include <sys/sysctl.h>

#include <string>
#include <unordered_map>

namespace temperature_alert {
namespace {
using NameMap = std::unordered_map<std::string, std::string>;

const NameMap& commonNames() {
    static const NameMap names = {
        {"TA0P", "环境温度"},
        {"TB0T", "电池"},
        {"Th1H", "散热片附近"},
        {"TPMP", "电源附近"},
        {"TW0P", "无线模块附近"},
        {"Ts0P", "触控板"},
        {"Ts1P", "触控板执行器"},
        {"TC0D", "CPU 二极管"},
        {"TC0H", "CPU 散热片"},
        {"TC0P", "CPU 附近"},
        {"TCAD", "CPU 封装"},
        {"TG0D", "GPU 二极管"},
        {"TG0H", "GPU 散热片"},
        {"TG0P", "GPU 附近"},
        {"Tm0P", "主板"},
    };
    return names;
}

const NameMap& macBookPro18Names() {
    static const NameMap names = {
        {"Tg05", "GPU 集群 1"}, {"Tg0D", "GPU 集群 2"},
        {"Tg0L", "GPU 集群 3"}, {"Tg0T", "GPU 集群 4"},
        {"Tg0b", "GPU 集群 5"}, {"Tg0j", "GPU 集群 6"},
        {"Tg0r", "GPU 集群 7"}, {"Tg0z", "GPU 集群 8"},
        {"Tp01", "CPU 性能核心 1"}, {"Tp05", "CPU 性能核心 2"},
        {"Tp0D", "CPU 性能核心 3"}, {"Tp0H", "CPU 性能核心 4"},
        {"Tp0L", "CPU 性能核心 5"}, {"Tp0P", "CPU 性能核心 6"},
        {"Tp0X", "CPU 性能核心 7"}, {"Tp0b", "CPU 性能核心 8"},
        {"Tp09", "CPU 能效核心 1"}, {"Tp0T", "CPU 能效核心 2"},
        {"Tp21", "CPU 性能核心 9"}, {"Tp25", "CPU 性能核心 10"},
        {"Tp2D", "CPU 性能核心 11"}, {"Tp2H", "CPU 性能核心 12"},
        {"Tp2L", "CPU 性能核心 13"}, {"Tp2P", "CPU 性能核心 14"},
        {"Tp2X", "CPU 性能核心 15"}, {"Tp2b", "CPU 性能核心 16"},
        {"Tp29", "CPU 能效核心 3"}, {"Tp2T", "CPU 能效核心 4"},
        {"Tm00", "内存组 1"}, {"Tm04", "内存组 2"},
        {"Tm08", "内存组 3"}, {"Tm0C", "内存组 4"},
    };
    return names;
}

const std::string* findName(std::uint32_t key, std::string_view model) {
    static const NameMap empty;
    const auto code = sensorKeyText(key);
    const auto& common = commonNames();
    if (const auto found = common.find(code); found != common.end()) return &found->second;
    const auto& modelNames = (model == "MacBookPro18,1" || model == "MacBookPro18,2" ||
                              model == "MacBookPro18,3" || model == "MacBookPro18,4")
                                 ? macBookPro18Names()
                                 : empty;
    if (const auto found = modelNames.find(code); found != modelNames.end()) return &found->second;
    return nullptr;
}
}

std::string currentHardwareModel() {
    std::size_t size = 0;
    if (sysctlbyname("hw.model", nullptr, &size, nullptr, 0) != 0 || size == 0) return {};
    std::string model(size, '\0');
    if (sysctlbyname("hw.model", model.data(), &size, nullptr, 0) != 0) return {};
    if (!model.empty() && model.back() == '\0') model.pop_back();
    return model;
}

std::string sensorDisplayNameForModel(std::uint32_t key, std::string_view model) {
    const auto code = sensorKeyText(key);
    if (const auto* name = findName(key, model)) return *name;
    return "温度传感器";
}

bool sensorIsSupportedForModel(std::uint32_t key, std::string_view model) {
    return findName(key, model) != nullptr;
}

std::string sensorDisplayName(std::uint32_t key) {
    return sensorDisplayNameForModel(key, currentHardwareModel());
}
}
