# AntiMark Guard Changelog

## v0.1.10

- 身份轮换默认开启：`IDENTITY_ENABLE=1`，手动 Action 即轮换 SN、Android ID（暂存到下次开机）与 `ro.boot.cpuid`。
- 小米系 IMEI/MEID 硬保护保持有效；`IDENTITY_ROTATE_IMEI` 仍默认 `0`。
- 默认 `IDENTITY_ROTATE_SETTINGS_IDS=0`（真实设备写入 legacy settings 键会 `Failed transaction`，避免默认 Action 返回失败）；需要时可在配置中显式改回 `1`。
- 已有设备的 `config.conf` 不会被升级覆盖；要立即生效请把其中的 `IDENTITY_ENABLE` 改为 `1`（或删除配置让其按新默认重建）。

## v0.1.9

- 新增可选 `IDENTITY_ROTATE_BT_MAC=1`：Action 生成合法的本地管理蓝牙 MAC，写入 `/data/vendor/mac_addr/bt.mac` 并重启蓝牙；保存的新地址在重启后由一次性 boot worker 重新写回（原厂 `vendor.nv_mac` 每次开机会先还原原始值）。
- 实测小米 10 Pro：写入后 `dumpsys bluetooth_manager` 的 Address 从原值变为新值，SN/Android ID/IMEI 安全配置不变；Wi-Fi MAC 未包含（`wlan.mac` 覆盖不能改变已连接的随机 WLAN MAC）。
- `identity-restore` 会还原原始 `bt.mac` 并删除状态；默认关闭，可能影响已配对蓝牙设备。

## v0.1.8

- 新增小米系设备硬保护：检测到 `ro.product.*` 品牌为 Xiaomi/Redmi/POCO 时，即使 `config.conf` 写了 `IDENTITY_ROTATE_IMEI=1`，运行时也会强制设回 `0`，绝不覆盖 IMEI1/IMEI2/MEID 属性；SN（含 `ro.ril.oem.psno`）、Android ID 等仍按模板轮换。
- 该保护是 v0.1.7“默认关闭”的进一步兜底，旧配置无需手动改 IMEI 开关。测试脚本仅通过内部环境变量 `ANTIMARK_TEST_ALLOW_XIAOMI_IMEI=1` 允许不重启的运行时测试。

## v0.1.7

- **安全默认值**：`IDENTITY_ROTATE_IMEI` 改为 `0`。在小米 10 Pro 实测中，开启 IMEI/MEID 属性轮换后，下一次开机 modem 报 `CRITICAL_DATA_CHECK_FAILE`，`errimei_dev` 报 NV 校验失败并强制重启到 recovery；关闭身份覆盖并恢复原始 SSAID 后手机正常开机。
- 仍可用 SN、Android ID 等属性/SSAID 模板（保持 `IDENTITY_ENABLE=0` 的默认手动开关）；已知该机型上不要开启 IMEI/MEID 属性覆盖。
- README 增加事故说明与恢复方法；真实 settings 写入 `Failed transaction` 的已知问题尚未修复。

## v0.1.6

- 模块作者字段改为 `d3Ck`。
- 将 MIUI `*#06#` 显示的 S/N 来源 `ro.ril.oem.psno` 加入 SN 白名单与默认 `IDENTITY_PROPS`；它只影响该属性的显示，不改变 IMEI/MEID。
- 明确系统显示边界：Action 会立即更新运行时属性与 settings 标识符，Android ID 在下次开机写入；重启后由开机脚本重新应用。
- 拨号 `*#06#` 与设置里的 IMEI/MEID 来自电话服务/调制解调器，当前纯属性模块不会改变这些入口的显示；需要额外的 LSPosed/Zygisk TelephonyManager hook 才能尝试，本版本未包含该 hook。

## v0.1.5

- 接入 Magisk / KernelSU 通用的 `updateJson` 更新源；每个 release 附件包含 `update.json`、`changelog.md`、`SHA256SUMS` 和可刷入 zip。
- 新增 `tools/release.py`：一次生成带真实 GitHub 仓库地址的模块包、更新源和发布附件。
- 新增 GitHub Actions 标签发版工作流：推送 `vX.Y.Z` 标签后自动构建并发布 GitHub Release。
- 新增本变更日志和仓库忽略规则，避免把本地分析样本、测试快照和构建产物误提交到仓库。
- 模块行为保持 v0.1.4；本次只增加更新/发布链路并提升版本号到 `v0.1.5`（versionCode 6）。

## v0.1.4

- SN 按厂商生成：小米 `{DEC:5}/{ALNUMU:9}`（如 `44793/F3WE03275`）；欧加真原机样式 `3B{ALNUMU:14}`（如 `3B66B1003VB00000`）；欧加真格机样式 `{ALPHAU:5}{DEC:3}`；通用回退 `{HEX:8}`。
- 新增 `SERIAL_SCHEME=auto` 及显式 `xiaomi` / `oplus` / `oplus_wiped` / `generic` 模式。
- MEID 改为 14 位纯数字；模板新增 `{ALNUMU:n}`、`{ALPHAU:n}`。

## v0.1.3

- 新增 `ro.boot.cpuid`、旧式 `settings secure android_id`、`secure bluetooth_address`、`global extm_uuid`、`system key_mqs_uuid` 的模板、校验、去重、原值快照与恢复。
- 新增 `original_settings.tsv`；settings 标识符立即持久化并可由 `identity-restore` 还原。
- 参考外部分析后，明确保留本模块的 SSAID 按行原子更新方案，不照搬 userkey 改写、OAID 裸写、构建指纹改写或 sysfs bind mount。

## v0.1.2

- 新增系统残留基线扫描：`/data/mediadrm` 全部新增普通文件；`/mnt/vendor/persist` 仅顶层新增普通文件，保护相机、指纹、支付/DRM 等子目录。
- 新增标识符轮换框架：SN、IMEI1、IMEI2、MEID、Android ID；`rotate-id`、`identity-restore`、`reset-baseline` 和可编辑模板。
- 默认仍为 `WATCH=0` 手动 Action。

## v0.1.1

- 默认改为纯手动 Action：`WATCH=0`、`service.sh` 不保留后台 watcher。

## v0.1.0

- 初版：应用私有文件白名单清理、dry-run 默认、备份/恢复、可选运行时 SN 属性覆盖、合成与真机测试。
