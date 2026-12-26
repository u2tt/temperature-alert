<div align="center">
  <img src="docs/readme-assets/temperature-alert-app-icon.png" alt="高温提醒 macOS 应用图标" width="128">
  <p><sub>高温提醒 macOS 应用图标</sub></p>
  <h1>高温提醒</h1>
  <p>原生 macOS 温度监控与高温通知</p>
  <p>
    <a href="https://github.com/u2tt/temperature-alert/releases/latest"><img src="https://img.shields.io/github/v/release/u2tt/temperature-alert?display_name=tag&amp;style=flat-square" alt="最新 Release"></a>
    <a href="https://github.com/u2tt/temperature-alert/blob/main/LICENSE"><img src="https://img.shields.io/github/license/u2tt/temperature-alert?style=flat-square" alt="MIT License"></a>
    <a href="https://github.com/u2tt/temperature-alert/stargazers"><img src="https://img.shields.io/github/stars/u2tt/temperature-alert?style=flat-square" alt="GitHub Stars"></a>
    <a href="https://github.com/u2tt/temperature-alert/blob/main/CMakeLists.txt"><img src="https://img.shields.io/badge/target-macOS%2011%2B-000000?logo=apple&amp;logoColor=white&amp;style=flat-square" alt="macOS 11+ 部署目标"></a>
    <a href="https://github.com/u2tt/temperature-alert/blob/main/CMakeLists.txt"><img src="https://img.shields.io/badge/language-C%2B%2B17%20%2B%20Objective--C%2B%2B-C%2B%2B-00599C?logo=c%2B%2B&amp;logoColor=white&amp;style=flat-square" alt="C++17 与 Objective-C++"></a>
    <a href="https://github.com/u2tt/temperature-alert/blob/main/CMakeLists.txt"><img src="https://img.shields.io/badge/build-CMake%203.19%2B-064F8C?logo=cmake&amp;logoColor=white&amp;style=flat-square" alt="CMake 3.19+"></a>
  </p>
</div>

## 界面预览

![高温提醒主窗口，显示当前温度、传感器选择、通知阈值和开机自启设置](docs/screenshots/dashboard.png)

<p align="center">主窗口：查看温度读数、选择传感器并调整提醒与启动选项。</p>

![macOS 菜单栏中的温度计图标和 62° 温度读数](docs/screenshots/menu-bar.png)

<p align="center">菜单栏：常驻温度计图标，可选在图标旁显示当前温度。</p>

## 项目简介

高温提醒是一个独立的 macOS 菜单栏应用。它读取你选定的一个 SMC 温度传感器，并在读数达到设定阈值时提交 macOS 系统通知。主窗口用于查看读数和修改设置；关闭窗口后，菜单栏监控仍会继续，退出应用才会停止。

### 功能

- 每 3 秒读取所选传感器；温度达到或超过阈值时提醒一次，降至「阈值 − 5 °C」或更低后重新布防。
- 可切换 °C / °F 显示，阈值范围为 10–150 °C（50–302 °F）；内部以摄氏度保存。
- 菜单栏可显示当前温度，并提供启停监控、重扫传感器、打开主窗口等操作。
- 可设置登录时启动及是否在程序坞显示图标；首次手动启动会显示主窗口，作为登录项启动时不会自动弹出窗口。
- 睡眠唤醒后重建 SMC 连接并恢复采样。通知提交失败且温度仍高于阈值时，至少间隔 30 秒重试。

## 隐私与权限

应用只读 SMC 温度数据，不写入 SMC、不控制风扇、不需要管理员权限，也不联网。应用设置保存在 macOS 用户偏好设置中；无需账号或 API key。首次启用通知时由 macOS 请求通知权限；若权限被拒绝，监控仍可运行，但系统提醒不会显示。

## 安装与使用

1. 前往 [Releases](https://github.com/u2tt/temperature-alert/releases/tag/v0.1.0)，下载 `TemperatureAlert-macOS.zip`，解压后将 `TemperatureAlert.app` 放入「应用程序」文件夹并打开。
2. 在主窗口选择一个传感器。列表只包含当前机型有名称映射且实际可读的传感器；不同机型可见项目可能不同。
3. 设置提醒阈值，勾选「启用高温通知」并点「应用设置」。首次启用时按 macOS 提示授权。
4. 可按需开启登录启动、菜单栏温度显示或程序坞图标。点击菜单栏温度计图标可查看监控状态和常用操作。

传感器暂时不可读时，应用不会自动改选其他传感器，也不会据此触发提醒；可重扫或手动选择其他可读项目。当前发行包为 ad-hoc 本地签名，适合本机使用；仓库未提供 Developer ID 签名与公证流程。

## 从源码构建

需要 macOS、CMake 3.19 或更高版本及 Xcode Command Line Tools。项目部署目标设为 macOS 11.0；下面的配置请求构建 arm64 与 x86_64 两种架构：

```bash
cmake -S . -B build/temperature-alert -DBUILD_TESTING=ON '-DCMAKE_OSX_ARCHITECTURES=arm64;x86_64' -DCMAKE_OSX_DEPLOYMENT_TARGET=11.0
cmake --build build/temperature-alert --parallel 6
ctest --test-dir build/temperature-alert --output-on-failure
```

应用生成于 `build/temperature-alert/TemperatureAlert.app`。`ctest` 包含 4 项测试；界面冒烟测试需要图形登录会话和真实温度传感器，不由 `ctest` 自动运行：

```bash
build/temperature-alert/test_monitor_ui.app/Contents/MacOS/test_monitor_ui
```

可用只读探针查看当前机器发现的传感器；需要读取时，请从 `--list` 结果中选择键值。某个传感器键不保证存在于其他机型：

```bash
build/temperature-alert/smc-temperature-probe --list
build/temperature-alert/smc-temperature-probe --read <传感器键>
```

## 使用边界与验证范围

睡眠期间系统不会继续采样，唤醒后才恢复监控；不可读或高于 150 °C 的读数会被视为无效，不会触发通知。此工具是温度监控提醒，不是硬件过热保护，不能替代设备自身的安全机制。

已在 Apple Silicon 上验证真实读数、菜单栏与主窗口。项目构建配置包含 arm64 与 x86_64，但未在实体 Intel Mac 或 macOS 11 真机验证；macOS 11–12 的登录启动回退也未在旧系统实测。

本项目采用 [MIT License](https://github.com/u2tt/temperature-alert/blob/main/LICENSE)。
