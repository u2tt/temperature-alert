#pragma once

#include <cstdint>
#include <string>
#include <string_view>

namespace temperature_alert {
std::string currentHardwareModel();
std::string sensorDisplayName(std::uint32_t key);
std::string sensorDisplayNameForModel(std::uint32_t key, std::string_view model);
bool sensorIsSupportedForModel(std::uint32_t key, std::string_view model);
}
