#include "SensorTemperature.hpp"
#include "SensorNames.hpp"

#include <array>
#include <cmath>
#include <cstdlib>
#include <iostream>
#include <optional>

namespace {
using namespace temperature_alert;

void expect(bool condition, const char* message) {
    if (!condition) {
        std::cerr << "FAIL: " << message << '\n';
        std::exit(EXIT_FAILURE);
    }
}

bool near(std::optional<double> reading, double expected) {
    return reading && std::abs(*reading - expected) < 0.001;
}
}

int main() {
    expect(parseTemperatureKey("Tp01") == 0x54703031, "stable four-byte key");
    expect(sensorKeyText(0x54433050) == "TC0P", "key round-trips with case");
    expect(!parseTemperatureKey("F0Ac"), "reject non-temperature key");
    expect(!parseTemperatureKey("TC0"), "reject incomplete key");
    expect(!parseTemperatureKey("TC0P1"), "reject oversized key");
    expect(!parseTemperatureKey("TC0\n"), "reject control bytes");

    const std::array<std::uint8_t, 2> fixed = {0x55, 0x80};
    expect(near(decodeTemperature(fourCC("sp78"), fixed.data(), fixed.size()), 85.5),
           "decode fixed-point Celsius without truncating the fraction");
    const std::array<std::uint8_t, 4> floating = {0x00, 0x00, 0x39, 0x42};
    expect(near(decodeTemperature(fourCC("flt "), floating.data(), floating.size()), 46.25),
           "decode Apple Silicon float payload");
    expect(!decodeTemperature(fourCC("flt "), floating.data(), 3), "reject short float");
    expect(!decodeTemperature(fourCC("fpe2"), fixed.data(), fixed.size()), "reject RPM encoding");
    expect(!decodeTemperature(fourCC("sp78"), nullptr, 2), "ignore missing bytes");

    const std::array<std::uint8_t, 2> zero = {0, 0};
    const std::array<std::uint8_t, 2> negative = {0xff, 0x80};
    const std::array<std::uint8_t, 4> huge = {0x00, 0x00, 0x7a, 0x43};
    const std::array<std::uint8_t, 4> nan = {0x00, 0x00, 0xc0, 0x7f};
    expect(!decodeTemperature(fourCC("sp78"), zero.data(), zero.size()), "reject zero sentinel");
    expect(!decodeTemperature(fourCC("sp78"), negative.data(), negative.size()), "reject negative sentinel");
    expect(!decodeTemperature(fourCC("flt "), huge.data(), huge.size()), "reject implausible reading");
    expect(!decodeTemperature(fourCC("flt "), nan.data(), nan.size()), "reject NaN");

    expect(sensorDisplayNameForModel(fourCC("Tp01"), "MacBookPro18,1") ==
               "CPU 性能核心 1",
           "use the Chinese CPU label");
    expect(sensorDisplayNameForModel(fourCC("Tp09"), "MacBookPro18,1") ==
               "CPU 能效核心 1",
           "use the Chinese efficiency-core label");
    expect(sensorDisplayNameForModel(fourCC("Tg05"), "MacBookPro18,1") ==
               "GPU 集群 1",
           "use the Chinese GPU label");
    expect(sensorDisplayNameForModel(fourCC("Tm00"), "MacBookPro18,1") ==
               "内存组 1",
           "use the Chinese memory label");
    expect(sensorDisplayNameForModel(fourCC("Ts0P"), "MacBookPro18,1") ==
               "触控板",
           "use the Chinese trackpad label");
    expect(sensorDisplayNameForModel(fourCC("TPMP"), "MacBookPro18,1") ==
               "电源附近",
           "use the Chinese power label");
    expect(sensorIsSupportedForModel(fourCC("Tp01"), "MacBookPro18,1"),
           "keep a named sensor in the list");
    expect(!sensorIsSupportedForModel(fourCC("TC10"), "MacBookPro18,1"),
           "hide an unknown raw SMC key instead of showing a junk entry");
    expect(sensorDisplayNameForModel(fourCC("TAOL"), "MacBookPro18,1") ==
               "温度传感器",
           "unknown key has an explicit fallback");
    std::cout << "PASS: original model-specific readable sensor names\n";
    std::cout << "PASS: key identity, encodings, and invalid sensor data\n";
}
