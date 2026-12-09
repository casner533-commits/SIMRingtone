# SIMRingtone — 双卡分卡铃声 / iOS 15.x rootless
# 目标机: iPhone 13 Pro Max, iOS 15.3.1, Dopamine (rootless, /var/jb)

# SDK 15.6 / 最低部署 15.0。若本机 theos/sdks 里没有 iPhoneOS15.6.sdk,
# 把 15.6 换成 latest(会挑最新那个),或换成你实际下载的版本号。
TARGET := iphone:clang:latest:15.0

# iPhone 13 Pro Max = A15 = arm64e 系统进程,Two slices 都要。
ARCHS := arm64 arm64e

# 关键: rootless 打包前缀。命令行再传一次也安全(值相同)。
THEOS_PACKAGE_SCHEME := rootless

INSTALL_TARGET_PROCESSES = SpringBoard

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = SIMRingtone
SIMRingtone_FILES = Tweak.x
SIMRingtone_CFLAGS = -fobjc-arc -Wall -Wno-unused-function -Wno-deprecated-declarations
SIMRingtone_FRAMEWORKS = Foundation

include $(THEOS_MAKE_PATH)/tweak.mk

# 本探针版没有 %hook,也不需要 postinst。装完手动 respring 一次:
#   sbreload        (Dopamine / Procursus)
#   killall -9 SpringBoard
