#pragma once

#import <AppKit/AppKit.h>

NS_ASSUME_NONNULL_BEGIN

@protocol TemperatureMonitorAppProbe <NSObject>
- (nullable NSString*)statusItemTitle;
- (BOOL)hasStatusItem;
- (NSInteger)loginItemStatus;
@end

id<NSApplicationDelegate> makeTemperatureMonitorApp(NSUserDefaults* defaults);

NS_ASSUME_NONNULL_END
