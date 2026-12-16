# Temperature Threshold Notification Implementation Plan

> 历史计划。没有执行修改、重签或启动第三方应用包的步骤；当前交付物以[独立高温提醒 App](../../../temperature-alert/README.md)为准。

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 在现有 Macs Fan Control.app 上增加“监控用户指定的单个温度传感器，达到阈值时发送 macOS 系统通知”的功能。

**Architecture:** 新建独立 Universal `TemperatureAlert.dylib`，由应用启动时加载。该模块观察现有 `QFanControl::sensor_update(unsigned int, double, QString const&)` 温度更新路径，维护单传感器阈值状态机，并通过独立通知适配器投递系统通知；配置保存在现有偏好域中。所有新增逻辑与 `CoreInject.dylib`、SMC 写入路径隔离。

**Tech Stack:** Objective-C++ / C++17、macOS AppKit、UserNotifications.framework、Foundation、Objective-C runtime、Qt 5 ABI（仅用于接入现有温度信号/对象）、CMake 或 clang/xcodebuild、codesign。

**Spec:** `docs/superpowers/specs/2026-12-15-temperature-threshold-notification-design.md`

## Global Constraints

- 当前仅有编译后的 `Macs Fan Control.app`，无上游源码。
- 目标 App 为 Universal Mach-O，必须同时支持 `arm64` 与 `x86_64`。
- 保持 `LSMinimumSystemVersion = 10.13`。
- 只监控用户指定的一个传感器。
- 内部温度与阈值统一使用摄氏度。
- 触发点为温度从阈值以下达到或超过阈值。
- 高温持续期间不得重复通知。
- 温度下降到 `threshold - 5°C` 或以下后重新布防。
- macOS 10.14+ 使用 `UNUserNotificationCenter`；macOS 10.13 降级为 `NSUserNotificationCenter`。
- Hook、符号解析或通知初始化失败时必须无害降级，不得影响原有风扇控制与温度显示。
- 不修改 SMC 写入路径。
- 不覆盖原始 App；构建和测试使用工作副本。
- 修改后的 App 必须通过 `codesign --verify --deep --strict`。

## Review Focus

- **传感器 ID 在重启或硬件状态变化后失效：**不得误监控其他传感器；名称不匹配时要求重新选择。
- **温度在阈值附近抖动：**连续 84.9→85.1→84.9°C 不能产生通知风暴，只有降至 `threshold - 5°C` 后才能再次触发。
- **通知权限被拒绝或之后被系统关闭：**不得崩溃、阻塞或反复弹权限请求。
- **Hook/符号解析在未来版本失效：**模块必须停止监控并记录诊断，而不是破坏应用启动。
- **arm64/x86_64 行为不一致：**两个切片都必须成功链接、加载，并对同一状态机测试得到一致结果。

### Task 1: 建立独立模块工程与纯 C++ 阈值状态机

**Files:**
- Create: `temperature-alert/CMakeLists.txt`
- Create: `temperature-alert/include/TemperatureAlertState.hpp`
- Create: `temperature-alert/src/TemperatureAlertState.cpp`
- Create: `temperature-alert/tests/test_temperature_alert_state.cpp`

**Interfaces:**
- Consumes: `sensorId`、温度值（摄氏度）、配置的 `selectedSensorId` 与 `thresholdCelsius`。
- Produces: `TemperatureAlertState::process(uint32_t sensorId, double temperatureCelsius) -> TriggerDecision`，其中 `TriggerDecision` 至少区分 `Ignored`、`NoTrigger`、`Triggered`、`Rearmed`。

- [ ] **Step 1: 写状态机失败测试**

覆盖以下断言：
- 非选中传感器永远返回 `Ignored`。
- 84→85°C、阈值 85°C 时恰好返回一次 `Triggered`。
- 85→90→92°C 持续高温不再次触发。
- 阈值 85°C 时温度必须降到 `80°C` 或更低才 `Rearmed`。
- 重新布防后再次越过 85°C 会再次 `Triggered`。
- 84.9→85.1→84.9→85.1°C 只触发第一次。

- [ ] **Step 2: 运行测试确认失败**

Run:
```bash
cmake -S temperature-alert -B temperature-alert/build -DBUILD_TESTING=ON && cmake --build temperature-alert/build && ctest --test-dir temperature-alert/build --output-on-failure
```
Expected: FAIL，因为状态机实现尚不存在或测试未通过。

- [ ] **Step 3: 实现最小状态机**

在 `TemperatureAlertState.hpp/.cpp` 实现：

```cpp
struct AlertConfig {
    bool enabled;
    uint32_t selectedSensorId;
    double thresholdCelsius;
    double hysteresisCelsius = 5.0;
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
};
```

