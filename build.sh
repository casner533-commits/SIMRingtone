#!/usr/bin/env bash
# 一键出 deb。在有 Theos 的 mac(推荐)或 Linux/WSL 上跑。
#   ./build.sh
# 产物: packages/com.mjh.simringtone_*_iphoneos-arm64.deb
set -euo pipefail

export THEOS="${THEOS:-$HOME/theos}"
cd "$(dirname "$0")"

if [ ! -d "$THEOS/makefiles" ]; then
  echo "找不到 Theos: THEOS=$THEOS"
  echo "装: git clone --recursive https://github.com/theos/theos.git ~/theos"
  exit 1
fi

echo "THEOS   = $THEOS"
echo "SDKs    ="; ls "$THEOS/sdks" 2>/dev/null || echo "  (空! 需要放 iPhoneOS15.6.sdk)"
echo "CC      = $(command -v clang || echo 无)"
echo

# rootful / rootless 之间切换必须先 clean, 否则会拿到旧对象文件
make clean >/dev/null 2>&1 || true
make package THEOS_PACKAGE_SCHEME=rootless FINALPACKAGE=1

deb=$(ls -1t packages/*.deb | head -1)
echo
echo "== 产物 =="
ls -l packages/
echo
echo "deb = $deb"
echo "校验 rootless 布局(必须看到 /var/jb 前缀):"
dpkg-deb -c "$deb" | sed -n '1,40p'
