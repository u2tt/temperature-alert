#include "NotificationPolicy.hpp"

#include <iomanip>
#include <locale>
#include <sstream>

namespace temperature_alert {
bool shouldAskForNotifications(bool wasEnabled, bool enabled, NotificationAccess access) {
    return !wasEnabled && enabled && access == NotificationAccess::NotDetermined;
}

bool canSendNotification(NotificationAccess access) {
    return access == NotificationAccess::Authorized || access == NotificationAccess::Quiet ||
           access == NotificationAccess::Legacy;
}

std::string temperatureAlertMessage(std::string_view sensor, double celsius, double thresholdCelsius) {
    std::ostringstream message;
    message.imbue(std::locale::classic());
    message << std::fixed << std::setprecision(1) << sensor << " 当前 " << celsius
            << " °C，达到设定阈值 " << thresholdCelsius << " °C。";
    return message.str();
}
}
