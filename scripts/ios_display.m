// Godot 的脚本层没有 NSProcessInfo。仅在系统通知时更新本进程的状态，
// 旧安装包加载同一份游戏资源时，Perf 仍可直接使用屏幕刷新率和帧间隔。
#import <UIKit/UIKit.h>
#include <stdlib.h>

@interface ApexDisplayStatus : NSObject
@end

@implementation ApexDisplayStatus
+ (void)load {
    NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
    for (NSNotificationName name in @[UIApplicationDidBecomeActiveNotification,
                                    NSProcessInfoThermalStateDidChangeNotification,
                                    NSProcessInfoPowerStateDidChangeNotification]) {
        [center addObserverForName:name object:nil queue:NSOperationQueue.mainQueue
                       usingBlock:^(NSNotification *notification) {
            NSProcessInfo *process = NSProcessInfo.processInfo;
            setenv("APEX_IOS_HOT", process.thermalState >= NSProcessInfoThermalStateSerious ? "1" : "0", 1);
            setenv("APEX_IOS_LOW_POWER", process.lowPowerModeEnabled ? "1" : "0", 1);
            NSInteger hz = UIScreen.mainScreen.maximumFramesPerSecond;
            setenv("APEX_IOS_HZ", @(hz).stringValue.UTF8String, 1);
        }];
    }
}
@end