`updateConfig()` 在传感器、阈值或启用状态发生变化时重置布防状态，避免旧状态污染新配置。

- [ ] **Step 4: 运行状态机测试确认通过**

Run:
```bash
cmake --build temperature-alert/build && ctest --test-dir temperature-alert/build --output-on-failure
```
Expected: 全部 PASS。

### Task 2: 实现配置持久化与传感器身份校验

**Files:**
- Create: `temperature-alert/include/TemperatureAlertConfig.hpp`
- Create: `temperature-alert/src/TemperatureAlertConfig.mm`
- Create: `temperature-alert/tests/test_temperature_alert_config.mm`
- Modify: `temperature-alert/CMakeLists.txt`

**Interfaces:**
- Consumes: `NSUserDefaults` / 应用现有偏好域 `com.crystalidea.macsfancontrol`。
- Produces:
  - `TemperatureAlertConfigStore::load() -> StoredAlertConfig`
  - `TemperatureAlertConfigStore::save(const StoredAlertConfig&)`
  - `StoredAlertConfig::matchesSensor(uint32_t id, std::string_view name) -> bool`

- [ ] **Step 1: 写配置失败测试**

断言以下键能往返保存：
- `TemperatureAlertEnabled`
- `TemperatureAlertSensorId`
- `TemperatureAlertSensorName`
- `TemperatureAlertThresholdC`

并测试：同 ID 但不同名称视为不匹配，避免 ID 被重新分配后误监控。

- [ ] **Step 2: 运行测试确认失败**

Run:
```bash
cmake --build temperature-alert/build && ctest --test-dir temperature-alert/build --output-on-failure
```
Expected: 新配置测试 FAIL。

- [ ] **Step 3: 实现配置存储**

使用 `NSUserDefaults` 指向 `com.crystalidea.macsfancontrol` suite/domain，所有阈值按摄氏度保存。无配置、损坏值、NaN/Inf、明显越界阈值时关闭提醒并回退为安全默认值，不猜测传感器。

- [ ] **Step 4: 运行配置测试确认通过**

Run:
```bash
cmake --build temperature-alert/build && ctest --test-dir temperature-alert/build --output-on-failure
```
Expected: 全部 PASS。

### Task 3: 实现 macOS 通知适配器

**Files:**
- Create: `temperature-alert/include/TemperatureNotificationService.hpp`
- Create: `temperature-alert/src/TemperatureNotificationService.mm`
- Create: `temperature-alert/tests/test_notification_policy.cpp`
- Modify: `temperature-alert/CMakeLists.txt`

**Interfaces:**
- Consumes: 传感器名称、当前摄氏温度、阈值、授权状态。
- Produces:
  - `requestAuthorizationIfNeeded()`
  - `getAuthorizationState()`
  - `sendHighTemperatureNotification(sensorName, currentCelsius, thresholdCelsius)`

- [ ] **Step 1: 写通知策略失败测试**

将“是否应请求权限”和“通知文案生成”拆成纯函数测试。断言：
- 只有用户从关闭切换为启用时才允许请求权限。
- 已拒绝状态不再次请求。
- 文案包含传感器名称、当前温度和阈值。

- [ ] **Step 2: 运行测试确认失败**

Run:
```bash
cmake --build temperature-alert/build && ctest --test-dir temperature-alert/build --output-on-failure
```
Expected: 通知策略测试 FAIL。

- [ ] **Step 3: 实现通知适配器**

使用运行时版本判断：
- macOS 10.14+：`UNUserNotificationCenter`。
- macOS 10.13：`NSUserNotificationCenter`。

权限读取、请求与投递均在主线程执行；权限拒绝、API 返回错误或系统通知关闭时仅记录诊断，不传播异常到宿主应用。

- [ ] **Step 4: 运行通知策略测试确认通过**

Run:
```bash
cmake --build temperature-alert/build && ctest --test-dir temperature-alert/build --output-on-failure
```
Expected: 全部 PASS。

### Task 4: 解析现有温度更新入口并建立无害 Hook

**Files:**
- Create: `temperature-alert/include/TemperatureHook.hpp`
- Create: `temperature-alert/src/TemperatureHook.mm`
- Create: `temperature-alert/src/Entry.mm`
- Create: `temperature-alert/tests/test_hook_policy.cpp`
- Modify: `temperature-alert/CMakeLists.txt`

**Interfaces:**
- Consumes: 宿主进程内现有 `QFanControl::sensor_update(unsigned int, double, QString const&)` / `QFanControlMainWindow::slotSensorUpdate(...)` 路径。
- Produces: `installTemperatureHook() -> HookInstallResult`；成功后将 `{sensorId, temperatureCelsius, sensorName}` 转发给 alert controller。

