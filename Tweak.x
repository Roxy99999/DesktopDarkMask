//
//  桌面黑色遮罩透明度调节 — Tweak.x
//  iOS 15.4.1 / Dopamine (rootless) / iPhone 12 mini (A14 arm64e)
//
//  功能：调节桌面相关界面「背景模糊之后那层压黑遮罩」的透明度。
//        - 后台切换器 / App 开合转场：SBFluidSwitcherAnimationSettings 的 dimming alpha
//        - 负一屏 / 下拉搜索 / 文件夹展开：CoreMaterial recipe 的 tintAlpha
//  说明：只改压黑层，不碰 blurRadius 等模糊参数。
//
//  滑块语义：0% = 遮罩全黑，100% = 遮罩全透明，50% = 系统原生效果。
//  实现要点：50% 时完全不 hook、直接走系统原始值（不硬编码系统默认 alpha），
//            非 50% 时以系统传入的原值为锚点做分段线性映射。
//
//  作者：Roxy99999
//

#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#include <math.h>

static NSString *const kDomain = @"com.roxy.desktopdarkmask";
static BOOL ddmEnabled = YES;
static double ddmOpacity = 50.0;

static void DDMReloadPrefs(void) {
    CFPreferencesAppSynchronize((__bridge CFStringRef)kDomain);

    CFPropertyListRef rawEnabled = CFPreferencesCopyAppValue(
        CFSTR("enabled"), (__bridge CFStringRef)kDomain);
    if (rawEnabled && CFGetTypeID(rawEnabled) == CFBooleanGetTypeID()) {
        ddmEnabled = CFBooleanGetValue((CFBooleanRef)rawEnabled);
    } else {
        ddmEnabled = YES;
    }
    if (rawEnabled) CFRelease(rawEnabled);

    CFPropertyListRef rawOpacity = CFPreferencesCopyAppValue(
        CFSTR("opacity"), (__bridge CFStringRef)kDomain);
    if (rawOpacity && CFGetTypeID(rawOpacity) == CFNumberGetTypeID()) {
        double v = 50.0;
        if (CFNumberGetValue((CFNumberRef)rawOpacity, kCFNumberDoubleType, &v)) {
            if (v < 0.0) v = 0.0;
            if (v > 100.0) v = 100.0;
            ddmOpacity = v;
        }
    } else {
        ddmOpacity = 50.0;
    }
    if (rawOpacity) CFRelease(rawOpacity);
}

// 50%（或主开关关闭）= 完全走系统原逻辑，不改写任何值。
static BOOL DDMIsNative(void) {
    return !ddmEnabled || fabs(ddmOpacity - 50.0) < 0.01;
}

// 以系统原始 alpha 为锚点做分段线性映射：
//   0%   -> 1.0          遮罩全黑（不透明）
//   50%  -> systemAlpha  系统原生
//   100% -> 0.0          遮罩全透明
static double DDMTransform(double systemAlpha, double value) {
    if (value < 50.0) {
        double t = (50.0 - value) / 50.0;         // 0..1
        return systemAlpha + (1.0 - systemAlpha) * t;
    }
    double t = (value - 50.0) / 50.0;             // 0..1
    return systemAlpha * (1.0 - t);
}

// ---------- 后台切换器 / App 开合转场 ----------
// 只 hook setter：把系统写入的 dimming alpha 缩放后再存入，
// 这样后续无论系统从 ivar / getter / homeScreenDimmingAlphaForMode: 读取，
// 拿到的都是目标值，且不会出现 getter 与 mode 方法双重缩放。
%hook SBFluidSwitcherAnimationSettings
- (void)setDimmingAlphaInSwitcher:(double)arg1 {
    if (DDMIsNative()) { %orig; return; }
    %orig(DDMTransform(arg1, ddmOpacity));
}
- (void)setDimmingAlphaInApplication:(double)arg1 {
    if (DDMIsNative()) { %orig; return; }
    %orig(DDMTransform(arg1, ddmOpacity));
}
%end

