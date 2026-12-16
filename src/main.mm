#import "TemperatureMonitorApp.hpp"

int main() {
    @autoreleasepool {
        NSApplication* app = NSApplication.sharedApplication;
        // 单实例守卫：登录项（尤其是旧系统 LaunchAgent 回退）直接拉起可执行文件时，
        // 若已有一个实例在运行，激活它并退出本进程，避免双菜单栏图标与双采样。
        NSString* bundleId = NSBundle.mainBundle.bundleIdentifier;
        if (bundleId) {
            for (NSRunningApplication* other in
                     [NSRunningApplication runningApplicationsWithBundleIdentifier:bundleId]) {
                if (other.processIdentifier != NSProcessInfo.processInfo.processIdentifier) {
                    [other activateWithOptions:NSApplicationActivateAllWindows];
                    return 0;
                }
            }
        }
        id<NSApplicationDelegate> delegate __attribute__((objc_precise_lifetime)) =
            makeTemperatureMonitorApp(NSUserDefaults.standardUserDefaults);
        app.delegate = delegate;
        [app setActivationPolicy:NSApplicationActivationPolicyRegular];
        [app run];
    }
    return 0;
}
