#pragma once

#include <cstddef>
#include <cstdint>
#include <optional>
#include <string>
#include <string_view>

namespace temperature_alert {
constexpr std::uint32_t fourCC(const char (&text)[5]) {
    return (std::uint32_t(static_cast<unsigned char>(text[0])) << 24) |
           (std::uint32_t(static_cast<unsigned char>(text[1])) << 16) |
           (std::uint32_t(static_cast<unsigned char>(text[2])) << 8) |
           std::uint32_t(static_cast<unsigned char>(text[3]));
}

std::optional<std::uint32_t> parseTemperatureKey(std::string_view text);
std::string sensorKeyText(std::uint32_t key);
std::optional<double> decodeTemperature(std::uint32_t type, const std::uint8_t* bytes,
                                        std::size_t size);
}
