# SIMRingtone · 探针版（iOS 15.3.1 / rootless）

目标机：iPhone 13 Pro Max，iOS 15.3.1，Dopamine 3.0.13（rootless，`/var/jb`）。
本包 **0 hook**：只读类名、方法名、SIM 槽位、来电时的 `TUCall` 属性。日志拿到手，再写真正的双卡铃声替换逻辑。

## 目录

```
SIMRingtone/
├── Makefile
├── control
├── Tweak.x                      ← 探针本体（纯只读，不 hook）
├── SIMRingtone.plist            ← filter，必须在工程根目录（Theos 认这个位置）
├── .github/workflows/build.yml   ← macOS runner 出 deb（保证 arm64e 新 ABI）
├── build.sh                      ← 本机有一键编译（mac / Linux）
├── pull-log.ps1                  ← 从手机拉日志
└── README.md
```

**filter plist 的位置有讲究**：Theos 只找工程根目录下的 `<TWEAK_NAME>.plist`，找到后自己装到 `/var/jb/Library/MobileSubstrate/DynamicLibraries/`。放进 `layout/` 会直接报
`You are missing a filter property list`，编译失败。


## 出一份 deb

### 路径 A（推荐）：GitHub Actions，macOS runner

唯一坑点：rootless 是 iOS 15+ 方案，**arm64e 必须用 iOS 14 起的新 ABI，而新 ABI 的 `ld64` 只有 Xcode 带**（Theos 官方 [Rootless 文档](https://theos.dev/docs/rootless) 写明：新 ABI 目前只能在 macOS 上编，Linux 上要用 allemande 或者 `oldabi` 依赖兜）。SpringBoard / InCallService 都是 arm64e 进程，只编 arm64 的 slice 注不进去（`incompatible architecture (have 'arm64', need 'arm64e')`）。

所以：把这个目录的内容当成仓库根 push 上去，Actions 里手动跑 `build-deb`，下载 artifacts 里的 `simringtone-deb`。

```bash
git init && git add . && git commit -m "probe"
git remote add origin git@github.com:<你>/<repo>.git
git push -u origin main
```

### 路径 B：WSL / Linux

```bash
git clone --recursive https://github.com/theos/theos.git ~/theos
git clone --depth 1 https://github.com/theos/sdks.git /tmp/sdks
mkdir -p ~/theos/sdks && cp -R /tmp/sdks/iPhoneOS15.6.sdk ~/theos/sdks/
sudo apt install -y make clang ldid dpkg fakeroot git  # dpkg-deb 打包要用
cd SIMRingtone && ./build.sh
```

Linux 上 `ARCHS` 里的 arm64e 会卡在链接阶段（old ABI / ld64 问题）。两条解法：

1. 装 [allemande](https://github.com/p0358/allemande) 做老 ABI 转换（再加设备的 `oldabi` 依赖）；
2. 先只为 arm64 编，确认逻辑没问题 —— 但装到 SpringBoard 上大概率不加载，别拿它当真机结论。

想省事就走路径 A。

### 路径 C：有 mac 的话

```bash
cd SIMRingtone && ./build.sh
```

`build.sh` 最后会 `dpkg-deb -c` 打一遍内容清单，**必须看到 `/var/jb/` 前缀**才算打包正确。

## 手机端：先清掉卡住的旧包

旧的 `com.mjh.simringtone`（还有上一版可能残留的 `com.yg.simringtone`）先清干净，否则 dpkg 状态不一致，Sileo 装不进去。SSH 或 NewTerm 里跑：

```bash
# 1) 强删（卡在 half-installed 状态必须加 --force-remove-reinstreq）
dpkg --purge --force-remove-reinstreq com.mjh.simringtone
dpkg --purge --force-remove-reinstreq com.yg.simringtone

# 2) 清残留文件
rm -f /var/jb/Library/MobileSubstrate/DynamicLibraries/SIMRingtone.dylib
rm -f /var/jb/Library/MobileSubstrate/DynamicLibraries/SIMRingtone.plist
rm -f /var/jb/var/lib/dpkg/info/com.mjh.simringtone.*
rm -f /var/jb/var/lib/dpkg/info/com.yg.simringtone.*

# 3) 修一次依赖状态
apt-get -f install

# 4) 刷新注入
sbreload
```

确认干净：

```bash
dpkg -l | grep -i simringtone      # 应该没有输出
ls /var/jb/Library/MobileSubstrate/DynamicLibraries/ | grep -i simringtone   # 应该没有输出
```

## 装 + 取日志

1. 把 deb 传进手机（AirDrop / Filza / `scp`），Sileo 打开安装，或者 `dpkg -i /var/mobile/.../xxx.deb`。
2. `sbreload`（或 `killall -9 SpringBoard`）。
3. 先确认已经注入：

```bash
ls -l /var/jb/Library/MobileSubstrate/DynamicLibraries/SIMRingtone.*
tail -40 /tmp/SIMRingtone.log     # 应该看到 PROBE READY
```

4. **两张卡各打一通进来**（每通响 5 秒以上，别一响就挂）。
5. 取日志回电脑：

```powershell
.\pull-log.ps1 -DeviceHost <手机IP>
```

或者直接 Filza 打开 `/tmp/SIMRingtone.log` 发出来。

日志优先写 `/tmp/SIMRingtone.log`（mobile 一定有写权限）；那条路开不了才退回 `/var/mobile/Library/Logs/SIMRingtone.log`，启动头里 `log path =` 那行会告诉你实际用的是哪个。

## 日志怎么读（下一步写逻辑要的 4 个数）

拿到日志后按这四段看，都对上就能动手写替换逻辑了：

| 段 | 找什么 | 用途 |
|---|---|---|
| `-- 3. 两路 SIM 的服务标识 --` | `slot 0000000100000001 / 0000000100000002` + carrier | 两张卡的稳定标识，配置里当 key |
| `[CT] kCTCallStatusChangeNotification` 系列 | 来电时到底发出哪几个通知、`object`/`userInfo` 里有没有卡信息 | 决定用通知驱动还是 hook 驱动 |
| `---- 来电快照 ----` 里的 `TUCall` 属性 | `service`、`provider`、`localSenderIdentityUUID`、`senderIdentityUUID`、`callUUID` | 哪一张卡打进来，两通电话这组值必然不同 |
| `-- 2. 关键类方法表 --` | `TLAlertConfiguration` / `TLAlertSystemAlertController` 的方法名 | 铃声标识在哪一步被读出来（下一步 hook 点） |

关键判据就一条：**两通电话（卡1 / 卡2）的 `---- 来电快照 ----` 里，哪个字段值不一样**。那个字段就是下一版的 hook key。如果 `TUCall` 那一段拿不到卡信息（iOS 15 上有可能），备选是 `CTTelephonyCenter` 通知里的 `userInfo`，再备选是把 filter 加上 `com.apple.mobilephone` 再复测一遍。

## 已知限制

- 探针在 `com.apple.InCallService` + `com.apple.springboard` 里各跑一次，日志按进程名（`[SpringBoard]` / `[InCallService]`）分得清。
- 类名清单可能几百行，属正常；单文件超 8MB 会自动清空重建。
- 不改任何系统文件、不写偏好、不 hook，卸载只删两个文件。
