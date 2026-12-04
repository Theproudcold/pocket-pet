part of '../pet_stage_view.dart';

/// 负责宠物舞台的点击连击、原地轻抚拖拽、眨眼与反应编排
extension _PetStageGestures on _PetStageViewState {
  void _playReaction({
    required PetReactionKind reaction,
    required PetFxKind fxKind,
    PetFaceOverride? face,
    int faceDurationMs = 950,
    String? caption,
    int comboBurst = 0,
    bool showFxOverlay = true,
  }) {
    _faceOverrideTimer?.cancel();
    _cancelReactionSequenceTimers();
    _squishController.duration = Duration(
      milliseconds: petReactionDurationMs(reaction),
    );
    if (reaction == PetReactionKind.wander) {
      _wanderSeq++;
      _wanderDirSign = _wanderSeq.isEven ? 1.0 : -1.0;
    }
    _updateState(() {
      _activeReaction = reaction;
      _activeFxKind = fxKind;
      _faceOverride = face;
      _activeComboBurst = comboBurst;
    });
    _scheduleReactionGazeChoreography(reaction);
    if (face != null) {
      _faceOverrideTimer = Timer(Duration(milliseconds: faceDurationMs), () {
        if (!mounted) return;
        _updateState(() => _faceOverride = null);
      });
    }
    if (caption != null && caption.isNotEmpty) {
      _spawnFloatingCaption(caption, fxKind);
    }
    _squishController.forward(from: 0);
    if (showFxOverlay) {
      _fxController.forward(from: 0);
    }
  }

  void _cancelReactionSequenceTimers() {
    for (final t in _reactionSequenceTimers) {
      t.cancel();
    }
    _reactionSequenceTimers.clear();
  }

  /// 为东张西望、歪头沉思、打盹等动作编排自然眼动扫视关键帧（零逐帧重建负担）
  void _scheduleReactionGazeChoreography(PetReactionKind reaction) {
    if (reaction == PetReactionKind.lookAround) {
      _setScriptedLook(const Offset(-5.6, -0.6));
      _reactionSequenceTimers.add(
        Timer(const Duration(milliseconds: 620), () {
          _setScriptedLook(const Offset(5.6, -0.8));
        }),
      );
      _reactionSequenceTimers.add(
        Timer(const Duration(milliseconds: 1280), () {
          _setScriptedLook(const Offset(0.0, -3.4));
        }),
      );
      _reactionSequenceTimers.add(
        Timer(const Duration(milliseconds: 1850), () {
          _setScriptedLook(Offset.zero);
        }),
      );
    } else if (reaction == PetReactionKind.ponder) {
      _setScriptedLook(const Offset(4.4, -3.6));
      _reactionSequenceTimers.add(
        Timer(const Duration(milliseconds: 1620), () {
          _setScriptedLook(Offset.zero);
        }),
      );
    } else if (reaction == PetReactionKind.peek) {
      _setScriptedLook(const Offset(4.8, -1.2));
      _reactionSequenceTimers.add(
        Timer(const Duration(milliseconds: 880), () {
          _setScriptedLook(Offset.zero);
        }),
      );
    } else if (reaction == PetReactionKind.wander) {
      // 五段式踱步眼动：先望去向 → 侧边停驻好奇抬头瞄一眼 → 转望回程方向 → 收势回中
      final dir = _wanderDirSign;
      _setScriptedLook(Offset(dir * 5.2, -0.4));
      _reactionSequenceTimers.add(
        Timer(const Duration(milliseconds: 1080), () {
          _setScriptedLook(Offset(dir * 2.4, -2.6));
        }),
      );
      _reactionSequenceTimers.add(
        Timer(const Duration(milliseconds: 1480), () {
          _setScriptedLook(Offset(-dir * 5.0, -0.4));
        }),
      );
      _reactionSequenceTimers.add(
        Timer(const Duration(milliseconds: 2240), () {
          _setScriptedLook(Offset.zero);
        }),
      );
    }
  }

  void _setScriptedLook(Offset offset) {
    if (!mounted) return;
    _lookResetTimer?.cancel();
    _updateState(() => _lookOffset = offset);
  }

