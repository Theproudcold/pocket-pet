import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../theme/direction_a_theme.dart';

/// 弹出宠物昵称编辑对话框，并在确认后回调新昵称
Future<void> showPetRenameDialog(
  BuildContext context, {
  required String currentName,
  required ValueChanged<String> onRename,
}) async {
  final controller = TextEditingController(text: currentName);
  final result = await showDialog<String>(
    context: context,
    builder: (dialogContext) {
      return AlertDialog(
        backgroundColor: DirectionATokens.canvasPorcelain,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(24),
        ),
        title: const Text(
          '修改宠物昵称',
          style: TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.w600,
            color: DirectionATokens.graphiteInk,
          ),
        ),
        content: TextField(
          controller: controller,
          maxLength: 12,
          autofocus: true,
          decoration: InputDecoration(
            hintText: '输入新名字',
            filled: true,
            fillColor: Colors.white,
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(16),
              borderSide: const BorderSide(color: DirectionATokens.subtleLine),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(16),
              borderSide: const BorderSide(color: DirectionATokens.subtleLine),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(16),
              borderSide:
                  const BorderSide(color: DirectionATokens.graphiteInk),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text(
              '取消',
              style: TextStyle(color: DirectionATokens.mutedStone),
            ),
          ),
          FilledButton(
            onPressed: () =>
                Navigator.of(dialogContext).pop(controller.text.trim()),
            style: FilledButton.styleFrom(
              backgroundColor: DirectionATokens.graphiteInk,
              shape: const StadiumBorder(),
            ),
            child: const Text('保存'),
          ),
        ],
      );
    },
  );
  controller.dispose();
  if (result != null && result.isNotEmpty) {
    onRename(result);
  }
}

/// 宠物存档备份导出（自动剥离敏感 Token）与校验恢复对话框
Future<void> showPetBackupRestoreDialog(
  BuildContext context, {
  String Function()? onExportBackupJson,
  Future<({bool ok, String message})> Function(String rawJson)?
      onRestoreBackupJson,
}) async {
  if (onExportBackupJson == null && onRestoreBackupJson == null) return;

  final pasteCtrl = TextEditingController();
  String? feedback;
  bool busy = false;

  await showDialog<void>(
    context: context,
    builder: (dialogContext) {
      return StatefulBuilder(
        builder: (context, setDialogState) {
          return AlertDialog(
            backgroundColor: DirectionATokens.canvasPorcelain,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(24),
            ),
            title: const Text(
              '存档备份与恢复',
              style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w600,
                color: DirectionATokens.graphiteInk,
              ),
            ),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text(
                    '包含宠物成长档案、明信片相册、决策历史与语音记录；自动剥离 Mac 密钥，可安心跨机迁移。',
                    style: TextStyle(
                      fontSize: 12,
                      color: DirectionATokens.mutedStone,
                      height: 1.45,
                    ),
                  ),
                  if (onExportBackupJson != null) ...[
                    const SizedBox(height: 12),
                    OutlinedButton.icon(
                      key: const ValueKey('backup_copy_json_button'),
                      onPressed: () async {
                        final jsonText = onExportBackupJson();
                        await Clipboard.setData(
                          ClipboardData(text: jsonText),
                        );
                        setDialogState(() {
                          feedback =
                              '已复制完整存档备份（${(jsonText.length / 1024).toStringAsFixed(1)} KB）到剪贴板';
                        });
                      },
                      icon: const Icon(Icons.copy_rounded, size: 15),
                      label: const Text('复制存档备份'),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: DirectionATokens.graphiteInk,
                        side: const BorderSide(
                          color: DirectionATokens.subtleLine,
                        ),
                        shape: const StadiumBorder(),
                        minimumSize: const Size(0, 42),
                      ),
                    ),
                  ],
                  if (onRestoreBackupJson != null) ...[
                    const SizedBox(height: 14),
                    TextField(
                      key: const ValueKey('backup_restore_input'),
                      controller: pasteCtrl,
                      minLines: 3,
                      maxLines: 5,
                      decoration: InputDecoration(
                        hintText: '粘贴先前复制的 Pocket Pet 存档内容…',
                        hintStyle: const TextStyle(fontSize: 12),
                        filled: true,
                        fillColor: Colors.white,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(14),
                          borderSide: const BorderSide(
                            color: DirectionATokens.subtleLine,
                          ),
                        ),
                      ),
                    ),
                  ],
                  if (feedback != null) ...[
                    const SizedBox(height: 10),
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: DirectionATokens.warmAmberSoft,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(
                        feedback!,
                        style: const TextStyle(
                          fontSize: 11.5,
                          color: DirectionATokens.graphiteInk,
                          height: 1.4,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(),
                child: const Text(
                  '关闭',
                  style: TextStyle(color: DirectionATokens.mutedStone),
                ),
              ),
              if (onRestoreBackupJson != null)
                FilledButton(
                  key: const ValueKey('backup_restore_confirm_button'),
                  onPressed: busy
                      ? null
                      : () async {
                          setDialogState(() {
                            busy = true;
                            feedback = '正在校验并恢复存档…';
                          });
                          final res = await onRestoreBackupJson(pasteCtrl.text);
                          if (!dialogContext.mounted) return;
                          if (res.ok) {
                            Navigator.of(dialogContext).pop();
                          } else {
                            setDialogState(() {
                              busy = false;
                              feedback = res.message;
                            });
                          }
                        },
                  style: FilledButton.styleFrom(
                    backgroundColor: DirectionATokens.graphiteInk,
                    shape: const StadiumBorder(),
                  ),
                  child: Text(busy ? '恢复中…' : '校验并恢复'),
                ),
            ],
          );
        },
      );
    },
  );
  pasteCtrl.dispose();
}
