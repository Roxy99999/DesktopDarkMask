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
#include <string.h>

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

static id DDMSafeIvarValue(id obj, const char *name) {
    if (!obj) return nil;
    Class cls = object_getClass(obj);
    while (cls) {
        Ivar iv = class_getInstanceVariable(cls, name);
        if (iv) {
            // 只把「对象类型」ivar 当 id 读；若 iOS 15 把它改成基本类型，
            // object_getIvar 会把标量当指针返回，后续 isKindOfClass 直接崩。
            const char *type = ivar_getTypeEncoding(iv);
            if (!type || type[0] != '@') return nil;
            return object_getIvar(obj, iv);
        }
        cls = class_getSuperclass(cls);
    }
    return nil;
}

// 运行时校验 setBrightness: 的真实签名：
// 必须存在且是 void + double 参数（编码 "v@:d"）。
// 若方法不存在，Logos 的 %orig 会调到不存在的 IMP；
// 若参数是 float（"v@:f"），读 double 寄存器会拿到垃圾值。两种情况都会让
// SpringBoard 崩溃进安全模式，所以不满足就整组跳过 hook。
static BOOL DDMHasValidBrightnessSetter(Class cls) {
    if (!cls) return NO;
    Method m = class_getInstanceMethod(cls, @selector(setBrightness:));
    if (!m) return NO;
    const char *enc = method_getTypeEncoding(m);
    if (!enc) return NO;
    // 编码形如 v@:d —— 返回 void，第 4 位是 double 参数
    return enc[0] == 'v' && strchr(enc, 'd') != NULL;
}

%group DDMSearchBackdrop

%hook SBSearchBackdropView
- (void)layoutSubviews {
    %orig;
    // 只读 ivar，不发 backgroundView 消息：该 getter 是我从 iOS 14.8 二进制推断的，
    // iOS 15.4.1 上未必存在，直接 objc_msgSend 会抛异常导致 SpringBoard 崩溃进安全模式。
    id mv = DDMSafeIvarValue(self, "_materialView");
    if ([mv isKindOfClass:%c(SBHomeScreenMaterialView)]) {
        id dark = DDMSafeIvarValue(mv, "_backgroundView");
        if ([dark isKindOfClass:%c(SBDarkeningImageView)]) {
            objc_setAssociatedObject(dark, &kDDMIsSearchDarkeningKey, @(YES),
                                     OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            // 不主动读/写 brightness：它是 double 还是 float 在不同 iOS 版本可能不同，
            // 主动回调会用错 ABI；而且 layout 每次都会进来，主动设置还会重复叠加。
            // 下拉搜索时系统会自己调 setBrightness:，那时标记已存在，hook 会正常变换。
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

// ---------- 关于主屏 dimming window ----------
// 曾尝试 hook SBUIController 的 setHomeScreenDimmingAlpha:behaviorMode:completion:，
// 但该方法签名是从二进制字符串推断的，参数类型一旦与实际不符，替换 IMP 后
// %orig 传参错位会直接让 SpringBoard 崩溃进安全模式。已移除，
// 下拉搜索改由上面已确认的 SBDarkeningImageView.brightness 单独控制。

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

    // 下拉搜索压黑层：类存在 + setBrightness: 签名确认为 double 才 hook。
    // 任一不满足就整组跳过，宁可这一处不生效，也不能让 SpringBoard 进安全模式。
    Class darkCls = objc_getClass("SBDarkeningImageView");
    Class searchCls = objc_getClass("SBSearchBackdropView");
    if (darkCls && searchCls && DDMHasValidBrightnessSetter(darkCls)) {
        %init(DDMSearchBackdrop);
    }
}
