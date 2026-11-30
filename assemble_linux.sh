#!/bin/bash
# 手工组装 rootless deb（Linux / Ubuntu CI 版）。
# 与 assemble.sh 逻辑一致，仅把 macOS 的 otool/lipo 换成 llvm 工具。
set -u

ROOT="$(pwd)"
STAGE="$ROOT/final_stage"
JB="$STAGE/var/jb"
DLIB_DIR="$JB/Library/MobileSubstrate/DynamicLibraries"
BUNDLE_DIR="$JB/Library/PreferenceBundles"
LOADER_DIR="$JB/Library/PreferenceLoader/Preferences"

rm -rf "$STAGE"
mkdir -p "$DLIB_DIR" "$BUNDLE_DIR" "$LOADER_DIR" "$STAGE/DEBIAN"

LIPO=$(command -v llvm-lipo || command -v llvm-lipo-14 || command -v lipo || true)
OBJDUMP=$(command -v llvm-objdump || command -v llvm-objdump-14 || true)
if [ -z "$LIPO" ]; then
  echo "::error::no lipo tool found (need llvm-lipo or llvm-lipo-14)"
  exit 1
fi
if [ -z "$OBJDUMP" ]; then
  echo "::error::no llvm-objdump found (need llvm-objdump or llvm-objdump-14)"
  exit 1
fi

arch_info() {
  "$LIPO" -info "$1" 2>&1
}

# 1) 主 tweak
DYLIB="$ROOT/.theos/obj/debug/DesktopDarkMask.dylib"
if [ ! -f "$DYLIB" ]; then echo "::error::missing dylib: $DYLIB"; exit 1; fi
echo "=== dylib 架构 ==="
AINFO=$(arch_info "$DYLIB")
echo "$AINFO" | while IFS= read -r line; do echo "::notice::[ARCH] $line"; done
# arm64e 校验：llvm-lipo 输出里必须带 "arm64e"，否则 A14 设备静默拒载
if ! echo "$AINFO" | grep -q "arm64e"; then
  echo "::error::dylib missing arm64e slice — will NOT inject into A14 SpringBoard."
  exit 1
fi
# rpath 校验：llvm-objdump 对 fat 二进制支持不稳定，先切出 arm64 薄片再读 load commands
THIN_DYLIB="$ROOT/.theos/obj/debug/DesktopDarkMask.thin-arm64.dylib"
"$LIPO" "$DYLIB" -thin arm64 -output "$THIN_DYLIB" >/dev/null 2>&1 || cp "$DYLIB" "$THIN_DYLIB"
OBJDUMP_RAW=$("$OBJDUMP" --macho -p "$THIN_DYLIB" 2>&1 || true)
RPATHS=$(echo "$OBJDUMP_RAW" | grep -F "/var/jb/usr/lib" || true)
if [ -z "$RPATHS" ]; then
  # 兜底：Mach-O 里的 rpath 是明文字符串，strings 也能可靠命中
  RPATHS=$(strings "$THIN_DYLIB" 2>/dev/null | grep -F "/var/jb/usr/lib" | head -n 1 || true)
fi
echo "::notice::[RPATH] $RPATHS"
if [ -z "$RPATHS" ]; then
  echo "::notice::[OBJDUMP_HEAD] $(echo "$OBJDUMP_RAW" | head -n 12 | tr '\n' ' ')"
  echo "::error::dylib missing LC_RPATH /var/jb/usr/lib"
  exit 1
fi
cp "$DYLIB" "$DLIB_DIR/" || exit 1
cp "$ROOT/DesktopDarkMask.plist" "$DLIB_DIR/" || exit 1

# 2) 设置面板 bundle
BUNDLE="$ROOT/.theos/obj/debug/DesktopDarkMaskPrefs.bundle"
if [ ! -d "$BUNDLE" ]; then echo "::error::missing bundle: $BUNDLE"; exit 1; fi
BUNDLE_SRC_EXEC="$BUNDLE/DesktopDarkMaskPrefs"
if [ ! -f "$BUNDLE_SRC_EXEC" ]; then echo "::error::missing bundle executable: $BUNDLE_SRC_EXEC"; exit 1; fi
echo "=== bundle 架构 ==="
BINFO=$(arch_info "$BUNDLE_SRC_EXEC")
echo "$BINFO" | while IFS= read -r line; do echo "::notice::[BUNDLE_ARCH] $line"; done
if [ -n "$LIPO" ] && ! echo "$BINFO" | grep -q "arm64e"; then
  echo "::error::bundle missing arm64e slice — 设置页会报已损坏或丢失必要的资源。"
  exit 1
fi
cp -R "$BUNDLE" "$BUNDLE_DIR/" || exit 1

# 3) PreferenceLoader 入口 + 图标
cp "$ROOT/layout/Library/PreferenceLoader/Preferences/DesktopDarkMask.plist" "$LOADER_DIR/" || exit 1
cp "$ROOT/layout/Library/PreferenceLoader/Preferences/DesktopDarkMask.png" "$LOADER_DIR/" || exit 1

# 4) control（不在 postinst 里 killall，注销时机交还用户；本插件设置页自带注销按钮）
cp "$ROOT/control" "$STAGE/DEBIAN/control" || exit 1
printf '\n' >> "$STAGE/DEBIAN/control"

# 5) 权限
chmod -R 755 "$STAGE/var"
find "$STAGE" -type f -exec chmod 644 {} \;
chmod 755 "$DLIB_DIR/DesktopDarkMask.dylib"
BUNDLE_EXEC="$BUNDLE_DIR/DesktopDarkMaskPrefs.bundle/DesktopDarkMaskPrefs"
if [ -f "$BUNDLE_EXEC" ]; then chmod 755 "$BUNDLE_EXEC"; fi

# 6) 打包
DEB_OUT="$ROOT/DesktopDarkMask.deb"
DPKG_ERR=$(dpkg-deb -b "$STAGE" "$DEB_OUT" 2>&1)
DPKG_RC=$?
echo "$DPKG_ERR" | while IFS= read -r line; do echo "::notice::[DPKGERR] $line"; done
if [ $DPKG_RC -ne 0 ]; then echo "::error::dpkg-deb failed rc=$DPKG_RC"; exit 1; fi

echo "=== 关键文件校验 ==="
LIST=$(dpkg-deb -c "$DEB_OUT")
for key in \
  "var/jb/Library/MobileSubstrate/DynamicLibraries/DesktopDarkMask.dylib" \
  "var/jb/Library/MobileSubstrate/DynamicLibraries/DesktopDarkMask.plist" \
  "var/jb/Library/PreferenceBundles/DesktopDarkMaskPrefs.bundle/DesktopDarkMaskPrefs" \
  "var/jb/Library/PreferenceBundles/DesktopDarkMaskPrefs.bundle/Info.plist" \
  "var/jb/Library/PreferenceBundles/DesktopDarkMaskPrefs.bundle/Root.plist" \
  "var/jb/Library/PreferenceLoader/Preferences/DesktopDarkMask.plist" \
  "var/jb/Library/PreferenceLoader/Preferences/DesktopDarkMask.png"; do
  if echo "$LIST" | grep -q "$key"; then
    echo "::notice::[OK] $key"
  else
    echo "::error::[MISSING] $key"
  fi
done
echo "DEB_SIZE=$(wc -c < "$DEB_OUT")"