  void _spawnFloatingCaption(String text, PetFxKind kind) {
    // 最多同时展示 4 条并发飘字，超出时清理最早一条避免视觉杂乱
    while (_floatingCaptions.length >= 4) {
      final oldest = _floatingCaptions.removeAt(0);
      oldest.controller.dispose();
    }

    _captionSeq++;
    final seq = _captionSeq;
    // 左右交替微错位，连点时呈自然弧线错峰上飘
    const lanePattern = [-18.0, 18.0, -8.0, 12.0];
    final laneOffsetX = lanePattern[seq % lanePattern.length];
    final driftX = laneOffsetX >= 0 ? 10.0 : -10.0;

    final controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 920),
    );
    final entry = PetStageFloatingCaptionEntry(
      id: seq,
      text: text,
      kind: kind,
      laneOffsetX: laneOffsetX,
      driftX: driftX,
      controller: controller,
    );

    controller.addStatusListener((status) {
      if (status == AnimationStatus.completed) {
        if (mounted) {
          _updateState(() {
            _floatingCaptions.removeWhere((item) => item.id == entry.id);
          });
        }
        controller.dispose();
      }
    });

    _updateState(() {
      _floatingCaptions.add(entry);
    });
    controller.forward();
  }

  void _scheduleBlink() {
    _blinkTimer?.cancel();
    _blinkEndTimer?.cancel();
    if (!widget.isActive) return;
    _blinkTimer = Timer(const Duration(milliseconds: 3600), () {
      if (!mounted || !widget.isActive) return;
      _updateState(() => _isBlinking = true);
      _blinkEndTimer = Timer(const Duration(milliseconds: 140), () {
        if (!mounted) return;
        _updateState(() => _isBlinking = false);
        _scheduleBlink();
      });
    });
  }

  void _updateLookFromLocal(Offset local) {
    final normX = ((local.dx / widget.size) - 0.5).clamp(-0.5, 0.5) * 2;
    final normY = ((local.dy / widget.size) - 0.5).clamp(-0.5, 0.5) * 2;
    _updateState(() {
      _lookOffset = Offset(normX * 6.5, normY * 4.5);
    });
    _lookResetTimer?.cancel();
    _lookResetTimer = Timer(const Duration(milliseconds: 1800), () {
      if (!mounted) return;
      _updateState(() => _lookOffset = Offset.zero);
    });
  }

  void _handleTapDown(TapDownDetails details) {
    final local = details.localPosition;
    _pointerDownLocal = local;
    _tapOriginNorm = Offset(
      (local.dx / widget.size).clamp(0.0, 1.0),
      (local.dy / widget.size).clamp(0.0, 1.0),
    );
    _updateState(() => _isPressing = true);
    _updateLookFromLocal(local);
  }

  void _handleTapCancel() {
    if (_isPressing) {
      _updateState(() => _isPressing = false);
    }
  }

  void _spawnTapBurst(Offset originNorm, int tierIndex) {
    // 最多保留 5 组并发点击爆发，高速连点时波纹与火花叠层飞散、互不掐断
    while (_tapBursts.length >= 5) {
      final oldest = _tapBursts.removeAt(0);
      oldest.controller.dispose();
    }
    _burstSeq++;
    final seq = _burstSeq;
    final controller = AnimationController(
      vsync: this,
      duration: Duration(milliseconds: 520 + tierIndex * 45),
    );
    final entry = _TapBurstEntry(
      id: seq,
      originNorm: originNorm,
      tierIndex: tierIndex,
      seed: seq,
      controller: controller,
    );
    controller.addStatusListener((status) {
      if (status == AnimationStatus.completed) {
        if (mounted) {
          _updateState(() {
            _tapBursts.removeWhere((item) => item.id == entry.id);
          });
        }
        controller.dispose();
      }
    });
    _updateState(() {
      _tapBursts.add(entry);
    });
    controller.forward();
  }

  void _handleTap() {
    _pointerDownLocal = null;
    if (_isPressing) {
      _updateState(() => _isPressing = false);
    }
    final comboCount = _registerComboTap();
    final isSettleTap = shouldSettlePetTap(comboCount);
    final tierIndex = comboTierFor(comboCount).index;

    // 每一击独立生成并发冲击波与暖金火花，高速连点不互相覆盖
    _spawnTapBurst(_tapOriginNorm, tierIndex);

    // 视觉与触感对每一击 0 延迟响应；状态机收益交由外层节流结算
    widget.onTap?.call();
    if (isSettleTap) {
      widget.onTapSettled?.call(comboCount);
    }

    final celebration = comboCelebrationFor(comboCount);
    if (celebration != ComboCelebration.none) {
      widget.onComboMilestone?.call(comboCount);
      _playComboCelebration(celebration, comboCount);
      return;
    }

    // 与小米 17 Pro 背屏完全统一的连击与分部位动作语义
    final relX = _tapOriginNorm.dx;
    final relY = _tapOriginNorm.dy;
    // 仅在前 3 击（真实结算收益）飘出 EXP 文案，高频连点保持轻量涟漪不打断节奏
    final captionSuffix = isSettleTap ? ' +3 EXP' : '';
    // 按连击档位逐级增强触觉脉冲与五声窑瓷音高（T1 → T5）
    HapticDirector.instance.play(comboTapHapticFor(comboCount));
    SoundDirector.instance.play(comboTapSoundFor(comboCount));
    if (relY < 0.36) {
      _playReaction(
        reaction: PetReactionKind.headpat,
        fxKind: comboCount >= 10 ? PetFxKind.comboTap : PetFxKind.tap,
        face: comboCount >= 6 ? PetFaceOverride.cozy : PetFaceOverride.happySquint,
        faceDurationMs: 950,
        caption: '摸摸头$captionSuffix',
        comboBurst: tierIndex,
      );
    } else if (relY > 0.68) {
      _playReaction(
        reaction: PetReactionKind.belly,
        fxKind: comboCount >= 10 ? PetFxKind.comboTap : PetFxKind.tap,
        face: comboCount >= 6 ? PetFaceOverride.wink : PetFaceOverride.wow,
        faceDurationMs: 900,
        caption: '痒痒的~$captionSuffix',
        comboBurst: tierIndex,
      );
    } else {
      _playReaction(
        reaction: relX < 0.5
            ? PetReactionKind.cheekLeft
            : PetReactionKind.cheekRight,
        fxKind: comboCount >= 10 ? PetFxKind.comboTap : PetFxKind.tap,
        face: comboCount >= 8 ? PetFaceOverride.dizzy : PetFaceOverride.shy,
        faceDurationMs: 900,
        caption: '别戳脸啦$captionSuffix',
        comboBurst: tierIndex,
      );
    }
  }

  /// 累加本轮连击并按当前击数重置动态窗口，同时更新点击附近的避让锚点。
  int _registerComboTap() {
    final count = _tapComboCount + 1;
    _comboPulseSeed += 1;
    _comboResetTimer?.cancel();
    _comboResetTimer = Timer(
      Duration(milliseconds: comboWindowMsFor(count)),
      _resetCombo,
    );
    final anchor = computeComboAnchorPlacement(_tapOriginNorm, widget.size);
    _updateState(() {
      _tapComboCount = count;
      _comboAnchor = anchor;
    });
    return count;
  }

  /// 干净复位连击：角标随 AnimatedSwitcher 柔和缩放淡出，计数与庆祝层级归零。
  void _resetCombo() {
    _comboResetTimer?.cancel();
    _comboResetTimer = null;
    if (!mounted || _tapComboCount == 0) return;
    final finalCount = _tapComboCount;
    _updateState(() {
      _tapComboCount = 0;
      _activeComboBurst = 0;
    });
    // 复位可能发生在 didUpdateWidget（父级构建期）中，回调延迟到帧末避免嵌套 setState
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      widget.onComboEnd?.call(finalCount);
    });
  }

  /// 五档递进庆祝：小舞步 / 暖金微尘 / 环状光波 / 满格窑光，全程只用暖琥珀与象牙色。
  void _playComboCelebration(ComboCelebration celebration, int count) {
    switch (celebration) {
      case ComboCelebration.warmHop:
        HapticDirector.instance.play(PetHapticPattern.petCombo);
        SoundDirector.instance.play(PetSoundCue.petCombo);
        _playReaction(
          reaction: PetReactionKind.dance,
          fxKind: PetFxKind.comboTap,
          face: PetFaceOverride.wink,
          faceDurationMs: 1150,
          comboBurst: 2,
        );
      case ComboCelebration.sparkBurst:
        HapticDirector.instance.play(PetHapticPattern.coinDrop);
        SoundDirector.instance.play(PetSoundCue.coinDrop);
        _playReaction(
          reaction: PetReactionKind.fluff,
          fxKind: PetFxKind.comboTap,
          face: PetFaceOverride.sparkle,
          faceDurationMs: 1150,
          comboBurst: 3,
        );
      case ComboCelebration.ringSpin:
        HapticDirector.instance.play(PetHapticPattern.levelUp);
        SoundDirector.instance.play(PetSoundCue.levelUp);
        _playReaction(
          reaction: PetReactionKind.spin,
          fxKind: PetFxKind.comboTap,
          face: PetFaceOverride.proud,
          faceDurationMs: 1300,
          comboBurst: 4,
        );
      case ComboCelebration.fullGlow:
        HapticDirector.instance.play(PetHapticPattern.levelUp);
        SoundDirector.instance.play(PetSoundCue.levelUp);
        _playReaction(
          reaction: PetReactionKind.spin,
          fxKind: PetFxKind.comboTap,
          face: PetFaceOverride.sparkle,
          faceDurationMs: 1500,
          caption: '满格心动 ×$count',
          comboBurst: 5,
        );
      case ComboCelebration.none:
        break;
    }
  }

  static double _rubberBandClamp(double value, double maxSpan) {
    if (maxSpan <= 0) return 0.0;
    return maxSpan * (value / (value.abs() + maxSpan * 0.72));
  }

  void _releaseLocalPanMotion() {
    final prevOffset = _localPanOffset;
    final hasTrail = _localPanTrail.length >= 2;
    if (prevOffset.distance > 0.4 || hasTrail) {
      _localPanDecayFrom = prevOffset;
      _localPanOffset = Offset.zero;
      _localPanFace = null;
      _localPanReleaseController.forward(from: 0.0);
    } else {
      _localPanDecayFrom = Offset.zero;
      _localPanOffset = Offset.zero;
      _localPanFace = null;
      _localPanTrail = const [];
    }
  }

  void _applyLocalPanSample(Offset localPosition) {
    final start = _panStartLocal;
    if (start == null) return;
    final raw = localPosition - start;
    final nextOffset = Offset(
      _rubberBandClamp(raw.dx * 0.28, 14.0),
      _rubberBandClamp(raw.dy * 0.24, 11.0),
    );
    PetFaceOverride? nextFace = _localPanFace;
    if (raw.dx.abs() >= 14 && raw.dx.abs() > raw.dy.abs() * 1.1) {
      nextFace = PetFaceOverride.cozy;
    } else if (raw.dy <= -16 && raw.dy.abs() > raw.dx.abs() * 1.1) {
      nextFace = PetFaceOverride.wow;
    } else if (raw.dy >= 16 && raw.dy.abs() > raw.dx.abs() * 1.1) {
      nextFace = PetFaceOverride.drowsy;
    }
    final trail = List<Offset>.of(_localPanTrail);
    if (trail.isEmpty || (trail.last - localPosition).distance >= 3.0) {
      trail.add(localPosition);
      while (trail.length > 10) {
        trail.removeAt(0);
      }
    }
    _updateState(() {
      _isPressing = true;
      _localPanOffset = nextOffset;
      _localPanDecayFrom = Offset.zero;
      _localPanFace = nextFace;
      _localPanTrail = trail;
    });
  }

  void _handlePanStart(DragStartDetails details) {
    _localPanReleaseController.stop();
    final origin = _pointerDownLocal ?? details.localPosition;
    _panStartLocal = origin;
    _tapOriginNorm = Offset(
      (details.localPosition.dx / widget.size).clamp(0.15, 0.85),
      (details.localPosition.dy / widget.size).clamp(0.15, 0.85),
    );
    _localPanTrail = [origin];
    _localPanFace = null;
    _applyLocalPanSample(details.localPosition);
    _updateLookFromLocal(details.localPosition);
  }

  void _handlePanUpdate(DragUpdateDetails details) {
    _applyLocalPanSample(details.localPosition);
    _updateLookFromLocal(details.localPosition);
  }

  void _handlePanEnd(DragEndDetails details) {
    _pointerDownLocal = null;
    final start = _panStartLocal;
    _panStartLocal = null;
    _updateState(() {
      _isPressing = false;
      _releaseLocalPanMotion();
    });
    if (start == null) return;
    final velocity = details.velocity.pixelsPerSecond;
    final vx = velocity.dx;
    final vy = velocity.dy;

    // 水平轻抚 / 撸宠蹭蹭
    if (vx.abs() >= 140 && vx.abs() > vy.abs() * 1.1) {
      HapticDirector.instance.play(PetHapticPattern.careClean);
      SoundDirector.instance.play(PetSoundCue.careClean);
      _playReaction(
        reaction: PetReactionKind.purr,
        fxKind: PetFxKind.comboTap,
        face: PetFaceOverride.purr,
        faceDurationMs: 1300,
        caption: '呼噜呼噜~ 心情 UP',
      );
      // 轻抚属于独立互动，按单次结算收益（不参与连击计数）
      widget.onTapSettled?.call(1);
      return;
    }

    // 向上轻抛
    if (vy <= -160 && vy.abs() > vx.abs() * 1.1) {
      HapticDirector.instance.play(PetHapticPattern.coinDrop);
      SoundDirector.instance.play(PetSoundCue.coinDrop);
      _playReaction(
        reaction: PetReactionKind.toss,
        fxKind: PetFxKind.coinReward,
        face: PetFaceOverride.wow,
        faceDurationMs: 1100,
        caption: '起飞啦!',
      );
      widget.onTapSettled?.call(1);
      return;
    }

    // 向下顺毛轻抚 → 伸懒腰打哈欠
    if (vy >= 160 && vy.abs() > vx.abs() * 1.1) {
      HapticDirector.instance.play(PetHapticPattern.petTap);
      SoundDirector.instance.play(PetSoundCue.petTap);
      _playReaction(
        reaction: PetReactionKind.stretch,
        fxKind: PetFxKind.syncPulse,
        face: PetFaceOverride.drowsy,
        faceDurationMs: 1250,
        caption: '伸个大懒腰~',
      );
      widget.onTapSettled?.call(1);
      return;
    }

    // 斜向轻划 → 轮播俏皮随机互动动作（覆盖 10 种生动物理表演）
    if (velocity.distance >= 180) {
      const playfulCycle = [
        (PetReactionKind.dance, PetFaceOverride.wink, '哒哒哒~'),
        (PetReactionKind.fluff, PetFaceOverride.cozy, '蓬松暖呼呼'),
        (PetReactionKind.flutter, PetFaceOverride.sparkle, '扑棱扑棱~'),
        (PetReactionKind.hum, PetFaceOverride.happySquint, '哼着小曲~'),
        (PetReactionKind.bow, PetFaceOverride.proud, '多谢款待~'),
        (PetReactionKind.roll, PetFaceOverride.dizzy, '打个小滚~'),
        (PetReactionKind.twirl, PetFaceOverride.proud, '优雅转圈!'),
        (PetReactionKind.sneeze, PetFaceOverride.shy, '啊啾~'),
        (PetReactionKind.nuzzle, PetFaceOverride.cozy, '贴贴~'),
        (PetReactionKind.peek, PetFaceOverride.sparkle, '发现什么啦?'),
      ];
      final (reaction, face, note) =
          playfulCycle[_playfulGestureSeq % playfulCycle.length];
      _playfulGestureSeq++;
      HapticDirector.instance.play(PetHapticPattern.petCombo);
      SoundDirector.instance.play(PetSoundCue.petCombo);
      _playReaction(
        reaction: reaction,
        fxKind: PetFxKind.dressUp,
        face: face,
        faceDurationMs: 1350,
        caption: note,
      );
      widget.onTapSettled?.call(1);
    }
  }

  void _handlePanCancel() {
    _pointerDownLocal = null;
    _panStartLocal = null;
    _updateState(() {
      _isPressing = false;
      _releaseLocalPanMotion();
    });
  }
}
