# ============================================================
# 桌面黑色遮罩透明度调节 — rootless (Dopamine) 编译配置
# ============================================================

TARGET := iphone:clang:latest:15.0
# iPhone 12 mini 是 A14（arm64e）；纯 arm64 dylib 会被 dyld 静默拒载，
# 必须编出 arm64 + arm64e 的 fat dylib。
ARCHS = arm64 arm64e

THEOS_PACKAGE_SCHEME = rootless

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = DesktopDarkMask
DesktopDarkMask_FILES = Tweak.x
DesktopDarkMask_CFLAGS = -fobjc-arc
DesktopDarkMask_LDFLAGS += -Wl,-rpath,/var/jb/usr/lib -Wl,-rpath,/var/jb/Library/Frameworks

include $(THEOS_MAKE_PATH)/tweak.mk

SUBPROJECTS += prefs
include $(THEOS_MAKE_PATH)/aggregate.mk

after-install::
	install.exec "killall -9 SpringBoard"