- [ ] **Step 1: 写 Hook 失败策略测试**

断言：
- 符号不存在时返回 `Unavailable`，不调用空指针。
- 已安装时重复安装是幂等的。
- 收到非有限温度值时直接丢弃。
- Hook 回调不得修改原始参数或阻止原方法继续执行。

- [ ] **Step 2: 运行测试确认失败**

Run:
```bash
cmake --build temperature-alert/build && ctest --test-dir temperature-alert/build --output-on-failure
```
Expected: Hook 策略测试 FAIL。

- [ ] **Step 3: 实现最小 Hook**

优先选择对 UI/main-thread 温度接收路径的观察型 Hook；在调用原实现之后执行阈值逻辑。所有动态符号解析结果必须校验；如果当前二进制布局无法建立稳定 Hook，则初始化函数直接返回失败，不触碰宿主行为。

- [ ] **Step 4: 构建 Universal dylib 并检查架构**

Run:
```bash
cmake -S temperature-alert -B temperature-alert/build -DCMAKE_OSX_ARCHITECTURES='arm64;x86_64' -DCMAKE_OSX_DEPLOYMENT_TARGET=10.13 && cmake --build temperature-alert/build
file temperature-alert/build/TemperatureAlert.dylib
lipo -info temperature-alert/build/TemperatureAlert.dylib
```
Expected: 同时报告 `arm64` 与 `x86_64`。

- [ ] **Step 5: 运行全部单元测试**

Run:
```bash
ctest --test-dir temperature-alert/build --output-on-failure
```
Expected: 全部 PASS。

### Task 5: 增加轻量设置入口与单传感器选择

**Files:**
- Create: `temperature-alert/include/TemperatureAlertSettingsWindow.hpp`
- Create: `temperature-alert/src/TemperatureAlertSettingsWindow.mm`
- Create: `temperature-alert/include/SensorCatalog.hpp`
- Create: `temperature-alert/src/SensorCatalog.mm`
- Modify: `temperature-alert/src/Entry.mm`
- Modify: `temperature-alert/CMakeLists.txt`

**Interfaces:**
- Consumes: 宿主应用当前温度更新流所观察到的传感器 `{id, name}` 集合以及 `TemperatureAlertConfigStore`。
- Produces: 一个轻量设置窗口，能够启用功能、选择一个传感器、设置阈值并保存。

- [ ] **Step 1: 写传感器目录失败测试**

断言：
- 同一 `(id, name)` 多次出现只保留一项。
- 同 ID 不同名称不覆盖旧项，而是标记身份冲突。
- 保存配置前必须选择明确的单一传感器。

- [ ] **Step 2: 运行测试确认失败**

Run:
```bash
cmake --build temperature-alert/build && ctest --test-dir temperature-alert/build --output-on-failure
```
Expected: SensorCatalog 测试 FAIL。

- [ ] **Step 3: 实现传感器目录与设置窗口**

设置窗口至少包含：
- `启用高温通知` checkbox。
- 单选传感器 popup/combo。
- 阈值输入。
- 通知权限状态。
- 保存按钮。

显示单位跟随现有 Fahrenheit 偏好，但保存与比较统一转换成摄氏度。

- [ ] **Step 4: 增加可发现的设置入口**

在注入模块初始化后，以不侵入现有 Preferences 布局的方式添加“高温通知设置…”菜单项或等价入口。若不能可靠获得现有菜单对象，则提供模块自有菜单入口，而不是修改 Qt 二进制布局。

- [ ] **Step 5: 运行全部测试**

Run:
```bash
cmake --build temperature-alert/build && ctest --test-dir temperature-alert/build --output-on-failure
```
Expected: 全部 PASS。

### Task 6: 将模块接入 App 工作副本并重新签名

**Files:**
- Create: `scripts/prepare-test-app.sh`
- Modify: 工作副本 `build/Macs Fan Control.app/Contents/MacOS/` 与其 Mach-O 加载命令

**Interfaces:**
- Consumes: `TemperatureAlert.dylib` Universal 构建产物。
- Produces: 独立测试副本 `build/Macs Fan Control.app`，启动时自动加载新增模块。

- [ ] **Step 1: 编写只操作副本的集成脚本**

脚本必须：
1. 从工作目录原始 `.app` 复制到 `build/Macs Fan Control.app`。
2. 将 `TemperatureAlert.dylib` 放入副本的 `Contents/MacOS/` 或 `Contents/Frameworks/`。
3. 给主 Mach-O 增加相对路径 `LC_LOAD_DYLIB`，不得用用户机器绝对路径。
4. 重新 ad-hoc 签名嵌套组件和 App。
5. 从不修改源 `Macs Fan Control.app`。

