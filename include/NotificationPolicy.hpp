#pragma once

#include <string>
#include <string_view>

namespace temperature_alert {
enum class NotificationAccess { NotDetermined, Denied, Authorized, Quiet, Legacy, Unavailable };

bool shouldAskForNotifications(bool wasEnabled, bool enabled, NotificationAccess access);
bool canSendNotification(NotificationAccess access);
std::string temperatureAlertMessage(std::string_view sensor, double celsius, double thresholdCelsius);
}
