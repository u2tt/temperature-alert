#include "SensorTemperature.hpp"

#include <cmath>
#include <cstring>
#include <limits>

namespace temperature_alert {
std::optional<std::uint32_t> parseTemperatureKey(std::string_view text) {
    if (text.size() != 4 || text.front() != 'T') return std::nullopt;
    std::uint32_t result = 0;
    for (const unsigned char character : text) {
        if (character < ' ' || character > '~') return std::nullopt;
        result = (result << 8) | character;
    }
    return result;
}

std::string sensorKeyText(std::uint32_t key) {
    return {static_cast<char>(key >> 24), static_cast<char>((key >> 16) & 0xff),
            static_cast<char>((key >> 8) & 0xff), static_cast<char>(key & 0xff)};
}

std::optional<double> decodeTemperature(std::uint32_t type, const std::uint8_t* bytes,
                                        std::size_t size) {
    if (!bytes) return std::nullopt;
    double value;
    if (type == fourCC("sp78") && size == 2) {
        const int raw = (int(bytes[0]) << 8) | bytes[1];
        value = (raw >= 0x8000 ? raw - 0x10000 : raw) / 256.0;
    } else if (type == fourCC("flt ") && size == 4) {
        const std::uint32_t bits = std::uint32_t(bytes[0]) | (std::uint32_t(bytes[1]) << 8) |
                                   (std::uint32_t(bytes[2]) << 16) | (std::uint32_t(bytes[3]) << 24);
        float reading;
        static_assert(sizeof(reading) == sizeof(bits) && std::numeric_limits<float>::is_iec559);
        std::memcpy(&reading, &bits, sizeof(reading));
        value = reading;
    } else {
        return std::nullopt;
    }
    // 跳过未接入或无效的探头读数，不让它们触发或重新布防。
    if (!std::isfinite(value) || value <= 0 || value > 150) return std::nullopt;
    return value;
}
}