- [ ] **Step 2: 执行脚本并检查加载命令**

Run:
```bash
bash scripts/prepare-test-app.sh
otool -L 'build/Macs Fan Control.app/Contents/MacOS/Macs Fan Control' | grep TemperatureAlert
```
Expected: 只出现副本内相对/loader 路径，不出现 `/Users/...` 绝对路径。

- [ ] **Step 3: 验证代码签名**

Run:
```bash
codesign --verify --deep --strict --verbose=4 'build/Macs Fan Control.app'
```
Expected: `valid on disk` 且满足 Designated Requirement。

- [ ] **Step 4: 验证原 App 未被改动**

在集成前记录原 App 三个关键二进制的 SHA-256，并在集成后重新计算，必须与原值一致：
- 主程序
- `CoreInject.dylib`
- `com.crystalidea.macsfancontrol.smcwrite`

### Task 7: 动态集成测试

**Files:**
- Create: `temperature-alert/tests/INTEGRATION_TEST.md`
- Modify only as needed from preceding tasks.

**Interfaces:**
- Consumes: `build/Macs Fan Control.app`。
- Produces: 对真实应用中设置、温度监听、通知、权限和原功能的验证证据。

- [ ] **Step 1: 启动工作副本并确认模块加载**

使用 `DYLD_PRINT_LIBRARIES`、`vmmap`、`otool` 或进程映射检查确认 `TemperatureAlert.dylib` 被加载。不得替换 `/Applications` 中可能存在的正式副本。

- [ ] **Step 2: 验证传感器列表与单选配置**

打开高温通知设置，确认列表来自实际温度更新流；选择一个传感器，保存后关闭并重新打开设置，值必须保持。

- [ ] **Step 3: 验证阈值触发而不依赖真实过热**

通过测试模式或仅测试构建允许注入模拟温度事件：
- 选中传感器 84→85°C：发送一次通知。
- 85→90°C：无第二次通知。
- 90→80°C：重新布防。
- 80→86°C：发送第二次通知。
- 未选中传感器达到 100°C：不通知。

测试模式不得存在于最终 release 行为路径中，或必须默认不可启用。

- [ ] **Step 4: 验证权限拒绝路径**

在无通知权限状态下启用功能，确认：
- 不崩溃。
- 不循环弹授权框。
- 设置界面能显示权限不可用。
- 原温度显示与风扇控制继续工作。

- [ ] **Step 5: 验证原有应用行为**

至少确认：
- 温度列表持续刷新。
- 菜单栏/主窗口正常。
- 风扇模式读取正常。
- 不因新增模块产生启动崩溃或明显日志错误。

### Task 8: 最终回归、二进制审查与交付副本

**Files:**
- Modify: `temperature-alert/README.md`（若尚不存在则 Create）
- Deliver: `build/Macs Fan Control.app`

**Interfaces:**
- Consumes: 前述全部实现与测试。
- Produces: 经验证的修改后 App 工作副本及复现说明。

- [ ] **Step 1: 运行全套自动测试**

Run:
```bash
cmake --build temperature-alert/build && ctest --test-dir temperature-alert/build --output-on-failure
```
Expected: 0 failures。

- [ ] **Step 2: 检查 Universal 架构及依赖**

Run:
```bash
lipo -info temperature-alert/build/TemperatureAlert.dylib
otool -L temperature-alert/build/TemperatureAlert.dylib
```
Expected: `arm64` + `x86_64`；依赖仅为预期系统 framework/runtime。

- [ ] **Step 3: 最终签名验证**

Run:
```bash
codesign --verify --deep --strict --verbose=4 'build/Macs Fan Control.app'
```
Expected: 成功，无签名错误。

- [ ] **Step 4: 做最终静态差异审查**

确认原 App 与测试副本之间只有预期变化：新增 dylib、主程序加载命令、必要签名/CodeResources 变化；不存在无关二进制或资源修改。

- [ ] **Step 5: 编写 README**

记录：
- 构建命令。
- 工作副本生成方式。
- 配置键。
- 触发与 5°C hysteresis 行为。
- macOS 通知权限说明。
- 二进制 Hook 对 Macs Fan Control 版本升级敏感，升级后必须重新验证符号与集成测试。

- [ ] **Step 6: 最终验收**

逐项核对设计文档的 10 条验收标准，任何一项未验证均明确标记为未验证，不以单元测试代替真实 App 集成验证。
