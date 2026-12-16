#include "SmcTemperatureReader.hpp"
#include "SensorNames.hpp"
#include "SensorTemperature.hpp"

#include <IOKit/IOKitLib.h>
#include <algorithm>
#include <array>
#include <cstddef>

namespace temperature_alert {
namespace {
// AppleSMC 用户态只读查询结构。仅使用键索引、元数据和值读取命令。
struct SmcVersion {
    std::uint8_t major, minor, build, reserved;
    std::uint16_t release;
};
struct SmcLimits {
    std::uint16_t version, length;
    std::uint32_t cpu, gpu, memory;
};
struct SmcKeyInfo {
    std::uint32_t size, type;
    std::uint8_t attributes;
};
struct SmcRequest {
    std::uint32_t key;
    SmcVersion version;
    SmcLimits limits;
    SmcKeyInfo info;
    std::uint8_t result, status, command;
    std::uint32_t index;
    std::array<std::uint8_t, 32> bytes;
};
static_assert(sizeof(SmcRequest) == 80 && offsetof(SmcRequest, bytes) == 48);

enum class Query : std::uint8_t { Value = 5, KeyAtIndex = 8, KeyInfo = 9 };
constexpr unsigned callSelector = 2;
constexpr std::uint32_t maxKeys = 65536;

kern_return_t query(io_connect_t connection, Query kind, SmcRequest input, SmcRequest& output) {
    input.command = static_cast<std::uint8_t>(kind);
    output = {};
    auto size = sizeof(output);
    const auto result = IOConnectCallStructMethod(connection, callSelector, &input, sizeof(input),
                                                  &output, &size);
    if (result != KERN_SUCCESS) return result;
    return size == sizeof(output) && output.result == 0 ? KERN_SUCCESS : kIOReturnNotFound;
}

std::optional<SmcRequest> readKey(io_connect_t connection, std::uint32_t key) {
    SmcRequest request{};
    SmcRequest info{};
    request.key = key;
    if (query(connection, Query::KeyInfo, request, info) != KERN_SUCCESS ||
        info.info.size == 0 || info.info.size > request.bytes.size()) return std::nullopt;

    request.info.size = info.info.size;
    SmcRequest result{};
    if (query(connection, Query::Value, request, result) != KERN_SUCCESS) return std::nullopt;
    result.info = info.info;
    return result;
}
}

SmcTemperatureReader::~SmcTemperatureReader() { close(); }

void SmcTemperatureReader::resetConnection() { close(); }

bool SmcTemperatureReader::open() {
    if (connection_) return true;
    auto matching = IOServiceMatching("AppleSMC");
    if (!matching) return false;
    const auto service = IOServiceGetMatchingService(MACH_PORT_NULL, matching);
    if (!service) return false;
    io_connect_t connection = 0;
    const auto result = IOServiceOpen(service, mach_task_self(), 0, &connection);
    IOObjectRelease(service);
    if (result != KERN_SUCCESS || !connection) return false;
    connection_ = connection;
    return true;
}

void SmcTemperatureReader::close() {
    if (connection_) IOServiceClose(connection_);
    connection_ = 0;
}

std::optional<double> SmcTemperatureReader::read(std::uint32_t key) {
    if ((key >> 24) != 'T' || !open()) return std::nullopt;
    const auto result = readKey(connection_, key);
    if (!result) {
        // 睡眠唤醒等情况导致连接失效时，下次采样可重新打开。
        close();
        return std::nullopt;
    }
    return decodeTemperature(result->info.type, result->bytes.data(), result->info.size);
}

std::vector<std::uint32_t> SmcTemperatureReader::discover() {
    std::vector<std::uint32_t> keys;
    if (!open()) return keys;
    const auto count = readKey(connection_, fourCC("#KEY"));
    if (!count || count->info.size != 4) return keys;
    std::uint32_t length = 0;
    for (std::size_t i = 0; i < 4; ++i) length = (length << 8) | count->bytes[i];
    if (length > maxKeys) return keys;
    for (std::uint32_t i = 0; i < length; ++i) {
        SmcRequest input{};
        SmcRequest output{};
        input.index = i;
        if (query(connection_, Query::KeyAtIndex, input, output) != KERN_SUCCESS) continue;
        if (!parseTemperatureKey(sensorKeyText(output.key))) continue;
        const auto raw = readKey(connection_, output.key);
        if (raw && decodeTemperature(raw->info.type, raw->bytes.data(), raw->info.size)) {
            keys.push_back(output.key);
        }
    }
    std::sort(keys.begin(), keys.end());
    keys.erase(std::unique(keys.begin(), keys.end()), keys.end());
    return keys;
}

std::vector<std::uint32_t> SmcTemperatureReader::discoverNamedForModel(std::string_view model) {
    std::vector<std::uint32_t> keys;
    for (const auto key : discover()) {
        if (sensorIsSupportedForModel(key, model)) keys.push_back(key);
    }
    return keys;
}
}
