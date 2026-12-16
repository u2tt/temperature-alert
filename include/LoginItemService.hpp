#pragma once

#import <Foundation/Foundation.h>

// 开机自启登录项的状态（RequiresApproval 为已登记但等待用户在系统设置中批准）。
enum class LoginItemStatus { Enabled, Disabled, RequiresApproval, Unknown };

@interface LoginItemService : NSObject
// 当前系统登录项实际状态（只读查询，不修改系统）。
- (LoginItemStatus)status;
// 启用或停用登录项。返回是否成功，失败时通过 error 返回原因。
- (BOOL)setEnabled:(BOOL)enabled error:(NSError**)error;
@end