// ---------- CoreMaterial recipe：负一屏 / 下拉搜索 / 文件夹展开 ----------
@interface MTRecipeMaterialSettings : NSObject
- (id)initWithRecipeName:(id)arg1 andDescription:(id)arg2 descendantDescriptions:(id)arg3 bundle:(id)arg4;
- (id)initWithRecipeName:(id)arg1 andDescription:(id)arg2 descendantDescriptions:(id)arg3;
@end

// 只匹配目标界面的 recipe 名；控制中心(modules)、通知中心(platters)、
// dock、锁屏(dashBoardPasscodeBackground) 等 recipe 都不会命中。
static BOOL DDMIsTargetRecipe(NSString *name) {
    if (![name isKindOfClass:[NSString class]]) return NO;
    return [name containsString:@"homeScreenOverlay"] ||          // 负一屏（含 iPad 版）
           [name containsString:@"folderExpandedBackgroundHome"] || // 文件夹展开
           [name containsString:@"knowledgeBackground"];            // 下拉搜索
}

// 只改 baseMaterial.tinting.tintAlpha，其余字段（blurRadius / backdropScale /
// zoom / styles 等）原样传入 %orig，由系统解析，天然保留原模糊效果。
static NSDictionary *DDMDescriptionWithAlpha(NSDictionary *desc) {
    if (![desc isKindOfClass:[NSDictionary class]]) return desc;
    NSDictionary *base = desc[@"baseMaterial"];
    if (![base isKindOfClass:[NSDictionary class]]) return desc;
    NSDictionary *tinting = base[@"tinting"];
    if (![tinting isKindOfClass:[NSDictionary class]]) return desc;
    NSNumber *origTint = tinting[@"tintAlpha"];
    if (![origTint isKindOfClass:[NSNumber class]]) return desc;

    double transformed = DDMTransform(origTint.doubleValue, ddmOpacity);

    NSMutableDictionary *mt = [tinting mutableCopy];
    mt[@"tintAlpha"] = @(transformed);
    NSMutableDictionary *mb = [base mutableCopy];
    mb[@"tinting"] = mt;
    NSMutableDictionary *md = [desc mutableCopy];
    md[@"baseMaterial"] = mb;
    return md;
}

// iOS 15（15.3.1/15.4.1）：4 参数版本
%group DDMMaterialModern
%hook MTRecipeMaterialSettings
- (id)initWithRecipeName:(id)name
          andDescription:(id)desc
   descendantDescriptions:(id)descs
                   bundle:(id)bundle {
    if (!DDMIsNative() && DDMIsTargetRecipe(name)) {
        desc = DDMDescriptionWithAlpha(desc);
    }
    return %orig(name, desc, descs, bundle);
}
%end
%end

// iOS 13/14 兼容：3 参数版本
%group DDMMaterialLegacy
%hook MTRecipeMaterialSettings
- (id)initWithRecipeName:(id)name
          andDescription:(id)desc
   descendantDescriptions:(id)descs {
    if (!DDMIsNative() && DDMIsTargetRecipe(name)) {
        desc = DDMDescriptionWithAlpha(desc);
    }
    return %orig(name, desc, descs);
}
%end
%end

%ctor {
    DDMReloadPrefs();
    CFNotificationCenterAddObserver(
        CFNotificationCenterGetDarwinNotifyCenter(),
        NULL,
        (CFNotificationCallback)DDMReloadPrefs,
        CFSTR("com.roxy.desktopdarkmask/prefschanged"),
        NULL,
        CFNotificationSuspensionBehaviorDeliverImmediately);

    %init;  // SBFluidSwitcherAnimationSettings（默认 group）

    // 运行时判断 CoreMaterial 的 init 签名，两种 selector 兜底，
    // 类或方法不存在时对应 group 不初始化，避免安全模式。
    Class cls = objc_getClass("MTRecipeMaterialSettings");
    if (cls && [cls instancesRespondToSelector:
                @selector(initWithRecipeName:andDescription:descendantDescriptions:bundle:)]) {
        %init(DDMMaterialModern);
    } else if (cls && [cls instancesRespondToSelector:
                       @selector(initWithRecipeName:andDescription:descendantDescriptions:)]) {
        %init(DDMMaterialLegacy);
    }
}
