# AntiMark Guard（防标记模块）v0.1.10

一个**默认纯手动 Action、默认 dry-run、默认未绑定任何应用**的 KernelSU / Magisk / APatch 模块，包含三部分：

项目仓库：<https://github.com/JiejueAwA/AntiMark-Guard>  
最新 Release：<https://github.com/JiejueAwA/AntiMark-Guard/releases/latest>

1. **应用私有文件白名单清理**：按 `/data/adb/antimark/rules/<包名>.rules` 中的相对路径/glob 先备份、再删除；可恢复。
2. **系统新增残留扫描**：对 `/data/mediadrm` 与 `/mnt/vendor/persist` 做“基线对比”，只清理基线之后新增的安全范围内的普通文件。
3. **设备标识符轮换**：手动 Action 时记录轮换前的标识符，生成新的 SN、IMEI/MEID、`ro.boot.cpuid`、旧式 Android ID、蓝牙地址、小米 UUID 和每应用 Android ID，做历史去重；支持运行时属性热更新、settings 值即刻持久化、Android ID 下次开机加载，以及可编辑的标识符模板。

> [!IMPORTANT]
> 这不是通用“解封/过检测”工具。它不保证清除服务端标记，也不保证所有反作弊看到的值一致。系统级残留和 IMEI 属性覆盖都有明确边界，详见下文；任何真实清理前请先看 dry-run 日志并保留备份。

## 清理范围与安全边界

### 应用私有文件

- 只处理 `/data/user/<数字用户ID>/<包名>`（主用户、分身/工作资料用户）。
- 只按白名单规则处理；不允许绝对路径、`..`、把第一段目录名写成通配符。
- 直接匹配到的符号链接跳过；穿过符号链接逃出应用目录的路径跳过；规则中的目录内符号链接只随目录备份/删除链接本身，不跟随目标。
- 目标包仍在运行时，Action 拒绝执行。

### 系统新增残留（v0.1.2 新增）

| 位置 | 允许被扫描/清理的内容 | 明确不动的内容 |
|---|---|---|
| `/data/mediadrm` | 基线之后**新增的普通文件**（可位于该目录任意子目录） | 基线中已有的文件；符号链接、目录本身 |
| `/mnt/vendor/persist` | 仅**直接位于该目录顶层的、新增的普通文件** | 所有子目录及其内容；已存在文件；`wlan_mac.bin` 永不当候选；符号链接 |

实现方式是**基线快照**而不是 `rm -rf` 整个目录：

- 第一次 Action（或运行 `reset-baseline` 后的下一次 Action）只记录当时的普通文件路径基线，并报告已初始化；**不会在首次 Action 删除系统目录中已有的任何文件**。
- 之后的 Action 对比当前文件与基线，只把新增文件加入候选；只有 `DRY_RUN=0` 且备份成功后才会删除。
- `/mnt/vendor/persist` 的子目录在测试机上包含相机校准、音频校准、指纹/支付/DRM 密钥、传感器校准、射频/基带数据等（例如 `camera/`、`audio/`、`data/`、`goodix/`、`sensors/`、`rfs/`、`secnvm/` 等）。代码**不会遍历这些子目录**，也不会删除其中的新增文件。若游戏残留恰好落在这些子目录中，本模块不会自动清；请人工复核后自行决定。
- `/data/mediadrm` 在测试机上是空的；如果以后 OTA/安装 DRM 相关应用后产生了正常的 Widevine/DRM 文件，它们会被当成“新增文件”。在启用真实删除前先保持 `DRY_RUN=1` 看候选，确认正常系统文件已进入基线的办法是清理前运行 `reset-baseline`，或者把这些情况纳入你自己的风险判断。
- `/persist` 在测试机上不存在；本模块处理的是实际挂载的 `/mnt/vendor/persist`。

### 设备标识符：做到什么，不做到什么

| 标识 | 本模块的处理 | 生效时间 | 边界 |
|---|---|---|---|
| SN | 默认覆盖 `ro.serialno`、`ro.boot.serialno`、`ro.ril.oem.psno`（以及若存在则 `vendor.gsm.serial`、`persist.radio.serialno`，由 `IDENTITY_PROPS` 选择）；默认按厂商选择小米/欧加真/通用模板 | `resetprop -n` 立即热覆盖；重启后由 `post-fs-data.sh` 重新应用 | 仅内存属性；不改硬件/分区/内核或 modem 真实序列号；不同厂商/系统版本接受格式可能不同 |
| IMEI / MEID | 用 `resetprop -n` 覆盖设备上存在的 3 组属性：9 个 IMEI1 属性、5 个 IMEI2 属性、4 个 MEID 属性 | 同 SN，热覆盖并开机重新应用 | **仅属性层尽力而为**；不写 EFS/modem/分区，不保证 `TelephonyManager`、RIL、基带返回的值改变；真正的物理 IMEI/MEID 不变；**不会因此改变系统设置页或 `*#06#` 显示的 IMEI/MEID** |
| `ro.boot.cpuid` | 用 `resetprop -n` 覆盖 `ro.boot.cpuid`（测试机格式 `0x` + 8 位十六进制） | 热覆盖并开机重新应用 | 仅该属性；不改 `ro.build.id` / `ro.build.fingerprint` 等构建指纹 |
| 每应用 Android ID | 修改 `/data/system/users/<uid>/settings_ssaid.xml` 中每个包的 SSAID 行（`value` 与 `defaultValue`） | **Action 先暂存，下次开机 `post-fs-data` 阶段写入，再由 Android 加载**；不是当前进程热更新 | 只对选择包生效；不修改 `settings_ssaid.xml` 的 `userkey` 行；测试时只在合成文件上验证，没有动真的系统 SSAID 文件 |
| settings 数据库标识符 | `settings secure android_id`、`secure bluetooth_address`、`global extm_uuid`、`system key_mqs_uuid`（本机实际存在且非 `null` 的项） | `settings put` 立即写入并持久化；重启后由设置数据库继续生效 | 仅主用户/当前命令用户；缺失或为 `null` 的项自动跳过；`bluetooth_address` 只是设置值，未必改变实际蓝牙 MAC，UUID 类服务是否实时读取也不保证 |
| OAID / VAID 文件、`ad_aaid`、`gcbooster_uuid`、Widevine 等 | 不处理 | — | 测试机上 `ad_aaid` / `gcbooster_uuid` 为 `null`；OAID/VAID 持久化文件带二进制长度头，原分析脚本的直接写 16 字节方式会破坏格式，本模块不照搬 |

