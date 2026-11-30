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
// iOS 15.4.1 下拉搜索的 recipe 名公开资料无法确证，这里覆盖 knowledge 系列
// 全部变体（knowledgeBackground / ...Dark / ...Zoomed.descendantrecipe 等）。
static BOOL DDMIsTargetRecipe(NSString *name) {
    if (![name isKindOfClass:[NSString class]]) return NO;
    return [name containsString:@"homeScreenOverlay"] ||          // 负一屏（含 iPad 版）
           [name containsString:@"folderExpandedBackgroundHome"] || // 文件夹展开
           [name containsString:@"knowledge"];                      // 下拉搜索（全变体）
}

// 递归遍历 description，只改出现的 tintAlpha 数值，其余字段
// （blurRadius / backdropScale / zoom / tintColor / styles 等）原样保留。
// 下拉搜索的 descendantrecipe / 深色变体里 tintAlpha 层级与负一屏不同，
// 所以不再写死 baseMaterial.tinting.tintAlpha 这一条路径。
static id DDMRewriteTintAlpha(id obj, BOOL *changed) {
    if ([obj isKindOfClass:[NSDictionary class]]) {
        NSDictionary *dict = (NSDictionary *)obj;
        NSMutableDictionary *md = nil;
        for (NSString *key in dict) {
            id val = dict[key];
            if ([key isEqualToString:@"tintAlpha"] && [val isKindOfClass:[NSNumber class]]) {
                double transformed = DDMTransform(((NSNumber *)val).doubleValue, ddmOpacity);
                if (!md) md = [dict mutableCopy];
                md[key] = @(transformed);
                if (changed) *changed = YES;
            } else {
                id rewritten = DDMRewriteTintAlpha(val, changed);
                if (rewritten != val) {
                    if (!md) md = [dict mutableCopy];
                    md[key] = rewritten;
                }
            }
        }
        return md ? md : obj;
    }
    if ([obj isKindOfClass:[NSArray class]]) {
        NSArray *arr = (NSArray *)obj;
        NSMutableArray *ma = nil;
        for (NSUInteger i = 0; i < arr.count; i++) {
            id val = arr[i];
            id rewritten = DDMRewriteTintAlpha(val, changed);
            if (rewritten != val) {
                if (!ma) ma = [arr mutableCopy];
                ma[i] = rewritten;
            }
        }
        return ma ? ma : obj;
    }
    return obj;
}

static id DDMDescriptionWithAlpha(id desc) {
    if (![desc isKindOfClass:[NSDictionary class]] && ![desc isKindOfClass:[NSArray class]]) return desc;
    BOOL changed = NO;
    id result = DDMRewriteTintAlpha(desc, &changed);
    return changed ? result : desc;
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
        descs = DDMDescriptionWithAlpha(descs);  // descendantrecipe 的 tintAlpha 可能在这里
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
        descs = DDMDescriptionWithAlpha(descs);
    }
    return %orig(name, desc, descs);
}
%end
%end

// ---------- 下拉搜索压黑层（真正命中点） ----------
// 从 SpringBoardHome 二进制挖到的确切链路（iOS 15 同构，长期稳定）：
//   SBSearchBackdropView._materialView  ->  SBHomeScreenMaterialView
//   SBHomeScreenMaterialView.backgroundView  ->  SBDarkeningImageView
//   SBDarkeningImageView.brightness (double, kCAFilterColorBrightness 乘法滤镜)
// 下拉搜索背景的「模糊后压黑」就是这层 brightness（负数=压暗，0=不压暗）。
// 它跟 MTMaterialView 的 tintAlpha、字符串 recipe 都无关 —— 这就是之前
// recipe hook 和 overlay view hook 全部命空的原因。
//
// 只 hook SBDarkeningImageView（专用于压黑），不碰模糊层，
// 也不碰控制中心 / 通知 / 锁屏。以系统传入原值为锚点分段映射：
//   50%  -> 系统原值（精确还原）
//   100% -> 0.0    （不压暗，全透明）
//   0%   -> -1.0   （最暗，全黑）
// SDK 无这些类声明，前向声明 + 运行时判断，避免旧系统安全模式。
@interface SBDarkeningImageView : UIView
- (double)brightness;
- (void)setBrightness:(double)arg1;
@end
@interface SBHomeScreenMaterialView : UIView
@end
@interface SBSearchBackdropView : UIView
@end

static double DDMBrightnessTransform(double systemBrightness) {
    // kCAFilterColorBrightness: inputAmount ∈ [-1,1]，负值压暗、0 不压暗、正值提亮。
    // 系统下拉搜索传的是负值（约 -0.3~-0.5）。以系统原值为 50% 锚点。
    if (ddmOpacity >= 50.0) {
        // 50% -> 原值；100% -> 0.0（不压暗，全透明）
        double t = (ddmOpacity - 50.0) / 50.0;   // 0..1
        return systemBrightness * (1.0 - t);
    }
    // 0% -> -1.0（最暗，全黑）；50% -> 原值
    double t = (50.0 - ddmOpacity) / 50.0;       // 0..1
    return systemBrightness + (-1.0 - systemBrightness) * t;
}

