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

// ---------- 下拉搜索压黑层兜底 ----------
// SDK 里没有 SBSearchBackdropView 声明，前向声明避免编译期找不到类。
@interface SBSearchBackdropView : UIView
@end

// iOS 15 下拉搜索时，SBSearchBackdropView 内的 MTMaterialView 用「整数 recipe」
// 渲染，不走上面的字符串 recipe 白名单，所以 recipe hook 命中不到。
// MTMaterialView 的压黑由 primaryOverlayView / baseOverlayView /
// secondaryOverlayView 这几个 UIView 叠层渲染；模糊层是独立的 _backdropView。
// 因此只改叠层背景色的 alpha —— 不碰模糊层，也不碰控制中心 / 通知 / 锁屏。
// 用 associated object 记住系统原始颜色，每次基于原值变换，避免反复叠加。
static char kDDMOverlayOrigColorKey;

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
    if (DDMIsNative()) return;

    id mv = DDMSafeIvarValue(self, "_materialView");
    if (![mv isKindOfClass:[UIView class]]) return;

    const char *overlayIvars[] = {
        "_primaryOverlayView", "_baseOverlayView", "_secondaryOverlayView"
    };
    for (int i = 0; i < 3; i++) {
        UIView *ov = DDMSafeIvarValue(mv, overlayIvars[i]);
        if (![ov isKindOfClass:[UIView class]]) continue;
        UIColor *bg = ov.backgroundColor;
        if (![bg isKindOfClass:[UIColor class]]) continue;

        UIColor *orig = objc_getAssociatedObject(ov, &kDDMOverlayOrigColorKey);
        if (![orig isKindOfClass:[UIColor class]]) {
            objc_setAssociatedObject(ov, &kDDMOverlayOrigColorKey, bg,
                                     OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            orig = bg;
        }
        CGFloat r = 0, g = 0, b = 0, a = 0;
        if (![orig getRed:&r green:&g blue:&b alpha:&a]) continue;

        double transformed = DDMTransform(a, ddmOpacity);
        UIColor *target = [UIColor colorWithRed:r green:g blue:b alpha:transformed];
        if (![bg isEqual:target]) {
            ov.backgroundColor = target;
        }
    }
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

    // 下拉搜索压黑兜底：类存在才 hook，避免旧系统安全模式。
    if (objc_getClass("SBSearchBackdropView")) {
        %init(DDMSearchBackdrop);
    }
}
