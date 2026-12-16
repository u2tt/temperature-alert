#include "TemperatureAlertState.hpp"

#include <cmath>

namespace {
constexpr double kHysteresisCelsius = 5.0;
constexpr double kRetrySeconds = 30.0;
}

TemperatureAlertState::TemperatureAlertState(AlertConfig config) : config_(config) {}

TriggerDecision TemperatureAlertState::process(uint32_t sensorId, double temperatureCelsius) {
    if (sensorId != config_.selectedSensorId) {
        return TriggerDecision::Ignored;
    }

    if (!config_.enabled || !std::isfinite(temperatureCelsius)) {
        hot_ = false;
        return TriggerDecision::NoTrigger;
    }

    hot_ = temperatureCelsius >= config_.thresholdCelsius;
    if (armed_ && hot_) {
        armed_ = false;
        return TriggerDecision::Triggered;
    }

    if (!armed_ && temperatureCelsius <= config_.thresholdCelsius - kHysteresisCelsius) {
        rearm();
        return TriggerDecision::Rearmed;
    }

    return TriggerDecision::NoTrigger;
}

void TemperatureAlertState::updateConfig(AlertConfig config) {
    if (config.enabled != config_.enabled ||
        config.selectedSensorId != config_.selectedSensorId ||
        config.thresholdCelsius != config_.thresholdCelsius) {
        rearm();
    }
    config_ = config;
}

std::optional<std::uint64_t> TemperatureAlertState::beginNotificationAttempt(double uptimeSeconds) {
    if (!hot_ || submitted_ || inFlight_ || uptimeSeconds < nextAttemptAt_) return std::nullopt;
    nextAttemptAt_ = uptimeSeconds + kRetrySeconds;
    inFlight_ = ++lastAttempt_;
    return inFlight_;
}

bool TemperatureAlertState::isNotificationAttemptActive(std::uint64_t attempt) const {
    return inFlight_ == attempt;
}

void TemperatureAlertState::finishNotificationAttempt(std::uint64_t attempt, bool submitted) {
    if (!isNotificationAttemptActive(attempt)) return;
    submitted_ = submitted;
    inFlight_.reset();
}

void TemperatureAlertState::rearm() {
    armed_ = true;
    hot_ = false;
    submitted_ = false;
    nextAttemptAt_ = 0;
    inFlight_.reset();
}
