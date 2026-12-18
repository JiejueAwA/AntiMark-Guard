AntiMark Guard 标识符模板说明
================================

目录：/data/adb/antimark/templates/
这个目录在首次运行时从模块复制默认值，之后可以自由编辑；升级模块不会覆盖你的模板。

文件对应：
  serial.template        -> 通用/回退 SN 模板（未知品牌，或 SERIAL_SCHEME=generic）
  serial_xiaomi.template -> 小米/Redmi/POCO SN（5 位数字/斜线/9 位大写字母数字）
  serial_oplus.template  -> 欧加真原始 SN 样式（3B 开头 + 14 位大写字母数字，共 16 位）
  serial_oplus_wiped.template -> 欧加真被格机后的 8 位随机样式（5 位大写字母+3 位数字）
  imei1.template         -> 第一组 IMEI 属性（主 IMEI）
  imei2.template         -> 第二组 IMEI 属性
  meid.template          -> MEID 属性
  android_id.template    -> /data/system/users/<uid>/settings_ssaid.xml 里的每应用 Android ID
  cpuid.template         -> ro.boot.cpuid 属性
  android_id_legacy.template -> settings secure android_id（旧式/全局值）
  bluetooth_address.template -> settings secure bluetooth_address
  extm_uuid.template     -> settings global extm_uuid
  key_mqs_uuid.template  -> settings system key_mqs_uuid

每个文件只读取第一条非空、非 # 注释的行。模板中可以混合固定字符和下列占位符：
  {HEX:n}    n 位大写十六进制（n=1..64）
  {hex:n}    n 位小写十六进制
  {DEC:n}    n 位数字
  {ALNUM:n}  n 位字母数字（大小写都有）
  {ALNUMU:n} n 位大写字母数字（0-9A-Z）
  {ALPHAU:n} n 位大写字母（A-Z）
  {IMEI}     15 位 Luhn 合法的 IMEI；若对应原始值是合法 IMEI，会沿用其前 8 位 TAC，
             再生成 6 位随机数字和 1 位校验位

示例：
  {HEX:8}                    8 位大写十六进制通用 SN
  {DEC:5}/{ALNUMU:9}         小米样式：例如 44793/F3WE03275
  3B{ALNUMU:14}              欧加真原始样式：例如 3B165M00HK900000 / 3B66B1003VB00000
  {ALPHAU:5}{DEC:3}          欧加真 8 位随机样式（例如 ABCDE123）
  AX-{ALNUM:8}               固定前缀 AX- 加 8 位字母数字
  123456789012345            固定 15 位 IMEI（必须通过 Luhn 校验）
  {hex:16}                   默认 Android ID 样式

校验/去重：
  SN 模板结果只允许 1..64 位 A-Z a-z 0-9 . _ - /（小米样式需要斜线）。
  IMEI 模板结果必须是 15 位数字且 Luhn 合法。
  MEID 必须是 14 位纯数字；Android ID 必须是 16 位十六进制且不能全为 0。
  cpuid 必须是 0x 加 8 位十六进制；MAC 必须是 6 组冒号分隔的两位十六进制；
  UUID 必须是 8-4-4-4-12 的十六进制格式。
  每个新值都会先与 /data/adb/antimark/identities/history.tsv 中同类型的
  所有历史值及本次批次比较；发现重复会自动重试，32 次仍不行就整轮中止，
  不会应用任何一半的新标识符。固定模板在第二次轮换时会因为重复而被拒绝，
  想再次轮换请改模板或换回包含占位符的模板。

SN 厂商模式（config.conf 的 SERIAL_SCHEME）：
  auto        默认。根据 ro.product.* 品牌与原始 SN 形态选择下面某个模板。
  xiaomi      使用 serial_xiaomi.template（5 位数字 + / + 9 位大写字母数字）。
  oplus       使用 serial_oplus.template（固定 3B 开头 + 14 位大写字母数字，共 16 位）。
  oplus_wiped 使用 serial_oplus_wiped.template（5 位大写字母 + 3 位数字）。
  generic     使用 serial.template（默认 8 位大写十六进制）。
  auto 检测到 OPPO/Realme/OnePlus 时：原始 SN 为 8 位字母数字则选 oplus_wiped，
  否则选 oplus；检测到 Xiaomi/Redmi/POCO 时选 xiaomi；其余品牌回退 generic。
  若判断不准，请直接把 SERIAL_SCHEME 设为明确值，或编辑相应模板。

生效方式（仅在 config.conf 的 IDENTITY_ENABLE=1 时）：
  SN、IMEI/MEID、cpuid 属性立即通过 resetprop 在内存覆盖；重启后由开机脚本重新应用。
  settings 里的 android_id / bluetooth_address / extm_uuid / key_mqs_uuid 立即写入
  settings 数据库并持久化；缺失或值为 null 的项自动跳过。
  Android ID 新值写入 identities/pending_android_id.tsv，下一次开机时由
  post-fs-data 阶段更新 settings_ssaid.xml，然后 Android 才加载它们。
  想立刻更换这些标识符：Action 或 rotate-id；想撤销全部：identity-restore。

历史记录：
  identities/history.tsv                 全部 before/after 值（root 600，属敏感数据）
  identities/batches/<批次>/before.tsv   Action 前记录的值
  identities/batches/<批次>/after.tsv    Action 生成并应用的值
  original_identity.tsv                  首次轮换前的 SN/IMEI/MEID/cpuid 属性原值
  original_settings.tsv                  首次轮换前的 settings 标识符原值
  identities/original_ssaid/<uid>/       首次改 Android ID 前的 settings_ssaid.xml 备份

本目录以及历史文件包含设备识别符，root 以外不要暴露，也不要上传。
IMEI 说明：这里的 IMEI/MEID 覆盖只是属性层的尽力而为，不会写 modem/EFS，
也不保证 TelephonyManager 或基带返回的值已经改变；真正的硬件 IMEI 不变。
