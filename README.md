# 高温提醒（独立 macOS App）

完整的双模式温度监控工具：菜单栏常驻显示温度，主窗口查看详情与设置。每 3 秒读取你选定的一个 SMC 温度传感器；读数达到或超过设定阈值时发送一条系统通知，持续高温不重复，下降到「阈值 − 5 °C」或更低后下次升温才会再次提醒。

本工具不依赖 Macs Fan Control，不需要管理员权限、不联网、不写入 SMC、不控制风扇。原方案文档里把功能接入第三方二进制的步骤未执行。

## 界面截图

**主窗口**

![高温提醒主窗口，显示当前温度、传感器选择、通知阈值和开机自启设置](docs/screenshots/dashboard.png)

**菜单栏**

![macOS 菜单栏中的温度计图标和 62° 读数](docs/screenshots/menu-bar.png)

## 使用

1. 打开 `TemperatureAlert.app`。首次启动会显示主窗口；之后登录启动只在菜单栏显示，不自动弹窗口，点击菜单栏图标可打开主窗口。应用默认不在程序坞显示图标（仅菜单栏常驻），勾选主窗口或菜单栏菜单中的「在程序坞显示图标」即可恢复。登录启动不带可区分参数，本应用以「登录项已开启且系统刚启动不久」辅助判断，个别情况下（如开机后立即手动启动）可能需要从菜单栏打开窗口。
2. 在主窗口「温度传感器」下拉框选择一个传感器。名称与 Macs Fan Control 一致、使用中文显示（例如「CPU 性能核心 1」「CPU 能效核心 1」「GPU 集群 1」「内存组 1」「触控板」「电源附近」），界面不显示原始 SMC 四字符键；只列出当前机型有明确名称且实际可读的传感器。
3. 输入提醒阈值（10–150 °C），可用 °C/°F 分段切换显示单位（内部始终以 °C 保存），勾选「启用高温通知」，点「应用设置」。首次启用时按 macOS 提示允许通知。
4. 可选：勾选「开机时自动启动」在登录时于菜单栏启动；「菜单栏显示温度」控制是否在菜单栏图标旁显示当前温度数字；「在程序坞显示图标」控制是否同时在程序坞显示图标（默认关闭）。

### 菜单栏

点击菜单栏温度计图标可：查看监控状态、打开主窗口、重新扫描传感器、启用/停止监控、切换开机自启、切换菜单栏温度显示、打开通知设置、查看关于、退出应用。关闭主窗口不会退出应用，监控继续运行；只有「退出高温提醒」才停止监控。macOS 睡眠后唤醒会自动重建传感器连接并立即恢复采样。

### 通知与异常

- 权限被拒绝时监控继续运行但提醒不会显示，界面与菜单栏菜单都提供「打开通知设置」入口；拒绝后不会反复弹窗。若首次授权时中途退出应用，下次启动会继续完成授权询问。
- 传感器当前不可读取时不会改选其他传感器，也不会误触发；可重新扫描或手动换一个传感器。
- 通知提交失败时，若选定传感器仍不低于阈值，至少间隔 30 秒重试；成功后本轮高温不再提交。

## 构建与验证

需要 macOS 11 或更高版本、CMake 3.19 或更高版本与 Xcode Command Line Tools。在仓库根目录运行：

```bash
cmake -S . -B build/temperature-alert -DBUILD_TESTING=ON '-DCMAKE_OSX_ARCHITECTURES=arm64;x86_64' -DCMAKE_OSX_DEPLOYMENT_TARGET=11.0
cmake --build build/temperature-alert --parallel 6
ctest --test-dir build/temperature-alert --output-on-failure
```

应用位于 `build/temperature-alert/TemperatureAlert.app`（Universal：arm64 + x86_64，ad-hoc 本地签名，含应用图标）。`ctest` 运行 4 项无头测试：阈值状态机、传感器命名与解码、通知策略、设置 schema v2 与旧配置兼容（含字段级挽救）。界面冒烟测试不注册到 `ctest`（需要图形登录会话），按下面命令手动运行：它在真实 SMC 上验证主窗口控件、中文传感器名、菜单栏状态项温度与显隐开关、登录项开关路径、°C/°F 换算。

手动运行界面冒烟测试（需要图形会话与真实传感器）：

```bash
build/temperature-alert/test_monitor_ui.app/Contents/MacOS/test_monitor_ui
```

只读诊断探针：

```bash
build/temperature-alert/smc-temperature-probe --list
build/temperature-alert/smc-temperature-probe --read Tp01
```

`Tp01` 是当前测试机可读示例键，不保证其他机型存在。

## 验证范围与发行说明

已在 Apple Silicon（MacBookPro18,1）上以原生 arm64 验证真实读数、菜单栏、主窗口、登录项注册/注销与两种架构切片的自动化测试（x86_64 通过 Rosetta）。未在实体 Intel 或 macOS 11 上运行；macOS 11–12 的开机自启回退实现未在旧系统实测。当前包为 ad-hoc 签名，适合本机使用；公开分发还需 Developer ID 签名、公证与 stapling，本仓库未包含这些凭据与步骤。

手动确认系统横幅：选中有读数的传感器，把阈值临时设在当前温度以下，允许通知并应用设置，应收到一条提醒；确认后改回所需阈值。
