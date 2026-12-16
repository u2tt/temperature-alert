# Macs Fan Control 单传感器高温通知设计

> 历史设计，未接入第三方应用包。现有副本包含额外的注入库，且只有编译产物；实现和验证改用[独立高温提醒 App](../../../temperature-alert/README.md)，不使用或改动该副本。

## 意图

在现有 `Macs Fan Control.app` 编译产物上新增高温提醒：用户指定一个温度传感器和一个阈值，当该传感器温度从阈值以下上升到阈值或以上时发送 macOS 系统通知。

目标是在不重新实现硬件温度读取的前提下，复用应用已有温度采样链路，并尽量隔离新增逻辑，降低对原有风扇控制功能的影响。

## 目标

- 用户可以启用或关闭高温通知。
- 用户只能选择一个被监控的温度传感器。
- 用户可以设置温度阈值。
- 温度首次越过阈值时发送一次系统通知。
- 高温持续期间不重复发送通知。
- 温度回落到 `阈值 - 5°C` 以下后重新布防。
- 设置在应用重启后保留。
- 通知内容包含传感器名称、当前温度和设定阈值。
- 保持现有 `LSMinimumSystemVersion = 10.13` 兼容目标。

## 非目标

- 不监控多个传感器。
- 不要求在用户彻底退出 Macs Fan Control 后继续监控。
- 不修改或重新实现 SMC、IOKit、GPU、磁盘温度采集算法。
- 不改变风扇控制逻辑。
- 不尝试恢复原始 Developer ID 签名；修改后的包仍需重新签名以保持可执行。

## 约束

- 当前工作目录只有已编译的 `.app`，没有 Macs Fan Control 或 CoreInject 源码。
- 主程序为 Universal Mach-O，包含 `arm64` 与 `x86_64`。
- 主程序现有温度刷新路径会发出 `QFanControl::sensor_update(unsigned int, double, QString const&)`，UI 侧由 `QFanControlMainWindow::slotSensorUpdate(...)` 接收。
- 主程序当前通过 `@executable_path/q` 自动加载 `CoreInject.dylib`。
- 现有包已被二次修改并采用 ad-hoc 签名。
- 新增功能不能破坏原有 Qt 5.15.17 运行时和温度采样线程。

## 方案比较

### 方案一：新增独立 `TemperatureAlert.dylib`

在现有注入结构基础上再加入一个职责单一的动态库。它在进程启动时接入温度更新回调，在主线程侧执行阈值状态机，并负责设置持久化和系统通知。

优点：
- 新功能与已有 `CoreInject.dylib` 分离，便于调试、替换和回滚。
- 不需要重新实现温度读取。
- 对现有业务逻辑修改最小。
- 可以独立测试阈值状态机。

缺点：
- 仍依赖现有二进制符号和 C++/Qt ABI。
- 必须同时支持 arm64/x86_64，且修改后需要重新签名。

**选用该方案。**

### 方案二：继续扩展现有 `CoreInject.dylib`

优点是已经处于加载链路中，但没有源码，也没有稳定扩展接口。直接二进制补丁维护成本高，并容易把授权 Hook 与温度提醒耦合，不采用。

### 方案三：独立后台伴随工具

可避免修改主程序，但需要重新实现硬件温度读取和传感器枚举，兼容性不如复用 Macs Fan Control，且会产生第二套后台生命周期，不采用。

## 运行结构

```text
Macs Fan Control 已有温度采样线程
              |
              v
QFanControl::sensor_update(id, value, name)
              |
              v
TemperatureAlert.dylib
  TemperatureAlertController
  - enabled
  - selectedSensorId
  - selectedSensorName
  - thresholdCelsius
  - armed
  - hysteresis = 5°C
              |
              v
TemperatureNotificationService
  macOS >= 10.14 -> UNUserNotificationCenter
  macOS 10.13   -> NSUserNotificationCenter
```

## 触发状态机

初始状态为 `armed = true`。

- `temperature < threshold`：保持 armed。
- `armed && temperature >= threshold`：发送一次通知，并设置 `armed = false`。
- `!armed && temperature <= threshold - 5°C`：恢复 `armed = true`。
- 其他情况：不发送通知。

只有选定传感器的更新参与判断。其他传感器直接忽略。

## 设置存储

优先沿用应用已有偏好存储方式，使用以下独立键名：

- `TemperatureAlertEnabled`：Bool
- `TemperatureAlertSensorId`：整数传感器 ID
- `TemperatureAlertSensorName`：字符串，用于 UI 和 ID 变化时诊断
- `TemperatureAlertThresholdC`：摄氏度整数或浮点值

内部统一使用摄氏度比较。若用户 UI 当前使用华氏度，则输入和显示进行换算，但持久化阈值仍保存为摄氏度。

## 设置界面

新增一个轻量“高温通知设置”入口，而不是大规模重构现有 Qt Preferences 页面。界面包含：

- “启用高温通知”复选框
- 当前可用温度传感器下拉列表
- 阈值输入框
- 当前通知权限状态
- 保存按钮

传感器列表来自应用当前已经枚举的温度传感器集合，避免硬编码名称。

## 通知机制

- macOS 10.14+ 使用 `UNUserNotificationCenter`。
- macOS 10.13 使用 `NSUserNotificationCenter` 降级。
- 只有用户首次启用功能时请求通知权限。
- 权限被拒绝时保留设置，但不重复请求；设置界面显示通知不可用状态。

通知示例：

`CPU Core 温度达到 87°C，已达到设定阈值 85°C。`

## 线程模型

温度读取继续由原应用线程完成。新增模块只观察温度更新，不参与 SMC/IOKit 调用。

通知和设置 UI 必须切回主线程执行。阈值状态本身保持简单且串行，避免引入额外工作线程。

## 安全与稳定性

- Hook 失败时必须无害降级，不影响原程序继续运行。
- 新增 dylib 不允许修改 SMC 写入路径。
- 所有符号解析必须进行空指针检查。
- 传感器消失或 ID 不再存在时不发送通知，并在设置界面提示重新选择。
- 重新签名前保留原始 App 副本，不覆盖用户原始文件。

## 验收标准

1. 可以选中一个传感器并设置阈值。
2. 配置重启后仍存在。
3. 选中传感器从阈值以下上升到阈值时仅通知一次。
4. 高温持续期间不重复通知。
5. 回落至少 5°C 后再次越过阈值会再次通知。
6. 非选中传感器越过阈值不会通知。
7. 通知权限拒绝不会导致应用崩溃或循环弹框。
8. 原有风扇控制、温度显示和菜单栏运行保持正常。
9. arm64 与 x86_64 两个切片均可加载新增模块。
10. 修改后的 App 通过 `codesign --verify --deep --strict`。
