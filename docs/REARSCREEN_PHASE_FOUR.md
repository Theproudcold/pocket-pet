# 小米妙享背屏第四阶段实施记录

本阶段接续[第三阶段](./REARSCREEN_PHASE_THREE.md)，工作树为 `feat/rearscreen-install`。两条既有安装路径已完成代码和定向检查。独立模板仅在 Debug 目录试验，尚无经过本项目真机验证的组合，正式版不提供入口。

## 安装与恢复

1. 选择机型和样式。普通样式、偏移、AOD 由快照更新。更换机型涉及画布尺寸，需要重新打包。
2. **手动导出**始终可用。在系统中生成 AI 壁纸，将所选槽位的原 `rearscreen` 复制到其他目录，确认可读再继续。将 `Download/PocketPet/rearscreen/rearscreen.zip` 复制并重命名为无后缀的 `rearscreen`，仅覆盖目标槽位。应用无法获知手动复制的实际槽位，只记录导出包标识。还原时将备份复制回同一槽位后重新应用。
3. **Shizuku 写入**需授权并选择槽位。确认框展示完整槽位 ID 和备份状态。目标消失或无效时停止，不自动改写其他槽位。首次覆盖前在应用外部专属目录 `rearscreen_backups/` 保存 `<slotId>.orig.zip` 及 SHA-256 摘要。升级复用原件。清除应用数据或卸载可能删除备份，请先还原或另存。
4. 在妙享背屏系统预览中点「应用」，唤醒背屏，返回主屏设置刷新。只打开预览、取消或返回都不视为就绪。已有可用备份时，可从主卡片或槽位选择器还原。

[槽位写入](../apps/mobile/android/app/src/main/kotlin/com/pocketpet/pocket_pet_mobile/RearSlotTransaction.kt)在写入前复查目标未变化。新包和回读文件均做[结构检查](../apps/mobile/android/app/src/main/kotlin/com/pocketpet/pocket_pet_mobile/RearScreenZipBuilder.kt)，写入后比对 SHA-256。写入或回读失败时尝试恢复最初原件并再次核对。若恢复也失败，保留备份并提示重试。断电或进程被杀无法保证当场回滚，再次打开设置后需手动还原。旧版仅有 ZIP 的备份在结构检查和二次读取一致后补录摘要，无法追溯补录前是否被修改。

## 确认与排错

[部署记录](../apps/mobile/android/app/src/main/kotlin/com/pocketpet/pocket_pet_mobile/RearDeployment.kt)只跟踪最近一次成功写入或导出。模板版本为 v4，与 MAML 根节点的 Widget 版本 2 及快照协议版本相互独立。打包时给 XML 和 HTML 绑定同一随机 ID。标识只关联事件，权限由 [Provider](../apps/mobile/android/app/src/main/kotlin/com/pocketpet/pocket_pet_mobile/PocketPetContentProvider.kt) 独立校验。

| 设置页最后一步 | 证据与下一步 |
| --- | --- |
| 已导出 | 下载目录的文件已回读，尚未确认系统槽位已覆盖。先备份再复制 |
| 已写入并回读 | 所选槽位通过摘要和结构检查。到系统应用并唤醒背屏 |
| 系统已预览 | 主题管理器读取了本次包。预览不读取真实宠物，允许没有这一步 |
| 背屏已读取 | 真实背屏宿主查询到本次模板。若始终没有页面回报，检查 WebView 与 MAML 桥接 |
| 页面已就绪 | [页面](../apps/rearscreen/src/mamlBridge.ts)回报匹配的 ID 和版本。若没有同步，打开主屏生成最新投影再刷新 |
| 背屏已就绪 | 真实宿主读取投影，页面成功解码并回报匹配的 `delivery`。设置页显示最近确认时间 |
| 待更新 | 旧页面、其他安装、可检查的槽位摘要、系统构建或宿主版本发生变化。核对目标后重新打包应用 |

页面加载和宿主读取可能先后颠倒。诊断与业务回执分开，诊断失败不会触发重发动作。未授权 Shizuku 时无法复核系统槽位摘要，诊断依赖宿主回报。

## 独立模板实验

参考 [RearDaily 的资源准备和预览实现](https://github.com/skyswords7/rear-daily/blob/main/src/com/reardaily/app/RearSetup.java#L115-L179)及其[兼容说明](https://github.com/skyswords7/rear-daily#兼容范围)。[Debug 实验](../apps/mobile/android/app/src/debug/kotlin/com/pocketpet/pocket_pet_mobile/RearTemplateLab.kt)在隔离目录生成独立包、描述、预览、元数据和摘要清单。重复安装、升级、归属冲突和移除仅验证本地文件。未接入主题管理器私有预览接口，未向系统目录写入。其他项目的兼容记录不能作为本项目开放依据。

| 机型 | HyperOS 构建 | 主题管理器版本 | 背屏服务版本 | 独立模板验收与开放 |
| --- | --- | --- | --- | --- |
| 17 Pro | 待采集 | 待采集 | 待采集 | 未验证，隐藏 |
| 17 Pro Max | 待采集 | 待采集 | 待采集 | 未验证，隐藏 |

每个组合须单独核验预览、取消、应用、首次同步、重复安装、升级、卸载和系统升级后的行为。若兼容性不明，继续使用手动导出或 Shizuku 现有槽位。

## 定向验证

| RED · 修改前复现 | GREEN · 修改后 |
| --- | --- |
| ZIP 截断末尾目录、XML 标签未闭合仍通过旧检查 | 两类包均在写入前被拒绝 |
| 点击写入立即调用导出，用户无法核对目标 | 取消不写入，确认后只传所选槽位 |
| 已同步页面重新获得焦点后重复报到，可能撤销同步确认 | 同一活跃页面不重复报到，重新唤醒需再次同步 |

共 117 项定向测试通过，包含 Android JVM 27 项、Flutter 45 项、背屏 TypeScript 45 项。另通过 Android Debug Kotlin 编译、背屏类型检查、相关 Dart 分析、单文件与 Mac 构建、两款画布 XML 解析、资源逐字节比对和 `pnpm check:consistency`。

未运行全量 `pnpm verify`，未部署或执行真机功能验收。待在两款真机核对无授权、无槽位、多槽位、预览取消、旧模板、断电后恢复、权限与签名、还原前后原件摘要及其他槽位不变。普通安装两条路径也需分别实测。
