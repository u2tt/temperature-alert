#pragma once

#include <cstdint>
#include <optional>
#include <string_view>
#include <vector>

namespace temperature_alert {
class SmcTemperatureReader {
public:
    SmcTemperatureReader() = default;
    ~SmcTemperatureReader();
    SmcTemperatureReader(const SmcTemperatureReader&) = delete;
    SmcTemperatureReader& operator=(const SmcTemperatureReader&) = delete;

    std::vector<std::uint32_t> discover();
    std::optional<double> read(std::uint32_t key);
    std::vector<std::uint32_t> discoverNamedForModel(std::string_view model);
    // 关闭当前连接，下一次读写时重新打开（睡眠唤醒恢复用）。
    void resetConnection();

private:
    bool open();
    void close();
    std::uint32_t connection_ = 0;
};
}
