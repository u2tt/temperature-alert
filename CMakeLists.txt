cmake_minimum_required(VERSION 3.19)
# 代码使用了 macOS 11 API（等宽数字字体、SF Symbols 等），部署目标低于 11.0 时强制抬升，
# 避免外部预设的旧缓存值生成在旧系统上不可运行的二进制。
if(CMAKE_HOST_APPLE AND (NOT CMAKE_OSX_DEPLOYMENT_TARGET OR CMAKE_OSX_DEPLOYMENT_TARGET VERSION_LESS "11.0"))
    set(CMAKE_OSX_DEPLOYMENT_TARGET "11.0" CACHE STRING "Minimum macOS deployment target" FORCE)
endif()
project(TemperatureAlert LANGUAGES CXX)

include(CTest)

add_library(temperature_alert_state STATIC src/TemperatureAlertState.cpp)
target_compile_features(temperature_alert_state PUBLIC cxx_std_17)
target_include_directories(temperature_alert_state PUBLIC include)

add_library(temperature_alert_policy STATIC src/SensorTemperature.cpp src/SensorNames.cpp src/NotificationPolicy.cpp)
target_compile_features(temperature_alert_policy PUBLIC cxx_std_17)
target_include_directories(temperature_alert_policy PUBLIC include)

if(APPLE)
    enable_language(OBJCXX)
    set(CMAKE_OBJCXX_STANDARD 17)
    set(CMAKE_OBJCXX_STANDARD_REQUIRED YES)
    find_library(APPKIT_FRAMEWORK AppKit REQUIRED)
    find_library(FOUNDATION_FRAMEWORK Foundation REQUIRED)
    find_library(COREFOUNDATION_FRAMEWORK CoreFoundation REQUIRED)
    find_library(IOKIT_FRAMEWORK IOKit REQUIRED)
    find_library(SERVICEMANAGEMENT_FRAMEWORK ServiceManagement REQUIRED)

    add_library(temperature_alert_smc STATIC src/SmcTemperatureReader.cpp)
    target_link_libraries(temperature_alert_smc PUBLIC temperature_alert_policy PRIVATE "${IOKIT_FRAMEWORK}")

    add_library(temperature_alert_preferences STATIC src/MonitorSettings.mm)
    target_compile_options(temperature_alert_preferences PRIVATE -fobjc-arc)
    target_link_libraries(temperature_alert_preferences PUBLIC temperature_alert_policy
        PRIVATE "${FOUNDATION_FRAMEWORK}" "${COREFOUNDATION_FRAMEWORK}")

    add_library(temperature_alert_app STATIC
        src/TemperatureMonitorApp.mm
        src/TemperatureMonitorService.mm
        src/TemperatureNotificationService.mm
        src/StatusItemController.mm
        src/LoginItemService.mm)
    target_compile_options(temperature_alert_app PRIVATE -fobjc-arc -Wall -Wextra)
    target_include_directories(temperature_alert_app PUBLIC include)
    target_link_options(temperature_alert_app INTERFACE "SHELL:-weak_framework UserNotifications")
    target_link_libraries(temperature_alert_app PUBLIC temperature_alert_state temperature_alert_smc
        temperature_alert_preferences "${APPKIT_FRAMEWORK}" "${SERVICEMANAGEMENT_FRAMEWORK}")

    add_executable(TemperatureAlert MACOSX_BUNDLE src/main.mm)
    set_target_properties(TemperatureAlert PROPERTIES
        MACOSX_BUNDLE_INFO_PLIST "${CMAKE_CURRENT_SOURCE_DIR}/Info.plist.in"
        MACOSX_BUNDLE_ICON_FILE "TemperatureAlert.icns")
    target_compile_options(TemperatureAlert PRIVATE -fobjc-arc -Wall -Wextra)
    target_link_libraries(TemperatureAlert PRIVATE temperature_alert_app)

    find_program(CODESIGN_EXECUTABLE codesign REQUIRED)
    # 图标须在签名之前复制进 Resources，否则签名校验会失败。
    add_custom_command(TARGET TemperatureAlert POST_BUILD
        COMMAND "${CMAKE_COMMAND}" -E make_directory "$<TARGET_BUNDLE_DIR:TemperatureAlert>/Contents/Resources"
        COMMAND "${CMAKE_COMMAND}" -E copy_if_different
            "${CMAKE_CURRENT_SOURCE_DIR}/TemperatureAlert.icns"
            "$<TARGET_BUNDLE_DIR:TemperatureAlert>/Contents/Resources/TemperatureAlert.icns"
        COMMENT "复制应用图标到 Resources"
        VERBATIM)
    add_custom_command(TARGET TemperatureAlert POST_BUILD
        COMMAND "${CODESIGN_EXECUTABLE}" --force --sign - "$<TARGET_BUNDLE_DIR:TemperatureAlert>"
        COMMENT "为独立高温提醒 App 添加本地签名"
        VERBATIM)
endif()

if(BUILD_TESTING)
    add_executable(test_temperature_alert_state tests/test_temperature_alert_state.cpp)
    target_link_libraries(test_temperature_alert_state PRIVATE temperature_alert_state)
    add_test(NAME temperature_alert_state COMMAND test_temperature_alert_state)

    add_executable(test_sensor_temperature tests/test_sensor_temperature.cpp)
    target_link_libraries(test_sensor_temperature PRIVATE temperature_alert_policy)
    add_test(NAME sensor_temperature COMMAND test_sensor_temperature)

    add_executable(test_notification_policy tests/test_notification_policy.cpp)
    target_link_libraries(test_notification_policy PRIVATE temperature_alert_policy)
    add_test(NAME notification_policy COMMAND test_notification_policy)

    if(APPLE)
        add_executable(test_monitor_settings tests/test_monitor_settings.mm)
        target_compile_options(test_monitor_settings PRIVATE -fobjc-arc)
        target_link_libraries(test_monitor_settings PRIVATE temperature_alert_preferences)
        add_test(NAME monitor_settings COMMAND test_monitor_settings)

        add_executable(smc-temperature-probe tests/smc_temperature_probe.cpp)
        target_link_libraries(smc-temperature-probe PRIVATE temperature_alert_smc)

        # 仅在具有图形登录会话和温度传感器的 Mac 上手动运行。
        add_executable(test_monitor_ui MACOSX_BUNDLE tests/test_monitor_ui.mm)
        set_target_properties(test_monitor_ui PROPERTIES MACOSX_BUNDLE_GUI_IDENTIFIER "local.temperaturealert.ui-smoke")
        target_compile_options(test_monitor_ui PRIVATE -fobjc-arc)
        target_link_libraries(test_monitor_ui PRIVATE temperature_alert_app)
    endif()
endif()