> [!WARNING]
> [!CAUTION]
> **v0.1.8 小米系硬保护（小米 10 Pro 实测）**：在小米 10 Pro 上开启 `IDENTITY_ENABLE=1` 且 `IDENTITY_ROTATE_IMEI=1` 后，重启时 modem 报 `CRITICAL_DATA_CHECK_FAILE`，内核 `errimei_dev` 报 “the NV has been destroyed, should restart to recovery”，手机在第二屏自动重启并进入 recovery。恢复方法是关闭身份覆盖（`IDENTITY_ENABLE=0`）、创建 `/data/adb/antimark/identity_disabled`、把 `/data/adb/antimark/identities/original_ssaid/0/settings_ssaid.xml` 还原到 `/data/system/users/0/settings_ssaid.xml`，之后即可正常开机。**小米系不能动 IMEI**；v0.1.7 先把默认值改为 `0`，v0.1.8 进一步加硬保护：检测到 Xiaomi/Redmi/POCO 品牌时，即使旧 `config.conf` 仍写 `IDENTITY_ROTATE_IMEI=1`，运行时也会强制置 `0`，不会覆盖 IMEI/MEID 属性。SN（含 `ro.ril.oem.psno`）仍可自由轮换。
>
> **设置页与 `*#06#` 的显示边界（v0.1.9 重点说明）**：实测小米 10 Pro 的 `*#06#` 对话框里 S/N 来自属性 `ro.ril.oem.psno`（不是 `ro.serialno`）；v0.1.6 已把它加入默认 SN 属性组。v0.1.9 在小米 10 Pro 上实测：Action 后重新打开 `*#06#` 就能看到新 SN；重启后 3 个 SN 属性（`ro.serialno` / `ro.boot.serialno` / `ro.ril.oem.psno`）仍保持新值，`*#06#` 仍显示新 SN，IMEI1/IMEI2 保持原值。但拨号 `*#06#` 和系统“关于手机”里的 **IMEI/MEID** 由电话服务向调制解调器/基带查询，不是读取 `persist.radio.imei*`、`ro.ril.oem.*` 这些属性。因此本模块的 Action 即使已覆盖这些属性并重启，**`*#06#` 和设置里的 IMEI/MEID 仍会显示原机值**；这是现有纯 root 脚本模块的能力边界，不是 bug。若要那些入口显示假 IMEI，需要额外构建并启用 LSPosed/Zygisk 层来 hook `TelephonyManager`（而且通常必须覆盖电话/拨号器进程，单独 hook 设置页可能仍无效）；本版本**不包含**该 hook，也不会通过修改基带/EFS 改真实 IMEI。SN、Android ID 等若系统入口读取对应属性/SSAID，则重启后可能看到新值；不同 ColorOS/MIUI 版本的“序列号”来源可能不同，需实测确认。magic mount 可以替换只读的 `build.prop`，但它仍只是改变系统属性，不会让电话服务返回假 IMEI。

IMEI/MEID 属性分组（写死在核心脚本中；不存在的属性自动跳过）：

- IMEI1：`persist.radio.imei`、`persist.radio.imei1`、`persist.vendor.radio.imei`、`persist.vendor.radio.imei1`、`ro.ril.oem.imei`、`ro.ril.oem.imei1`、`ro.vendor.oem.imei`、`ro.vendor.oem.imei1`、`ro.ril.miui.imei0`
- IMEI2：`persist.radio.imei2`、`persist.vendor.radio.imei2`、`ro.ril.oem.imei2`、`ro.vendor.oem.imei2`、`ro.ril.miui.imei1`
- MEID：`persist.radio.meid`、`persist.vendor.radio.meid`、`ro.ril.oem.meid`、`ro.vendor.oem.meid`

> [!WARNING]
> 改 IMEI 属性可能被部分应用视为环境异常；真实基带 IMEI 并没有变，依赖 `TelephonyManager`/RIL 的检测可能仍看到旧值，从而出现“属性值与实际值不一致”。不要把它当作改串工具。本模块**不写任何持久分区**；重启或 `identity-restore` 会把这些运行时属性恢复为原值。
>
> 同样没有采纳分析样本里的 `ro.build.id` / `ro.build.fingerprint` 改写和 `/sys` bind mount（主板序列号、WiFi MAC）；前者影响系统/完整性判断，后者涉及挂载与网络设备风险。`ro.boot.cpuid` 与 `settings` 数据库标识符则已按设备实际格式实现并纳入快照/恢复。

### SN / MEID 生成规则（v0.1.4）

`SERIAL_SCHEME` 默认 `auto`，按 `ro.product.*` 品牌和原始 SN 形态选择模板；也可显式设 `xiaomi`、`oplus`、`oplus_wiped`、`generic`：

- **小米/Redmi/POCO**（`serial_xiaomi.template`）：`{DEC:5}/{ALNUMU:9}`，例如形状 `44793/F3WE03275`。前 5 位数字、`/`、后 9 位大写字母数字；**斜杠是必需格式**。
- **OPPO/Realme/OnePlus 原机样式**（`serial_oplus.template`）：`3B{ALNUMU:14}`，例如形状 `3B165M00HK900000`、`3B66B1003VB00000`。固定 `3B` 开头、共 16 位大写字母数字。
- **OPPO/Realme/OnePlus 被格机后的 8 位样式**（`serial_oplus_wiped.template`）：默认 `{ALPHAU:5}{DEC:3}`（前 5 位大写字母 + 后 3 位数字；按你的描述实现，可自行改成别的 8 位组合）。`auto` 检测到欧加真品牌且原始 SN 为 8 位字母数字时使用该模板。
- **通用/未知品牌回退**（`serial.template`）：默认 `{HEX:8}`。
- **MEID**（`meid.template`）：默认 `{DEC:14}`，即 14 位纯数字（不再使用十六进制模板）。
- 在测试机（Xiaomi Mi 10 Pro）上，`auto` 检测为 Xiaomi，生成结果符合 `^[0-9]{5}/[A-Z0-9]{9}$`；`oplus` 明确设为 16 位样式时符合 `^3B[A-Z0-9]{14}$`；`oplus_wiped` 符合 `^[A-Z]{5}[0-9]{3}$`；`generic` 符合 8 位大写十六进制。四种模式都已在设备侧测试通过。

### 蓝牙 MAC 轮换（v0.1.9 可选，默认关闭）

`IDENTITY_ROTATE_BT_MAC=1` 时，Action 会生成合法的本地管理单播 6 字节 MAC，写入 `/data/vendor/mac_addr/bt.mac`，然后关闭再打开蓝牙使系统采用新地址；重启时原厂 `vendor.nv_mac` 会先把该文件刷回硬件值，所以 v0.1.9 的 `service.sh` 会启动一次性后台 worker，等 `sys.boot_completed=1` 后再次写入并重启蓝牙。`identity-restore` 会用 `bt_mac_original.bin` 还原原地址并删除状态。

实测（Mi 10 Pro）：Action 后 `dumpsys bluetooth_manager` 的 `Address` 从原值变为新值；重启并等 worker 完成后仍为新值；SN 与 Android ID 同时保持。该功能**只改蓝牙控制器地址文件**，不写 modem/EFS、不碰 `/mnt/vendor/persist`，可能使已有蓝牙配对失效。它**不改变 Wi-Fi MAC**：实测覆盖 `/data/vendor/mac_addr/wlan.mac` 后开关 Wi-Fi，`wlan0` 地址未改变（当前系统按网络使用随机 WLAN MAC）。`settings secure bluetooth_address` 的旧式值仍受 Android 15 `Failed transaction` 问题影响，未纳入本次验证。

## 实机测试记录（2026-12-18）

测试机：Xiaomi Mi 10 Pro（`cmi`），Android 15 / SDK 35，`arm64-v8a`，SukiSU Ultra 3.1.8（KernelSU），`/data/adb/ksu/bin/resetprop` 可用；王者荣耀 `com.tencent.tmgp.sgame` 12.1.1.1 已安装但本模块**没有读取或修改它的数据内容**。

- 合成数据测试，共 **349 项全部通过**：
  - 文件清理/手动触发/安全防护：63 项
  - 可选 watcher：17 项
  - 系统残留基线扫描/保护/恢复：57 项
  - 标识符轮换/历史去重/模板/SN 厂商规则/Android ID 跨用户合成复制文件/恢复：212 项
