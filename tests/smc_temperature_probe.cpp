#include "SensorTemperature.hpp"
#include "SensorNames.hpp"
#include "SmcTemperatureReader.hpp"

#include <iostream>
#include <string_view>

int main(int argc, char** argv) {
    using namespace temperature_alert;
    SmcTemperatureReader reader;
    if (argc == 2 && std::string_view(argv[1]) == "--list") {
        const auto keys = reader.discoverNamedForModel(currentHardwareModel());
        if (keys.empty()) {
            std::cerr << "没有发现可读的 SMC 温度传感器。\n";
            return 1;
        }
        for (const auto key : keys) std::cout << sensorKeyText(key) << '\n';
        std::cout << "共 " << keys.size() << " 个可读取的温度键。\n";
        return 0;
    }
    if (argc == 3 && std::string_view(argv[1]) == "--read") {
        const auto key = parseTemperatureKey(argv[2]);
        const auto reading = key ? reader.read(*key) : std::nullopt;
        if (!reading) {
            std::cerr << "温度传感器不可用。\n";
            return 1;
        }
        std::cout << sensorKeyText(*key) << ' ' << *reading << " °C\n";
        return 0;
    }
    std::cerr << "用法：smc-temperature-probe --list | --read <传感器键>\n";
    return 2;
}