// 只改下拉搜索那一层：SBDarkeningImageView 也用于主屏常态/负一屏/Widget，
// 全局 hook 会误伤已生效的界面。用「标记」限定：在 SBSearchBackdropView
// 布局时给它的 darkening view 打标记，setBrightness: 只认带标记的 view。
// 不用父链判断——setBrightness: 常在初始化（尚未入父链）时就被调用。
static char kDDMIsSearchDarkeningKey;
static char kDDMSystemBrightnessKey;
static char kDDMAppliedOnceKey;

static id DDMSafeIvarValue(id obj, const char *name) {
    if (!obj) return nil;
    Class cls = object_getClass(obj);
    while (cls) {
        Ivar iv = class_getInstanceVariable(cls, name);
        if (iv) return object_getIvar(obj, iv);
        cls = class_getSuperclass(cls);
    }
    return nil;
}

%group DDMSearchBackdrop

%hook SBSearchBackdropView
- (void)layoutSubviews {
    %orig;
    // _materialView (SBHomeScreenMaterialView).backgroundView (SBDarkeningImageView)
    id mv = DDMSafeIvarValue(self, "_materialView");
    if ([mv isKindOfClass:%c(SBHomeScreenMaterialView)]) {
        UIView *dark = ((UIView *(*)(id, SEL))objc_msgSend)(mv, @selector(backgroundView));
        if ([dark isKindOfClass:%c(SBDarkeningImageView)]) {
            objc_setAssociatedObject(dark, &kDDMIsSearchDarkeningKey, @(YES),
                                     OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            // 初始化阶段 setBrightness: 可能早于标记调用而漏掉。
            // 这里主动触发一次：读当前系统值并回调 setBrightness:（会走下面的 hook 变换）。
            // 用 once 标记防止 layout 反复调用导致叠加。
            if (!DDMIsNative() && !objc_getAssociatedObject(dark, &kDDMAppliedOnceKey)) {
                objc_setAssociatedObject(dark, &kDDMAppliedOnceKey, @(YES),
                                         OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                double cur = [(SBDarkeningImageView *)dark brightness];
                [(SBDarkeningImageView *)dark setBrightness:cur];
            }
        }
    }
}
%end

%hook SBDarkeningImageView
- (void)setBrightness:(double)arg1 {
    NSNumber *marked = objc_getAssociatedObject(self, &kDDMIsSearchDarkeningKey);
    if (![marked boolValue]) { %orig; return; }
    // 记住系统设置的原始亮度（变换前的值），供 layout 主动应用时使用
    objc_setAssociatedObject(self, &kDDMSystemBrightnessKey, @(arg1),
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (DDMIsNative()) { %orig; return; }
    %orig(DDMBrightnessTransform(arg1));
}
%end

%end

// ---------- 主屏 dimming window（下拉搜索背景变暗的主控制点） ----------
// SBUIController 持有 _homeScreenDimmingWindow，下拉搜索/负一屏/切换器返回主屏
// 时系统调 setHomeScreenDimmingAlpha:behaviorMode:completion: 驱动一层全屏压暗
// window。arg0 就是 dimming alpha（0=不压暗，1=全黑），正好对应滑块语义。
// 这是「桌面下拉搜索背景变暗」最直接的控制点，与 recipe / brightness 互补。
// 前向声明 + 运行时判断，避免链接错误 / 旧系统安全模式。
@interface SBUIController : NSObject
- (void)setHomeScreenDimmingAlpha:(CGFloat)arg0 behaviorMode:(NSInteger)arg1 completion:(id)arg2;
@end

%group DDMHomeDimming
%hook SBUIController
- (void)setHomeScreenDimmingAlpha:(CGFloat)arg0 behaviorMode:(NSInteger)arg1 completion:(id)arg2 {
    if (DDMIsNative()) { %orig; return; }
    %orig(DDMTransform(arg0, ddmOpacity), arg1, arg2);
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

    // 运行时判断 CoreMaterial 的 init 签名：两种 selector 各自独立 hook，
    // 不再二选一 —— 不同 recipe 可能走不同初始化器，二选一会漏掉下拉搜索。
    // 类或方法不存在时对应 group 不初始化，避免安全模式。
    Class cls = objc_getClass("MTRecipeMaterialSettings");
    if (cls) {
        if ([cls instancesRespondToSelector:
             @selector(initWithRecipeName:andDescription:descendantDescriptions:bundle:)]) {
            %init(DDMMaterialModern);
        }
        if ([cls instancesRespondToSelector:
             @selector(initWithRecipeName:andDescription:descendantDescriptions:)]) {
            %init(DDMMaterialLegacy);
        }
    }

    // 下拉搜索压黑层（SBDarkeningImageView）：类存在才 hook，避免旧系统安全模式。
    if (objc_getClass("SBDarkeningImageView")) {
        %init(DDMSearchBackdrop);
    }

    // 主屏 dimming window（下拉搜索背景变暗的主控制点）
    Class uiCtl = objc_getClass("SBUIController");
    if (uiCtl && [uiCtl instancesRespondToSelector:
                  @selector(setHomeScreenDimmingAlpha:behaviorMode:completion:)]) {
        %init(DDMHomeDimming);
    }
}