- 测试夹具都在 `/data/local/tmp`。系统残留测试使用测试目录覆盖，不触碰真实 `/data/mediadrm`、`/mnt/vendor/persist` 内容。Android ID 测试使用合成 `settings_ssaid.xml` 和 `ANTIMARK_TEST_USERS_DIR`，真实 `/data/system/users/0/settings_ssaid.xml` 的大小和修改时间保持原样（3952 字节，`2026-12-03 18:41`）。settings 标识符使用测试 shim，不读写真实 settings 数据库。
- 标识符测试真实修改了 SN、IMEI/MEID 和 `ro.boot.cpuid` 运行时属性，并验证：
  - 3 组 IMEI/MEID 属性组内一致、组间不同，IMEI 15 位且 Luhn 合法；
  - 两次连续 Action 生成的 SN/IMEI/MEID/cpuid/Android ID 以及 settings 标识符均不重复；
  - 模拟重启（先直接恢复原属性，再运行 `boot`）后应用已保存的属性覆盖并写入暂存的 Android ID 行；
  - `identity-restore` 后所有 21 个实际存在的运行时属性与原始值一致，4 个 settings 标识符恢复为原测试值，合成 SSAID 文件逐字节恢复；
  - 固定模板重复使用会被拒绝且不会部分应用。
  - 测试结束核对 `ro.serialno` 与 ADB 硬件序列号一致。
- 真实安装历史：
  - v0.1.0 通过 `ksud module install` → 重启一次 → 模块激活、`action=true`、watcher 运行已实机验证；
  - v0.1.1 改为默认 `WATCH=0` 手动 Action；
  - v0.1.2 成品包通过 `ksud` 安装到待激活目录验证：权限正确、默认 `action.sh` 对真实目录只初始化基线（`/data/mediadrm` 0 个文件；`/mnt/vendor/persist` 顶层 1 个普通文件 `wlan_mac.bin`）且报告 `nothing to clean`、默认 `service.sh` 立即退出且无 watcher、无备份；随后清理了模块占位目录、状态和临时文件。**本轮没有再次重启设备**，因此 v0.1.2 的 `post-fs-data` 实际开机时序未在真实重启中验证；`boot` 路径已在测试用合成目录中验证。
  - v0.1.3 参考外部分析脚本扩充了 `ro.boot.cpuid` 和 4 个 settings 标识符，同时保留本模块的格式校验、原子写入、去重和原值快照；成品包通过 `ksud` 安装到待激活目录验证了权限、11 个模板文件（10 个模板 + 说明）、默认 Action/Service 后已清理，未再次真实重启。当时由设备侧 195 项 identity 测试覆盖。
  - v0.1.4 按给定样例加入厂商 SN 规则：Xiaomi `{DEC:5}/{ALNUMU:9}`、欧加真原机样式 `3B{ALNUMU:14}`、欧加真格机 8 位样式 `{ALPHAU:5}{DEC:3}`、通用 `{HEX:8}`；MEID 改为 14 位纯数字。identity 测试扩展到 212 项（合计 349 项）并全部通过；成品包通过 `ksud` 待激活安装验证了权限、14 个模板文件（13 个模板 + 说明）及默认 Action/Service 后已清理，未再次真实重启。
  - v0.1.5 仅增加 GitHub Release 更新源/发布工具链并提升版本号；清理与标识符行为未变，运行时测试沿用 v0.1.4 的 349 项通过结果（本轮设备未连接，未重跑最终 v0.1.5 的设备测试）。v0.1.5 已通过 GitHub Actions 发布：<https://github.com/JiejueAwA/AntiMark-Guard/releases/tag/v0.1.5>；实测 `releases/latest/download/update.json` 返回 200 且指向该版本的 zip/changelog，远程 zip 的 24 个文件内容与本地构建一致（Actions 重打包的 zip SHA-256 为 `9c01633ae95243c609c67a96dea43107362e004e7fe1cacc35de0a36510f76a4`，以 Release 的 `SHA256SUMS` 为准）。
  - v0.1.6 将作者改为 `d3Ck`，版本号/更新源升到 `v0.1.6` / `versionCode 7`，并把 MIUI `*#06#` 实测的 S/N 来源属性 `ro.ril.oem.psno` 加入 SN 白名单与默认值。其余运行时行为沿用 v0.1.4 的 349 项测试结果；v0.1.6 未重跑设备测试（设备在验证中途被用户断联）。测试机上 Action 成功轮换了 21 个属性并暂存 36 行 Android ID，但发现真实 settings 写入返回 `Failed transaction`、尚未修复；当时也未执行 `identity-restore`，测试机的配置/身份/临时文件处于测试中间态，恢复步骤见交付说明。此版本没有加入 `*#06#`/设置页 IMEI 的 LSPosed/Zygisk hook；新连接的 OnePlus PHP110 没有 root（`su` 不存在、`ro.debuggable=0`），未在其上刷装或测试，也未改动该手机。
  - v0.1.7 将 `IDENTITY_ROTATE_IMEI` 默认改为 `0`，避免小米 10 Pro 上 IMEI/MEID 属性覆盖触发 modem/errimei 保护而重启到 recovery；同时补充事故说明与恢复方法。没有新增后端测试；此前 349 项结果仍来自 v0.1.4，v0.1.5–v0.1.7 均未完整重跑设备测试。真实 settings 写入 `Failed transaction` 仍是已知未修复问题。
  - v0.1.8 增加小米系品牌硬保护，强制关闭 IMEI/MEID 属性轮换（不依赖旧配置里的值）；SN/Android ID 轮换保持可用。仍沿用既有测试结果，未在断联后的手机上重装/重跑。
  - v0.1.9 实测（Mi 10 Pro）：安全配置 `IDENTITY_ROTATE_IMEI=0`、`IDENTITY_ROTATE_SETTINGS_IDS=0`、`IDENTITY_ROTATE_CPUID=0`、`IDENTITY_ROTATE_ANDROID_ID=1`、`IDENTITY_ROTATE_BT_MAC=1`；Action 返回 rc=0，仅轮换 3 个 SN 属性、暂存 36 行 Android ID、应用 1 个蓝牙 MAC，未触碰 IMEI/MEID。Action 后及重启后 `*#06#` 均显示新 SN；重启后 `sys.boot_completed=1`，3 个 SN 属性恢复应用，Android ID 在开机写入，boot worker 将蓝牙地址写为 `E6:0E:7D:89:1B:69` 且 `dumpsys bluetooth_manager` 已确认；IMEI1/IMEI2 仍为原值。设备的 v0.1.8 阶段 recovery 事故由 IMEI 属性覆盖触发，v0.1.9 未再出现。仍未完成旧 settings 标识符的原值还原（`Failed transaction`），快照保留中。
  - v0.1.9 实测（OnePlus PHP110，Android 15，ColorOS，SukiSU root）：`SERIAL_SCHEME=auto` 生成 `^3B[A-Z0-9]{14}$` 的 SN；Action 返回 rc=0，只应用 `ro.serialno` / `ro.boot.serialno` 两个 SN 属性（本机不存在 `ro.ril.oem.psno`），暂存 12 行 Android ID。手动输入 `*#06#` 后，“设备身份码”显示新 SN，IMEI1/IMEI2/MEID 保持原值；重启后 `sys.boot_completed=1`，新 SN 仍在，12 行 Android ID 已写入，手机正常。**IMEI 软改测试**：本机没有任何 IMEI/MEID 属性；把 `IDENTITY_ROTATE_IMEI` 设为 1 后 Action 仍只应用 2 个 SN 属性；又手动用 `resetprop` 创建 `persist.radio.imei`/`imei1`/`imei2`/`meid` 内存属性并写入合法测试值，重新输入 `*#06#` 后 IMEI1/IMEI2/MEID 仍是原值。结论：OnePlus PHP110 的 `*#06#` 不读这些属性，当前属性型模块不能软改 IMEI；要改只能走用户态 Telephony hook（LSPosed/Zygisk），不能靠 build.prop/magic mount。测试后已删除这些内存属性并把 `IDENTITY_ROTATE_IMEI` 改回 0。
  - **挂载/system.prop 实测（OnePlus，2026-12-19）**：临时新建一个只带 `system.prop` 的 KernelSU 模块，在开机早期注入 14 个 IMEI/MEID 属性；重启后 `getprop` 确认这些属性已全部为合法测试值。再次手动输入 `*#06#`，IMEI1/IMEI2/MEID 仍显示原机值，只有 SN 是新值。随后删除临时模块并重启，IMEI/MEID 属性数量回到 0，手机正常。另有静态证据：`/product/priv-app/Contacts/Contacts.apk` 的 dex 包含 `getImei`、`getMeid`、`TelephonyManager` 等调用，但没有 `persist.radio.imei`、`ro.ril.oem.imei` 等属性名。结论：挂载 `system.prop`/`build.prop` 和 resetprop 属同一层，不能改变这类设备的 `*#06#` IMEI；必须做应用/框架层（APK overlay 或 LSPosed/Zygisk）hook 才有机会。

  - OnePlus Pad OPD2407（Android 16 / ColorOS 16，SukiSU）实测：模块能正常 Action（rc=0），但默认 `IDENTITY_ENABLE=0`，所以直接点 Action 不会改身份。临时开启 SN+Android ID 后，Action 成功应用 2 个 SN 属性和暂存 5 行 Android ID；然而平板 `*#06#` 只显示 SN（没有 IMEI/MEID），并把 `ro.serialno`/`ro.boot.serialno` 改成 `3B...` 后仍显示原 19 位 `L632...` 工厂 SN，说明它不读这两个属性。`persist.sys.oplus.serialno` 为空，临时填测试值后 `*#06#` 仍不变；该值在 `/data/vendor` 等常见数据文件中也找不到，推测由 OPlus 设备/电话服务从工厂数据返回。平板没有 IMEI/MEID 属性。测试后已 `identity-restore` 并用备份恢复 `IDENTITY_ENABLE=0` 原配置；Android ID 的平板重启应用路径因恢复而未实际验证。要改平板 `*#06#` SN 需要应用/框架层 hook（与 IMEI 的结论相同）。
  - v0.1.10 将默认改为 `IDENTITY_ENABLE=1`，手动 Action 默认轮换 SN、Android ID 与 cpuid；`IDENTITY_ROTATE_SETTINGS_IDS` 默认改为 `0`。小米系 IMEI 硬保护不变；未重跑设备测试，修改的是默认配置路径。

