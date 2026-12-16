#include "NotificationPolicy.hpp"

#include <cstdlib>
#include <iostream>

using namespace temperature_alert;

void expect(bool condition, const char* message) {
    if (!condition) {
        std::cerr << "FAIL: " << message << '\n';
        std::exit(EXIT_FAILURE);
    }
}

int main() {
    expect(shouldAskForNotifications(false, true, NotificationAccess::NotDetermined),
           "ask when the user enables monitoring for the first time");
    expect(!shouldAskForNotifications(true, true, NotificationAccess::NotDetermined),
           "do not ask on app start or unchanged enabled state");
    expect(!shouldAskForNotifications(true, false, NotificationAccess::NotDetermined),
           "do not ask when disabled");
    expect(!shouldAskForNotifications(false, true, NotificationAccess::Denied),
           "never repeat the OS prompt after denial");
    expect(!shouldAskForNotifications(false, true, NotificationAccess::Authorized),
           "already allowed; no prompt");
    expect(!shouldAskForNotifications(false, true, NotificationAccess::Legacy),
           "legacy delivery has no app-managed authorization prompt");
    expect(!canSendNotification(NotificationAccess::NotDetermined) &&
           !canSendNotification(NotificationAccess::Denied) &&
           !canSendNotification(NotificationAccess::Unavailable), "never submit when unavailable or forbidden");
    expect(canSendNotification(NotificationAccess::Authorized) &&
           canSendNotification(NotificationAccess::Quiet) &&
           canSendNotification(NotificationAccess::Legacy), "submit via available channels");

    const auto message = temperatureAlertMessage("Tp01", 86.25, 85.0);
    expect(message.find("Tp01") != std::string::npos &&
           message.find("86.") != std::string::npos &&
           message.find("85.0") != std::string::npos, "include sensor, measured temperature and threshold");
    std::cout << "PASS: permission gating and alert content\n";
}
