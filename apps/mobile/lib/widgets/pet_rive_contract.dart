import 'dart:convert';

import 'package:flutter/services.dart';

import '../protocol/models.dart';

/// 主屏宠物渲染引擎后端类型（支持平滑切换 Rive Runtime 与陶瓷矢量降级）
enum PetRenderBackend {
  ceramicVector('ceramic_vector'),
  riveRuntime('rive_runtime');

  const PetRenderBackend(this.wireValue);
  final String wireValue;
}

/// 终稿 pet.riv 资产清单（由 scripts/import-riv-asset.mjs 生成并写入 assets/rive/manifest.json）
class PetRivAssetManifest {
  const PetRivAssetManifest({
    required this.hasRivAsset,
    this.assetPath = 'assets/rive/pet.riv',
    this.artboard = 'PetStage',
    this.stateMachine = 'PetStateMachine',
    this.sizeBytes = 0,
    this.sha256 = '',
    this.importedAt,
    this.detectedCoreSymbols = const [],
    this.detectedOptionalSymbols = const [],
  });

  final bool hasRivAsset;
  final String assetPath;
  final String artboard;
  final String stateMachine;
  final int sizeBytes;
  final String sha256;
  final String? importedAt;
  final List<String> detectedCoreSymbols;
  final List<String> detectedOptionalSymbols;

  static const empty = PetRivAssetManifest(hasRivAsset: false);

  String get statusLabel {
    if (!hasRivAsset) {
      return '3D 棚拍陶瓷分层渲染（7 态已就绪）· 待导入 pet.riv';
    }
    final kb = (sizeBytes / 1024).toStringAsFixed(1);
    return 'Rive 终稿已就绪 · $kb KB（$artboard / $stateMachine）';
  }

  factory PetRivAssetManifest.fromJson(Map<String, dynamic> json) =>
      PetRivAssetManifest(
        hasRivAsset: (json['hasRivAsset'] as bool?) ?? false,
        assetPath: (json['assetPath'] as String?) ?? 'assets/rive/pet.riv',
        artboard: (json['artboard'] as String?) ?? 'PetStage',
        stateMachine: (json['stateMachine'] as String?) ?? 'PetStateMachine',
        sizeBytes: (json['sizeBytes'] as num?)?.toInt() ?? 0,
        sha256: (json['sha256'] as String?) ?? '',
        importedAt: json['importedAt'] as String?,
        detectedCoreSymbols:
            ((json['detectedCoreSymbols'] as List<dynamic>?) ?? const [])
                .whereType<String>()
                .toList(growable: false),
        detectedOptionalSymbols:
            ((json['detectedOptionalSymbols'] as List<dynamic>?) ?? const [])
                .whereType<String>()
                .toList(growable: false),
      );

  /// 从内置 AssetBundle 安全加载终稿清单；缺失或解析失败时返回 [empty] 零报错降级
  static Future<PetRivAssetManifest> loadFromBundle([
    AssetBundle? bundle,
  ]) async {
    try {
      final raw = await (bundle ?? rootBundle).loadString(
        'assets/rive/manifest.json',
      );
      final map = jsonDecode(raw) as Map<String, dynamic>;
      return PetRivAssetManifest.fromJson(map);
    } catch (_) {
      return empty;
    }
  }
}

/// 与 design/pet-concepts/youwan-rive-spec.md 严格对齐的 PetStateMachine Inputs 快照
class PetRiveInputs {
  const PetRiveInputs({
    required this.mood,
    required this.stage,
    required this.isDarkCanvas,
    required this.isAod,
    this.lookX = 0,
    this.lookY = 0,
    this.evolutionPath = 0,
    this.ascensionTier = 0,
    this.accHead = 0,
    this.accFace = 0,
    this.accNeck = 0,
  });

  final int mood;
  final int stage;
  final bool isDarkCanvas;
  final bool isAod;
  final double lookX;
  final double lookY;
  final int evolutionPath;
  final int ascensionTier;
  final int accHead;
  final int accFace;
  final int accNeck;

  factory PetRiveInputs.fromSnapshot(
    PocketPetSnapshot snapshot, {
    bool isDarkCanvas = false,
    bool isAod = false,
    double lookX = 0,
    double lookY = 0,
  }) {
    return PetRiveInputs(
      mood: snapshot.expression.riveIndex,
      stage: snapshot.pet.stage.riveIndex,
      isDarkCanvas: isDarkCanvas,
      isAod: isAod,
      lookX: lookX.clamp(-100.0, 100.0),
      lookY: lookY.clamp(-100.0, 100.0),
      evolutionPath: snapshot.pet.evolutionPath.clamp(0, 3),
      ascensionTier: snapshot.pet.ascensionTier.clamp(0, 3),
      accHead: snapshot.pet.accessories.head.clamp(0, accessoryHeadMax),
      accFace: snapshot.pet.accessories.face.clamp(0, accessoryFaceMax),
      accNeck: snapshot.pet.accessories.neck.clamp(0, accessoryNeckMax),
    );
  }

  /// 导出标准 Rive StateMachine Input 名称映射表（Artboard: PetStage / StateMachine: PetStateMachine）
  Map<String, Object> toInputMap() => {
        'mood': mood,
        'stage': stage,
        'isDarkCanvas': isDarkCanvas,
        'isAod': isAod,
        'lookX': lookX,
        'lookY': lookY,
        'evolutionPath': evolutionPath,
        'ascensionTier': ascensionTier,
        'accHead': accHead,
        'accFace': accFace,
        'accNeck': accNeck,
      };
}
