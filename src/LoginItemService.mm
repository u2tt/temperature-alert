#import "LoginItemService.hpp"
#import <ServiceManagement/ServiceManagement.h>

namespace {
NSString* const launchAgentLabel = @"local.temperaturealert.monitor";
NSString* launchAgentsDirectory() {
    return [NSHomeDirectory() stringByAppendingPathComponent:@"Library/LaunchAgents"];
}
NSString* launchAgentPlistPath() {
    return [launchAgentsDirectory() stringByAppendingPathComponent:[launchAgentLabel stringByAppendingString:@".plist"]];
}

NSError* loginError(NSString* message) {
    return [NSError errorWithDomain:@"local.temperaturealert.loginItem" code:1
                           userInfo:@{NSLocalizedDescriptionKey: message}];
}

// 同步运行 launchctl 并返回退出码；可选捕获 stderr 文本用于报错。
int runLaunchctl(NSArray<NSString*>* arguments, NSString** capturedError) {
    NSTask* task = [[NSTask alloc] init];
    task.launchPath = @"/bin/launchctl";
    task.arguments = arguments;
    NSPipe* pipe = [NSPipe pipe];
    task.standardError = pipe;
    task.standardOutput = [NSPipe pipe];
    @try {
        [task launch];
    } @catch (NSException* exception) {
        if (capturedError) *capturedError = exception.reason ?: @"无法运行 launchctl。";
        return -1;
    }
    NSData* data = [pipe.fileHandleForReading readDataToEndOfFile];
    [task waitUntilExit];
    if (capturedError && data.length) {
        *capturedError = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    }
    return task.terminationStatus;
}

BOOL legacyIsLoaded() {
    return runLaunchctl(@[@"list", launchAgentLabel], nil) == 0;
}

// macOS 11–12 回退实现：手动写入 LaunchAgent plist 并用 launchctl 加载/卸载。
BOOL legacySetEnabled(BOOL enabled, NSError** error) {
    NSFileManager* fm = NSFileManager.defaultManager;
    NSString* path = launchAgentPlistPath();
    if (!enabled) {
        if ([fm fileExistsAtPath:path]) {
            runLaunchctl(@[@"unload", path], nil);
            if (legacyIsLoaded()) {
                if (error) *error = loginError(@"注销旧登录项失败，launchd 中仍存在该任务。");
                return NO;
            }
            NSError* removeError = nil;
            if (![fm removeItemAtPath:path error:&removeError]) {
                if (error) *error = removeError;
                return NO;
            }
        }
        return YES;
    }
    NSString* executable = NSBundle.mainBundle.executablePath;
    if (!executable) {
        if (error) *error = loginError(@"无法取得应用可执行文件路径。");
        return NO;
    }
    NSDictionary* plist = @{
        @"Label": launchAgentLabel,
        @"ProgramArguments": @[executable, @"--launched-at-login"],
        @"RunAtLoad": @YES,
    };
    NSError* writeError = nil;
    if (![fm createDirectoryAtPath:launchAgentsDirectory() withIntermediateDirectories:YES attributes:nil error:&writeError]) {
        if (error) *error = writeError;
        return NO;
    }
    if (![plist writeToFile:path atomically:YES]) {
        if (error) *error = loginError(@"写入登录项配置失败。");
        return NO;
    }
    // 先卸载再加载，避免已加载时重复 load 报错；RunAtLoad 拉起的重复实例由 main 的单例守卫拦截。
    runLaunchctl(@[@"unload", path], nil);
    NSString* loadOutput = nil;
    const int status = runLaunchctl(@[@"load", path], &loadOutput);
    if (status != 0) {
        if (error) {
            NSString* detail = [loadOutput stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
            *error = loginError(detail.length ? [NSString stringWithFormat:@"加载登录项失败：%@", detail]
                                              : @"加载登录项失败。");
        }
        return NO;
    }
    return YES;
}

LoginItemStatus legacyStatus() {
    // 以 launchd 是否真的加载为准，不能只看 plist 文件是否存在。
    if (![NSFileManager.defaultManager fileExistsAtPath:launchAgentPlistPath()]) return LoginItemStatus::Disabled;
    return legacyIsLoaded() ? LoginItemStatus::Enabled : LoginItemStatus::Disabled;
}

// 升级到 macOS 13+ 后清理旧版遗留的 LaunchAgent plist，避免双重自启路径。
void cleanupLegacyPlistOnce() {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSString* path = launchAgentPlistPath();
        if ([NSFileManager.defaultManager fileExistsAtPath:path]) {
            runLaunchctl(@[@"unload", path], nil);
            [NSFileManager.defaultManager removeItemAtPath:path error:nil];
        }
    });
}
}

@implementation LoginItemService

- (LoginItemStatus)status {
    if (@available(macOS 13.0, *)) {
        cleanupLegacyPlistOnce();
        SMAppService* service = SMAppService.mainAppService;
        switch (service.status) {
            case SMAppServiceStatusEnabled: return LoginItemStatus::Enabled;
            case SMAppServiceStatusRequiresApproval: return LoginItemStatus::RequiresApproval;
            case SMAppServiceStatusNotRegistered:
            case SMAppServiceStatusNotFound: return LoginItemStatus::Disabled;
            default: return LoginItemStatus::Unknown;
        }
    }
    return legacyStatus();
}

- (BOOL)setEnabled:(BOOL)enabled error:(NSError**)error {
    if (@available(macOS 13.0, *)) {
        cleanupLegacyPlistOnce();
        SMAppService* service = SMAppService.mainAppService;
        NSError* registerError = nil;
        BOOL ok = enabled ? [service registerAndReturnError:&registerError]
                          : [service unregisterAndReturnError:&registerError];
        if (!ok && error) *error = registerError ?: loginError(enabled ? @"注册登录项失败。" : @"注销登录项失败。");
        return ok;
    }
    return legacySetEnabled(enabled, error);
}

@end