## 目录与打包文件

| 路径 | 用途 |
|---|---|
| `dist/antimark_guard-v0.1.10.zip` | 本地按真实仓库构建的包；正式下载请用 GitHub Release 附件（Actions 重新构建，校验和以 Release 内 `SHA256SUMS` 为准） |
| `dist/SHA256SUMS` | 成品包 SHA-256 |
| `module/module.prop` | 模块元数据 |
| `module/customize.sh` | 恢复安装后被 KernelSU 设为 0644 的脚本执行位 |
| `module/post-fs-data.sh` | 开机早期执行 `antimark boot`：先写暂存的 Android ID，再应用 SN/IMEI/MEID/cpuid 属性 |
| `module/service.sh` | 仅当 `WATCH=1` 时保留 watcher；默认 `WATCH=0` 立即退出，不常驻 |
| `module/action.sh` | 管理器 Action 按钮入口 |
| `module/uninstall.sh` | 停止 watcher、恢复运行时属性/settings 标识符、恢复 Android ID 磁盘备份（状态保留） |
| `module/bin/antimark` | 全部核心逻辑 |
| `module/config.example.conf` | 默认配置 |
| `module/templates/` | 标识符模板默认值；首次运行复制到 `/data/adb/antimark/templates/`，之后可编辑且升级不覆盖 |
| `module/examples/com.tencent.tmgp.sgame.rules` | 王者荣耀应用私有规则的未启用示例（未验证候选） |
| `tests/device_selftest.sh` | 清理/触发模式合成测试（63 项） |
| `tests/device_watcher_test.sh` | 可选的退出触发 watcher 测试（17 项） |
| `tests/device_system_extra_test.sh` | 系统残留基线/保护/恢复测试（57 项） |
| `tests/device_identity_test.sh` | 标识符轮换/模板/SN 厂商规则/Android ID 暂存/settings shim 恢复测试（212 项；会短暂改运行时属性，退出时必定恢复） |
| `tools/build.py` | 确定性打包脚本 |
| `tools/release.py` | 生成带真实 `updateJson` 的 zip、`update.json`、`changelog.md`、`SHA256SUMS` 发布附件 |
| `CHANGELOG.md` | 版本变更日志；release 构建取当前版本小节作为 `changelog.md` 附件 |
| `.github/workflows/release.yml` | 推送 `v*` 标签后由 GitHub Actions 自动构建并发布 Release |

## 安装与默认值

