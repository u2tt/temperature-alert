#include "TemperatureAlertState.hpp"

#include <cstdlib>
#include <iostream>
#include <limits>

namespace {

struct TestCase {
    const char* name;
    void (*run)();
};

void expectDecision(TriggerDecision actual, TriggerDecision expected, const char* message) {
    if (actual != expected) {
        std::cerr << message << '\n';
        std::exit(EXIT_FAILURE);
    }
}

void ignoresUnselectedSensors() {
    TemperatureAlertState state({true, 1, 85.0});

    expectDecision(state.process(2, 100.0), TriggerDecision::Ignored,
                   "non-selected sensor should be ignored");
    expectDecision(state.process(2, 0.0), TriggerDecision::Ignored,
                   "non-selected sensor should remain ignored");
}

void triggersOnceWhenTemperatureReachesThreshold() {
    TemperatureAlertState state({true, 1, 85.0});

    expectDecision(state.process(1, 84.0), TriggerDecision::NoTrigger,
                   "temperature below threshold should not trigger");
    expectDecision(state.process(1, 85.0), TriggerDecision::Triggered,
                   "temperature at threshold should trigger");
}

void sustainedHighTemperatureDoesNotTriggerAgain() {
    TemperatureAlertState state({true, 1, 85.0});

    expectDecision(state.process(1, 85.0), TriggerDecision::Triggered,
                   "first threshold crossing should trigger");
    expectDecision(state.process(1, 85.0), TriggerDecision::NoTrigger,
                   "repeated threshold sample should not rearm");
    expectDecision(state.process(1, 90.0), TriggerDecision::NoTrigger,
                   "sustained high temperature should not trigger again");
    expectDecision(state.process(1, 92.0), TriggerDecision::NoTrigger,
                   "sustained high temperature should not trigger again");
}

void rearmsAtThresholdMinusFiveCelsius() {
    TemperatureAlertState state({true, 1, 85.0});

    expectDecision(state.process(1, 85.0), TriggerDecision::Triggered,
                   "first threshold crossing should trigger");
    expectDecision(state.process(1, 80.1), TriggerDecision::NoTrigger,
                   "temperature above rearm point should not rearm");
    expectDecision(state.process(1, 80.0), TriggerDecision::Rearmed,
                   "temperature at rearm point should rearm");
}

void triggersAgainAfterRearming() {
    TemperatureAlertState state({true, 1, 85.0});

    expectDecision(state.process(1, 85.0), TriggerDecision::Triggered,
                   "first threshold crossing should trigger");
    expectDecision(state.process(1, 80.0), TriggerDecision::Rearmed,
                   "cooling to rearm point should rearm");
    expectDecision(state.process(1, 85.0), TriggerDecision::Triggered,
                   "crossing threshold after rearming should trigger again");
}

void smallTemperatureOscillationOnlyTriggersOnce() {
    TemperatureAlertState state({true, 1, 85.0});

    expectDecision(state.process(1, 84.9), TriggerDecision::NoTrigger,
                   "temperature below threshold should not trigger");
    expectDecision(state.process(1, 85.1), TriggerDecision::Triggered,
                   "first crossing should trigger");
    expectDecision(state.process(1, 84.9), TriggerDecision::NoTrigger,
                   "small dip should not rearm");
    expectDecision(state.process(1, 85.1), TriggerDecision::NoTrigger,
                   "small oscillation should not trigger again");
}

void configurationChangesResetArmedState() {
    TemperatureAlertState state({true, 1, 85.0});

    expectDecision(state.process(1, 85.0), TriggerDecision::Triggered,
                   "initial threshold crossing should trigger");

    state.updateConfig({true, 2, 85.0});
    expectDecision(state.process(2, 85.0), TriggerDecision::Triggered,
                   "changing selected sensor should reset state");

    state.updateConfig({true, 2, 95.0});
    expectDecision(state.process(2, 95.0), TriggerDecision::Triggered,
                   "changing threshold should reset state");

    state.updateConfig({false, 2, 95.0});
    expectDecision(state.process(2, 100.0), TriggerDecision::NoTrigger,
                   "disabled state should not trigger");

    state.updateConfig({true, 2, 95.0});
    expectDecision(state.process(2, 100.0), TriggerDecision::Triggered,
                   "changing enabled state should reset state");
}

void nonFiniteSamplesDoNotChangeArmedState() {
    constexpr double infinity = std::numeric_limits<double>::infinity();
    constexpr double nan = std::numeric_limits<double>::quiet_NaN();
    constexpr double invalidSamples[] = {infinity, -infinity, nan};

    for (double invalidSample : invalidSamples) {
        TemperatureAlertState state({true, 1, 85.0});

        expectDecision(state.process(1, invalidSample), TriggerDecision::NoTrigger,
                       "non-finite sample should not trigger while armed");
        expectDecision(state.process(1, 90.0), TriggerDecision::Triggered,
                       "first valid sample above threshold should trigger");
        expectDecision(state.process(1, invalidSample), TriggerDecision::NoTrigger,
                       "non-finite sample should not rearm after a trigger");
        expectDecision(state.process(1, 90.0), TriggerDecision::NoTrigger,
                       "non-finite sample should leave the alert disarmed");
        expectDecision(state.process(1, 80.0), TriggerDecision::Rearmed,
                       "valid cooling should still rearm the alert");
    }
}

void failedNotificationCanRetryDuringTheSameHighTemperatureEpisode() {
    TemperatureAlertState state({true, 1, 85.0});
    expectDecision(state.process(1, 85.0), TriggerDecision::Triggered, "enter high-temperature episode");
    const auto first = state.beginNotificationAttempt(10.0);
    if (!first || state.beginNotificationAttempt(11.0)) std::exit(EXIT_FAILURE);
    state.finishNotificationAttempt(*first, false);
    if (state.beginNotificationAttempt(39.0)) std::exit(EXIT_FAILURE);
    expectDecision(state.process(1, 86.0), TriggerDecision::NoTrigger, "same episode need not cross a second time");
    const auto retry = state.beginNotificationAttempt(40.0);
    if (!retry || *retry == *first) std::exit(EXIT_FAILURE);
    state.finishNotificationAttempt(*retry, true);
    if (state.beginNotificationAttempt(100.0)) std::exit(EXIT_FAILURE);
}

void staleNotificationCompletionDoesNotConsumeNewEpisode() {
    TemperatureAlertState state({true, 1, 85.0});
    expectDecision(state.process(1, 90.0), TriggerDecision::Triggered, "start first episode");
    const auto oldAttempt = state.beginNotificationAttempt(10.0);
    if (!oldAttempt) std::exit(EXIT_FAILURE);
    expectDecision(state.process(1, 80.0), TriggerDecision::Rearmed, "cooling invalidates first attempt");
    if (state.isNotificationAttemptActive(*oldAttempt)) std::exit(EXIT_FAILURE);
    expectDecision(state.process(1, 85.0), TriggerDecision::Triggered, "start next episode");
    const auto next = state.beginNotificationAttempt(12.0);
    if (!next || *next == *oldAttempt) std::exit(EXIT_FAILURE);
    state.finishNotificationAttempt(*oldAttempt, true);
    if (!state.isNotificationAttemptActive(*next)) std::exit(EXIT_FAILURE);
    state.updateConfig({false, 1, 85.0});
    if (state.isNotificationAttemptActive(*next)) std::exit(EXIT_FAILURE);
}

void pendingNotificationDoesNotRetryBelowTheThreshold() {
    TemperatureAlertState state({true, 1, 85.0});
    expectDecision(state.process(1, 93.0), TriggerDecision::Triggered, "record hot reading");
    const auto first = state.beginNotificationAttempt(10.0);
    if (!first) std::exit(EXIT_FAILURE);
    state.finishNotificationAttempt(*first, false);
    expectDecision(state.process(1, 82.0), TriggerDecision::NoTrigger, "sub-threshold dip without rearm");
    if (state.beginNotificationAttempt(50.0)) std::exit(EXIT_FAILURE);
    expectDecision(state.process(1, 85.0), TriggerDecision::NoTrigger, "high again in same episode");
    if (!state.beginNotificationAttempt(51.0)) std::exit(EXIT_FAILURE);
}

constexpr TestCase tests[] = {
    {"failed notification can retry without a second crossing", failedNotificationCanRetryDuringTheSameHighTemperatureEpisode},
    {"stale completion does not consume later episode", staleNotificationCompletionDoesNotConsumeNewEpisode},
    {"do not retry below threshold", pendingNotificationDoesNotRetryBelowTheThreshold},
    {"ignores unselected sensors", ignoresUnselectedSensors},
    {"triggers once at threshold", triggersOnceWhenTemperatureReachesThreshold},
    {"does not retrigger at sustained high temperature", sustainedHighTemperatureDoesNotTriggerAgain},
    {"rearms five Celsius degrees below threshold", rearmsAtThresholdMinusFiveCelsius},
    {"triggers again after rearming", triggersAgainAfterRearming},
    {"small oscillation only triggers once", smallTemperatureOscillationOnlyTriggersOnce},
    {"configuration changes reset armed state", configurationChangesResetArmedState},
    {"non-finite samples do not change armed state", nonFiniteSamplesDoNotChangeArmedState},
};

}  // namespace

int main() {
    for (const auto& test : tests) {
        test.run();
        std::cout << "PASS: " << test.name << '\n';
    }
}
