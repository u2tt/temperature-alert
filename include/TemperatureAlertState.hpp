#pragma once

#include <cstdint>
#include <optional>

struct AlertConfig {
    bool enabled;
    uint32_t selectedSensorId;
    double thresholdCelsius;
};

enum class TriggerDecision {
    Ignored,
    NoTrigger,
    Triggered,
    Rearmed,
};

class TemperatureAlertState {
public:
    explicit TemperatureAlertState(AlertConfig config);
    TriggerDecision process(uint32_t sensorId, double temperatureCelsius);
    void updateConfig(AlertConfig config);

    std::optional<std::uint64_t> beginNotificationAttempt(double uptimeSeconds);
    bool isNotificationAttemptActive(std::uint64_t attempt) const;
    void finishNotificationAttempt(std::uint64_t attempt, bool submitted);

private:
    void rearm();

    AlertConfig config_;
    bool armed_ = true;
    bool hot_ = false;
    bool submitted_ = false;
    double nextAttemptAt_ = 0;
    std::uint64_t lastAttempt_ = 0;
    std::optional<std::uint64_t> inFlight_;
};