1. 用 KernelSU / SukiSU / Magisk / APatch 管理器刷入本仓库 [v0.1.10 Release](https://github.com/JiejueAwA/AntiMark-Guard/releases/tag/v0.1.10) 页下载的 `antimark_guard-v0.1.10.zip`（或在 root adb shell 用 `/data/adb/ksud module install <zip路径>`）。
2. 重启一次，让模块进入正式模块目录并使 `post-fs-data.sh` 可运行。
3. 首次启动默认值：`packages.conf` 为空、`ENABLED=1`、`DRY_RUN=1`、`WATCH=0`、`SYSTEM_EXTRA_ENABLE=1`、`IDENTITY_ENABLE=1`、`IDENTITY_ROTATE_SETTINGS_IDS=0`。没有后台常驻 watcher，也不会自动删改任何东西。第一次手动 Action 只初始化系统残留基线并报告无匹配（除非你之后添加了包和规则），同时默认轮换身份。**已有设备的 `config.conf` 不会被升级覆盖**；要启用新默认请把文件里的 `IDENTITY_ENABLE` 改为 `1`，并建议把 `IDENTITY_ROTATE_SETTINGS_IDS` 保持为 `0`。
4. 状态目录 `/data/adb/antimark` 根专用（700），配置/历史/模板默认 600。已有配置、模板、规则、历史不会在升级时被覆盖（缺失文件才从模块模板补齐）。

## 自动更新与 GitHub 发布

### 更新源原理

本模块使用 KernelSU / Magisk 原生的 `module.prop` → `updateJson` 更新机制。带真实仓库地址构建的 zip 内，`module.prop` 会包含：

```text
updateJson=https://github.com/<owner>/<repo>/releases/latest/download/update.json
```

每个 GitHub Release 必须同时上传以下 4 个附件（`tools/release.py` 生成在 `dist/release/<tag>/`）：

| 附件 | 要求 |
|---|---|
| `antimark_guard-vX.Y.Z.zip` | 已注入上述 `updateJson` 的模块 zip，也就是本次 release 的刷入包 |
| `update.json` | 更新描述，字段见下 |
| `changelog.md` | 当前版本的中文更新说明 |
| `SHA256SUMS` | zip、changelog、update.json 的 SHA-256 |

`update.json` 使用 Magisk/KernelSU 标准字段：

```json
{
  "version": "v0.1.5",
  "versionCode": 6,
  "zipUrl": "https://github.com/<owner>/<repo>/releases/download/v0.1.5/antimark_guard-v0.1.5.zip",
  "changelog": "https://github.com/<owner>/<repo>/releases/download/v0.1.5/changelog.md"
}
```

管理器会请求 `releases/latest/download/update.json`，把其中的 `versionCode` 与已安装模块的 `versionCode` 比较；只有更高才会显示更新，并在确认后从 `zipUrl` 下载、用 `changelog` 展示更新说明。因此：

- 仓库必须是 **Public**（私有仓库的 Release 附件需要登录，管理器无法匿名获取）。
- 发布时要 **Publish release**，不要停在 Draft；预发布（Pre-release）通常不会被 `latest` 指向。
- 每个新版本都要先提升 `module/module.prop` 的 `version` 与 `versionCode`，并在 `CHANGELOG.md` 加上 `## vX.Y.Z` 小节。
- 仓库地址不会写死在源码里；`build.py --repo <owner>/<repo>` 或 `release.py` 在打包时把它注入 zip 内的 `module.prop`，不修改源码文件。
- 更新检查依赖手机能访问 `github.com`；网络不可达时管理器无法提示更新。发布脚本本身不上传任何文件，也不需要 token。

### 第一次创建空 GitHub 仓库并上传源码

1. 登录 GitHub，右上角 **+ → New repository**。
2. Repository name 填你喜欢的名字，例如 `AntiMark-Guard`；选择 **Public**；**不要**勾选 Add a README、Add .gitignore 或 Choose a license（保持空仓库）；点 **Create repository**。
3. 把仓库地址里的 `<owner>/<repo>` 换成你的 GitHub 用户名和仓库名。在本工作目录打开 PowerShell/Git Bash（本机已安装 Git），执行：

```powershell
cd "E:\Jiejue\SB_W10\dektop\防标记"
git init
git config user.name "你的GitHub用户名"
git config user.email "你的GitHub邮箱"
git add .
git commit -m "AntiMark Guard v0.1.5"
git branch -M main
git remote add origin https://github.com/<owner>/<repo>.git
git push -u origin main
```

工作区里的 `.gitignore` 已排除 `_analysis/`、外部分析样本、`.dsh-acl-recovery/` 和 `dist/`，因此 `git add .` 不会把巨大的解包样本、权限恢复记录或本地构建包提交到仓库。以后更新源码时重复 `git add . && git commit -m "..." && git push`。若不想用命令行，也可以安装 GitHub Desktop，选 **Add Local Repository** 指向本目录，再 **Publish repository**；或新建仓库后在网页上传 `README.md`、`CHANGELOG.md`、`module/`、`tests/`、`tools/`、`.github/`（不要上传被忽略的分析样本和 `_analysis/`）。

### 发第一个带更新功能的 Release（v0.1.5）

**方式 A：GitHub Actions 自动发布（推荐，仓库建好后一次配置）**

1. 确认 `.github/workflows/release.yml` 已经推送到 `main`。
2. 打开仓库 **Settings → Actions → General → Workflow permissions**，选择 **Read and write permissions** 并保存；确认 Actions 已启用。
3. 回到工作目录推送版本标签：

```powershell
git tag v0.1.5
git push origin v0.1.5
```

4. 仓库 **Actions** 页会出现 `Release` 工作流。它运行 `tools/release.py --repo ${{ github.repository }} --tag ${{ github.ref_name }}`，生成附件后自动创建并发布 GitHub Release。完成后在 **Releases** 页应能看到 tag `v0.1.5` 和 4 个附件。

**方式 B：手动生成并上传**

1. 本机运行（需要 Python 3.10+，没有网络依赖）：

```powershell
python tools/release.py --repo <owner>/<repo> --tag v0.1.5
```

2. 在 GitHub 仓库页面 **Releases → Draft a new release**，Choose a tag 输入 `v0.1.5` 并创建；标题填 `AntiMark Guard v0.1.5`；把 `dist/release/v0.1.5/` 中 **全部 4 个文件**（zip、`update.json`、`changelog.md`、`SHA256SUMS`）拖进附件区；确认 **Publish release**。
3. 在浏览器打开 `https://github.com/<owner>/<repo>/releases/latest/download/update.json`，应返回与本版本对应的 JSON。下载该 Release 的 zip 刷入手机；这个 zip 内的 `module.prop` 已带指向该仓库的 `updateJson`。

> 项目仓库已创建并完成首个发布：<https://github.com/JiejueAwA/AntiMark-Guard/releases/tag/v0.1.5>。GitHub Actions 会根据源码重新构建 zip，所以其压缩字节/校验和可能与本工作区 `dist/release/v0.1.5/` 不同；**以 Release 页的 `SHA256SUMS` 为准**（两者未压缩文件内容一致）。以下创建仓库/发布步骤保留作为重建或改名时的参考。

### 下个版本怎么发

1. 修改 `module/module.prop` 的 `version` 和 `versionCode`（例如从 `v0.1.5` / `6` 到 `v0.1.6` / `7`）。
2. 在 `CHANGELOG.md` 顶部新增 `## v0.1.6` 小节；`release.py` 会把它抽取成 Release 的 `changelog.md`。
3. 提交后打同样与 version 一致的标签：`git tag v0.1.6`、`git push origin v0.1.6`（或手动跑 `release.py` 上传）；已安装带 `updateJson` 的旧版模块在联网时即可在管理器里看到更新。

## 手动 Action 与可选 watcher

默认**只有手动 Action**触发（或等价地运行 `antimark action`）。`WATCH=0` 时 `service.sh` 虽然由开机流程调用，但 CLI 立即退出，不保留后台进程。若你显式设置 `WATCH=1` 并重启，才会启用“目标包退出后触发”的可选 watcher；对多数用途保持 `WATCH=0` 即可。

一次 Action（`action`/`run`）的流程：

1. 若任何 `packages.conf` 中的包正在运行：拒绝并返回码 2，什么都不改。
2. 应用私有文件：按规则匹配 → dry-run 只记录，或先备份再删；目标系统目录扫描：首次初始化基线，之后只将新增安全文件加入候选。
3. 如果文件清理成功、`IDENTITY_ENABLE=1`、`IDENTITY_ROTATE_ON_CLEAN=1` 且没有 `identity_disabled` 标记：生成并应用一组新标识符：
   - SN、IMEI/MEID、`ro.boot.cpuid` 运行时属性立即通过 `resetprop` 热覆盖；
   - `settings` 中的旧式 Android ID、蓝牙地址、`extm_uuid`、`key_mqs_uuid` 立即写入并持久化（只处理当前已存在且非 `null` 的项）；
   - Android ID 新行暂存到 `identities/pending_android_id.tsv`，**下次开机**写入 `settings_ssaid.xml`；
   - 追加 before/after 历史和批次快照。
4. 摘要写入 `/data/adb/antimark/last_action.txt`。

`DRY_RUN` 只控制系统文件清理，不影响标识符轮换（由 `IDENTITY_ENABLE` 控制）。如果只想轮换标识符而不清文件，保持 `DRY_RUN=1` 或不配置包即可；如果只想清文件、不想动标识符，保持 `IDENTITY_ENABLE=0`。

## 应用私有规则

编辑 `/data/adb/antimark/packages.conf`（每行一个包名），并创建 `/data/adb/antimark/rules/<包名>.rules`（每行一个相对 `/data/user/<uid>/<包名>/` 的路径或 glob）：

```text
# 示例：只处理一个目录和两个前缀文件
files/ano_tmp
files/data_*.bin
shared_prefs/some_marker.xml
```

- 必须有 `/`，不能以 `/` 结尾；第一段目录名必须字面量（不能含 `* ? [`）。
- 不允许绝对路径、`.` 或 `..` 分量。
- 支持 `*`、`?`、`[...]`，不匹配隐藏文件除非规则显式写点（如 `files/.*`）。
- 符号链接处理规则见“清理范围与安全边界”。
- 王者荣耀示例在 `/data/adb/modules/antimark_guard/examples/com.tencent.tmgp.sgame.rules`，只基于文件名观察整理、**默认未启用、未验证**。可复制到 `/data/adb/antimark/rules/com.tencent.tmgp.sgame.rules` 并先只保留 `files/ano_tmp`。不要加入 `shared_prefs/com.tencent.tmgp.sgame.v2.playerprefs.xml`、`shared_prefs/lastUserId.xml`、账号/登录数据库或整个 `files`/`shared_prefs`。

## 系统残留基线与恢复

- 基线文件：`/data/adb/antimark/baseline/mediadrm.list`、`persist_top.list`；内容为基线时的绝对普通文件路径列表。
- dry-run 日志中会看到 `dry-run: would clean system-extra __mediadrm <相对路径> (...)` 或 `__persist <顶层文件名>`；后续真实运行使用同样的备份/恢复引擎（`bases.tsv` 中 scope 为 `sys.__mediadrm` / `sys.__persist`）。
- 第一次 Action 或 `reset-baseline` 后的第一次 Action 只建立基线，不删系统目录文件。
- `reset-baseline` 清除两份系统基线；下一次 Action 重新快照当前文件为基线，并且该次不删系统文件。在 OTA、安装 DRM 应用或发现新增安全文件时，可先审视并重置基线。
- `restore latest` 或指定备份 ID 会把该备份中的应用文件与系统残留文件一起还原（`cp -a` + 记录属主 `chown -R`）；系统残留顶层文件及嵌套 mediadrm 文件都已验证可还原内容和元数据。

## 标识符轮换、模板和历史

### 开启

在 `/data/adb/antimark/config.conf`：

```sh
IDENTITY_ENABLE=1
IDENTITY_PROPS="ro.serialno ro.boot.serialno ro.ril.oem.psno"
IDENTITY_ROTATE_ON_CLEAN=1
IDENTITY_ROTATE_IMEI=0
IDENTITY_ROTATE_ANDROID_ID=1
IDENTITY_ROTATE_CPUID=1
IDENTITY_ROTATE_SETTINGS_IDS=0
IDENTITY_ROTATE_BT_MAC=0
ANDROID_ID_PACKAGES="*"
SERIAL_SCHEME="auto"
```

- `IDENTITY_ENABLE=1` 后，`boot` 会应用已保存的运行时属性覆盖；若没有 `identity.tsv`，会生成一组完整新标识符（开机模式会立即写入暂存的 Android ID 文件）。
- `IDENTITY_ROTATE_IMEI` 默认 `0`；小米系（Xiaomi/Redmi/POCO）设备运行时强制 `0`，写 `1` 也会被忽略（开启会触发 recovery 重启）；`IDENTITY_ROTATE_ANDROID_ID=0` 可关闭 Android ID 暂存。
- `IDENTITY_ROTATE_CPUID=0` 可关闭 `ro.boot.cpuid`；`IDENTITY_ROTATE_SETTINGS_IDS` 默认 `0`（关闭旧式 Android ID、蓝牙地址和 UUID 类 settings 标识符；这些键在真实设备上会 `Failed transaction`）。
- `IDENTITY_ROTATE_BT_MAC=1` 可启用蓝牙控制器 MAC 轮换（默认 `0`，不改变 Wi-Fi MAC，可能影响已有配对）。
- `SERIAL_SCHEME` 默认 `auto`，可设为 `xiaomi`、`oplus`、`oplus_wiped`、`generic`；各模式规则见上文“SN / MEID 生成规则”。
- `ANDROID_ID_PACKAGES="*"` 轮换 `settings_ssaid.xml` 中所有 16 位十六进制的应用行；也可以写包名列表（空格或逗号分隔），例如 `ANDROID_ID_PACKAGES="com.tencent.tmgp.sgame"`，仅改指定包。`userkey` 行和值长度不是 16 的行不会被选择。
- settings 标识符只在当前用户上读取/修改，缺失或为 `null` 的项自动跳过（测试机上 `ad_aaid`、`gcbooster_uuid` 就是 `null`，因此不会凭空创建）；这项能力使用 `settings` 命令，需设备已有该命令且系统服务正常。
- 以上开关控制**新轮换**的内容；已经生效的运行时属性或已经暂存的 Android ID 计划不会被自动撤销。要撤销，用 `identity-restore`；要重新开启，用 `rotate-id`（它会清除禁用标记）。

### 模板目录

`/data/adb/antimark/templates/`（首次运行时复制，升级不覆盖）：

| 文件 | 用途 | 默认模板 |
|---|---|---|
| `serial.template` | 通用/回退 SN 属性组 | `{HEX:8}` |
| `serial_xiaomi.template` | 小米/Redmi/POCO SN | `{DEC:5}/{ALNUMU:9}` |
| `serial_oplus.template` | 欧加真原机样式 SN | `3B{ALNUMU:14}` |
| `serial_oplus_wiped.template` | 欧加真格机 8 位样式 SN | `{ALPHAU:5}{DEC:3}` |
| `imei1.template` | IMEI 第一组（9 个属性） | `{IMEI}` |
| `imei2.template` | IMEI 第二组（5 个属性） | `{IMEI}` |
| `meid.template` | MEID 组（4 个属性） | `{DEC:14}` |
| `android_id.template` | 每个选中包的 SSAID | `{hex:16}` |
| `cpuid.template` | `ro.boot.cpuid` | `0x{HEX:8}` |
| `android_id_legacy.template` | `settings secure android_id` | `{hex:16}` |
| `bluetooth_address.template` | `settings secure bluetooth_address` | `{HEX:2}:{HEX:2}:{HEX:2}:{HEX:2}:{HEX:2}:{HEX:2}` |
| `extm_uuid.template` | `settings global extm_uuid` | `{hex:8}-{hex:4}-{hex:4}-{hex:4}-{hex:12}` |
| `key_mqs_uuid.template` | `settings system key_mqs_uuid` | `{hex:8}-{hex:4}-{hex:4}-{hex:4}-{hex:12}` |
| `README.txt` | 模板语法与限制说明 | 随包提供 |

每个模板只读取第一条非空、非 `#` 注释的行。可用占位符：

- `{HEX:n}`：n 位大写十六进制；`{hex:n}`：n 位小写十六进制；n=1..64
- `{DEC:n}`：n 位数字；`{ALNUM:n}`：n 位字母数字
- `{ALNUMU:n}`：n 位大写字母数字；`{ALPHAU:n}`：n 位大写字母
- `{IMEI}`：15 位 Luhn 合法 IMEI；若原始 IMEI 合法，沿用其前 8 位 TAC 后随机剩余部分和校验位
- 模板也可以写固定值，例如固定 SN 或固定合法 IMEI。固定值第二次轮换时会因**历史重复**被拒绝（见下）。

校验：
- SN 结果必须 1..64 位，字符限于 `A-Z a-z 0-9 . _ - /`（小米样式的 `/` 是必须格式之一，不是任意斜杠；默认模板严格按 5 位数字/9 位大写字母数字生成）。
- IMEI 必须 15 位数字且 Luhn 合法；MEID 必须 14 位纯数字；Android ID 必须 16 位十六进制且非全零。
- `cpuid` 必须是 `0x` 加 8 位十六进制；蓝牙地址必须是 6 组两位十六进制；UUID 必须是 8-4-4-4-12 十六进制格式。

### 去重与记录

- 每次轮换按 kind（`sn`、`imei`、`meid`、`cpuid`、`android_id`、`mac`、`uuid`）检查候选值是否已出现在：
  - `/data/adb/antimark/identities/history.tsv` 的所有历史值；
  - 本批 `before.tsv`（Action 前值）和已生成的 `after.tsv`。
- 某个值重复或模板无效时自动重试最多 32 次；仍失败则**整轮在应用任何属性前中止**，不写 history/pending，不改当前属性。已验证固定模板重复时属性、pending、history 均保持不变。
- 每次成功轮换生成一个批次目录 `/data/adb/antimark/identities/batches/<UTC时间>-<pid>/`：
  - `before.tsv`：`kind<TAB>scope<TAB>value`，Action 前记录的值
  - `after.tsv`：同格式，新生成的值
  - `meta.txt`：时间、模式、属性/Android 行计数，**不含标识符值**
- `/data/adb/antimark/identities/history.tsv`：`batch<TAB>role<TAB>kind<TAB>scope<TAB>value`，role 为 `before`/`after`。这是最完整的去重依据，也是敏感数据（root 600）。
- `identity.tsv` 记录当前运行时属性（SN/IMEI/MEID/cpuid）和覆盖值（两个字段 `property<TAB>value`，敏感）；`original_identity.tsv` 记录首次轮换前的这些属性原值（敏感）。
- `original_settings.tsv`：`namespace<TAB>key<TAB>原值`，记录首次轮换前实际存在的 4 个 settings 标识符；恢复成功后删除。
- settings 标识符在 history 里的 scope 是 `settings:<namespace>/<key>`，kind 分别是 `android_id`（旧式 Android ID）、`mac`、`uuid`。它们通过 `settings put` 写入设置数据库，**立即生效并跨重启保留**，不需要 `pending_android_id.tsv`。
- `pending_android_id.tsv`：`用户ID<TAB>包名<TAB>新16位hex`；开机应用成功后删除。
- `original_ssaid/<uid>/settings_ssaid.xml`：首次修改前每个用户的原始 Android ID 文件备份；`identity-restore` 成功恢复后清空该目录并保留目录本身。
- 日志/stdout 只打印属性名、数量、批次 ID 和校验结果，**不打印标识符值**。

### Action / boot / restore 的实际顺序

- `rotate-id`（或 `Action` 触发的轮换）：读取当前运行时属性 + 实际存在的 settings 标识符 + 选中包当前 SSAID → 取轮换前值记入历史 → 生成并去重 → 写 `identity.tsv`、`original_settings.tsv`、`pending_android_id.tsv`、历史/批次 → SN/IMEI/MEID/cpuid 运行时属性立即通过 `resetprop` 生效，settings 标识符立即写入并验证，Android ID 在下次开机前保持原样。
- 下次开机 `post-fs-data.sh` → `antimark boot`：如果 `IDENTITY_ENABLE=1` 且没有禁用标记：
  1. 先用 `abx2xml`/`xml2abx` 按暂存计划修改每个用户 `settings_ssaid.xml` 的选中行（首次修改前备份原文件），验证后原子替换；
  2. 再应用 `identity.tsv` 中保存的 SN/IMEI/MEID/cpuid 运行时属性（settings 标识符存在设置数据库里，无需重新应用）；
  3. 若没有 `identity.tsv`，在开机阶段生成并立即执行一次完整轮换。
- 若暂存的 Android ID 写入失败，原 SSAID 文件会回滚、pending 保留，下次开机重试；原快照和状态仍在。
- `identity-restore`：立即把 `original_identity.tsv` 里的运行时属性恢复为原值，并把 `original_settings.tsv` 中的 4 个 settings 标识符写回/验证；把 `original_ssaid/<uid>/` 中的原文件复制回 `settings_ssaid.xml`（**Android 当前运行进程可能仍缓存新值，需要下次重启才重新加载原值**）；删除 pending，创建 `$STATE/identity_disabled` 标记；保留历史/批次。`boot`/Action 之后不会自动重新覆盖，直到再次显式执行 `rotate-id`。
- `uninstall` / `uninstall.sh` 会做与上述等价的运行时属性、settings 标识符和 Android ID 文件备份恢复，并停止 watcher；确认保存的原始值恢复后才会移除 `original_identity.tsv` / `original_settings.tsv`。如果恢复失败，快照保留，且重启会恢复硬件默认属性。
- 没有 `WATCH=1` 时的 `service.sh` 不会运行 `identity_apply_internal`；`boot` 已负责开机应用。启用 `WATCH=1` 时，watcher 启动阶段只会重新应用已保存的运行时属性，不会再对已经运行中的系统改写 SSAID 文件。

## 配置项

`/data/adb/antimark/config.conf`（shell 语法，root 专用；字符串请加双引号）：

| 键 | 默认 | 说明 |
|---|---:|---|
| `ENABLED` | `1` | 总开关；`0` 时 Action/boot 不清理、不轮换 |
| `DRY_RUN` | `1` | **仅文件清理**：`1` 只记录匹配，`0` 才备份后删除 |
| `WATCH` | `0` | 可选后台 watcher；`0` 默认纯手动 Action；`1` 需重启/手动启动 `service.sh` |
| `WATCH_INTERVAL` | `10` | watcher 轮询间隔秒数（2–3600） |
| `AFTER_EXIT_DELAY` | `8` | watcher 检测退出后的复查等待秒数（0–300） |
| `MAX_BACKUP_KB` | `65536` | 单轮备份总大小上限（KiB）；超限整轮中止，不删除 |
| `MAX_BACKUP_ENTRIES` | `1000` | 单轮最多匹配的顶层项目数；超限整轮中止 |
| `LOG_MAX_KB` | `512` | 日志超过此大小轮转为 `antimark.log.1` |
| `SYSTEM_EXTRA_ENABLE` | `1` | 是否启用 `/data/mediadrm` 与 `/mnt/vendor/persist` 顶层的基线扫描 |
| `IDENTITY_ENABLE` | `1` | 是否启用设备标识符轮换/应用（与 `DRY_RUN` 独立）；默认开启 |
| `IDENTITY_PROPS` | `"ro.serialno ro.boot.serialno ro.ril.oem.psno"` | 要轮换的 SN 属性（限于 SN 白名单，属性不存在则跳过；`ro.ril.oem.psno` 是 MIUI `*#06#` 的 S/N 来源） |
| `IDENTITY_ROTATE_ON_CLEAN` | `1` | Action/watcher 文件清理成功后是否自动轮换；`0` 时仍可显式 `rotate-id` |
| `IDENTITY_ROTATE_IMEI` | `0` | 新轮换是否包含 IMEI1/IMEI2/MEID 运行时属性组；默认关闭，小米系硬保护会强制为 `0` |
| `IDENTITY_ROTATE_ANDROID_ID` | `1` | 新轮换是否为选中包暂存新的 SSAID |
| `IDENTITY_ROTATE_CPUID` | `1` | 新轮换是否包含 `ro.boot.cpuid` |
| `IDENTITY_ROTATE_SETTINGS_IDS` | `0` | 新轮换是否包含实际存在且非 `null` 的旧式 Android ID、蓝牙地址和 UUID 类 settings 标识符；默认关闭 |
| `IDENTITY_ROTATE_BT_MAC` | `0` | 是否轮换蓝牙控制器 MAC（写入 `/data/vendor/mac_addr/bt.mac` 并在重启后由 boot worker 重应用）；不改变 Wi-Fi MAC，默认关闭 |
| `ANDROID_ID_PACKAGES` | `"*"` | `*` 为所有已存在 SSAID 应用行；或空格/逗号分隔的包名列表 |
| `SERIAL_SCHEME` | `"auto"` | SN 厂商模式：`auto`、`xiaomi`、`oplus`、`oplus_wiped`、`generic`；默认按品牌与原始 SN 形态判断 |

也可以创建空文件 `/data/adb/antimark/disable` 作为临时总开关。

## 命令行参考

```sh
CLI='/system/bin/sh /data/adb/modules/antimark_guard/bin/antimark'
su -c "$CLI status"            # 状态、基线、备份、覆盖/暂存/历史计数（不显示串号或 Android ID 值）
su -c "$CLI action"            # 手动周期：清理（dry-run 或真实）+ 若开启则轮换标识符
su -c "$CLI run"               # 同 action
su -c "$CLI rotate-id"         # 轮换 SN/IMEI/MEID/cpuid 与 settings 标识符；Android ID 暂存到下次开机
su -c "$CLI identity-restore"  # 恢复运行时属性/settings 标识符/SSAID 磁盘备份，取消 pending，禁止自动再覆盖
su -c "$CLI reset-baseline"    # 清除系统残留基线；下一次 Action 仅重新快照、不删除
su -c "$CLI backups"           # 列出备份及是否已恢复
su -c "$CLI restore latest"    # 恢复最新备份（应用私有 + 系统残留）；也可指定备份 ID
su -c "$CLI stop"              # 停止 watcher（默认未运行）
su -c "$CLI uninstall"         # 停止 watcher、恢复运行时属性、settings 标识符与 SSAID 文件备份；保留配置/历史/备份
```

`restore` 要求备份涉及的包不在运行，且只恢复该备份清单中的文件；`identity-restore` 要求所有已配置包不在运行。

## 备份、恢复与空间

- 备份目录：`/data/adb/antimark/backups/<UTC时间戳>-<pid>/`，包含 `bases.tsv`、`manifest.tsv`、`files/`。应用文件与系统残留候选共用同一套备份/恢复流程。
- 恢复用 `cp -a` 拷回，并用 `manifest.tsv` 中记录的属主做 `chown -R`；测试验证内容、模式、属主、目录内符号链接均一致。
- **不自动清理旧备份**；系统残留扫描和每次 Action 轮换会产生新的历史/批次快照。请定期查看 `du -sh /data/adb/antimark`；只删除确认不需要的旧备份/旧批次目录。历史 `history.tsv` 用于去重，建议保留。
- 恢复后备份目录保留 `restored_at`，`backups` 显示 `restored(...)`。

## 卸载与彻底清理

1. 在 KernelSU/SukiSU 管理器中卸载 `AntiMark Guard`，或 `/data/adb/ksud module uninstall antimark_guard`。
2. 按管理器正常流程重启一次；`remove` 生效，运行时属性回到硬件原值。若在卸载前需要立即恢复，先运行 `su -c "$CLI identity-restore"`（settings 标识符立即写回，Android ID 原值要等到重启才会重新加载）。
3. 模块配置、模板、日志、历史、备份保留在 `/data/adb/antimark`（其中 `identity.tsv`、`original_identity.tsv`、`original_settings.tsv`、`history.tsv`、`original_ssaid/` 属于敏感文件）；确认不需要后（先核对是否还有要保留的备份/历史）再执行 `su -c 'rm -rf /data/adb/antimark'`。
4. `/data/adb/modules/antimark_guard` 为纯脚本模块、无系统挂载文件；卸载重启即可完整移除。`uninstall.sh` 本身停止 watcher、恢复运行时属性、settings 标识符和 SSAID 磁盘备份，但保留状态目录作为回滚保护。

## 重新构建与复跑测试

```sh
python tools/build.py
python tools/build.py --repo <owner>/<repo>       # 仅本地带更新地址构建
python tools/release.py --repo <owner>/<repo> --tag v0.1.5   # 生成 Release 附件
```

打包脚本只收 `module/`（包括 `templates/`），显式写入 ZIP 的 Unix 权限位，并校验必需文件、`module.prop`、shebang、LF 换行、脚本 755 位与 ZIP 布局。`--repo` 会在 zip 内的 `module.prop` 注入 `updateJson` 并做自检，不修改源码文件。`release.py` 进一步生成 `dist/release/<tag>/` 的四个发布附件。`customize.sh` 是安装器 sourced 的钩子，把被 KernelSU 设为 0644 的入口脚本和 CLI 恢复为 0755。

设备侧测试（均需 root，测试状态/夹具在 `/data/local/tmp`）：

```sh
adb push module /data/local/tmp/antimark_module
adb push tests /data/local/tmp/antimark_tests
adb shell su -c 'sh /data/local/tmp/antimark_tests/device_selftest.sh /data/local/tmp/antimark_module/bin/antimark'
adb shell su -c 'sh /data/local/tmp/antimark_tests/device_watcher_test.sh /data/local/tmp/antimark_module/bin/antimark'
adb shell su -c 'sh /data/local/tmp/antimark_tests/device_system_extra_test.sh /data/local/tmp/antimark_module/bin/antimark'
adb shell su -c 'sh /data/local/tmp/antimark_tests/device_identity_test.sh /data/local/tmp/antimark_module/bin/antimark'
```

`device_identity_test.sh` 会**短暂修改真实属性服务中的 SN、18 个 IMEI/MEID 属性和 `ro.boot.cpuid`，共 21 个属性**（EXIT/INT/TERM trap 会直接恢复；最终 `identity-restore` 也验证恢复）；settings 标识符使用测试 shim 数据库，不读写真实设置；`settings_ssaid.xml` 只使用合成副本，不触碰真实 `/data/system/users`。请不要在不愿承担此风险的设备上运行。测试结束后应移除 `/data/local/tmp/antimark_tests`、`/data/local/tmp/antimark_module` 等临时副本，以及测试产生的 `antimark_*_test.*` 目录。

## 已知限制与提醒

- 系统残留检测是“新增路径对照基线”的启发式，并不理解文件内容；它不会清理基线时已存在的残留，也不会进入 `/mnt/vendor/persist` 子目录。过期的基线可能把新系统文件误当候选；在更新系统、安装 DRM 应用后请先用 dry-run 查看并用 `reset-baseline` 重建基线。
- 本机测试确认 `/persist` 不存在，`/data/mediadrm` 和 `/mnt/vendor/persist` 存在；真实 `/data/mediadrm` 为空，`/mnt/vendor/persist` 顶层只有 `wlan_mac.bin` 一个普通文件。模块不会修改或删除两者中已有的系统文件。
- IMEI/MEID 和 `ro.boot.cpuid` 只是运行时属性覆盖，不改真实基带/分区，也不能保证 `TelephonyManager` 或所有读取路径随之改变；不同厂商/Android 版本的属性名或读取路径可能不同。`ro.serialno` 也不是所有反作弊的唯一读取路径（已缓存值、内核/基带路径可能看到另一值）。
- Android ID 轮换只在下次开机由 `post-fs-data` 改写 `settings_ssaid.xml`；不会在本次运行中热刷新。该路径在小米 10 Pro 的真实重启中已写入但**未完成正常开机验证**（与 IMEI 属性覆盖同时开启时触发 recovery）；不要同时启用 `IDENTITY_ROTATE_IMEI`。
- `settings secure android_id`、`bluetooth_address`、`extm_uuid`、`key_mqs_uuid` 只是设置数据库/属性层可见值，不保证蓝牙控制器 MAC 或各厂商服务实际采用的新值；这些值只在当前用户上轮换，测试使用 shim，未在真实设置数据库上实测。`ad_aaid`、`gcbooster_uuid` 测试机为 `null`，不会创建；OAID/VAID 持久化文件没有轮换。
- 历史、快照包含真实或生成中的设备标识符；它们仅 root 可读，请不要上传、分享或留存在不受信任的备份中。
- 不保证“防标记/防封号/过检测”效果；服务端标记、账号处罚和平台风控不是本地清文件或改属性可以保证消除的。
- 仅在 SukiSU Ultra（KernelSU）3.1.8 上实机验证；Magisk/APatch 按标准模块格式和 POSIX shell 编写，但没有实机验证。
