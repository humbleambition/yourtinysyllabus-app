import 'dart:math';

import 'package:flutter/widgets.dart';

/// Deterministic coordinate mapping for Hide-and-Find / Peekaboo wipe gestures
/// and targets across orientations, HiDPI scaling, and device safe areas.
///
/// Both the Flutter Photo Studio editor and the compiled HTML5 card player use
/// the exact same math so wipe gestures stay pixel-aligned to underlying targets
/// regardless of device pixel ratio, safe-area insets, tablet landscape
/// pillarboxing, or orientation changes.
class WipeCoordinateMapper {
  const WipeCoordinateMapper._();

  /// Computes the active stage rectangle inside [viewportSize] after applying
  /// [safeArea] insets and optionally fitting a [targetAspectRatio] (e.g. 9/16).
  static Rect computeStageRect({
    required Size viewportSize,
    EdgeInsets safeArea = EdgeInsets.zero,
    double? targetAspectRatio,
  }) {
    final availLeft = safeArea.left;
    final availTop = safeArea.top;
    final availWidth = max(0.0, viewportSize.width - safeArea.horizontal);
    final availHeight = max(0.0, viewportSize.height - safeArea.vertical);

    if (availWidth == 0 || availHeight == 0) {
      return Rect.fromLTWH(availLeft, availTop, 0, 0);
    }
    if (targetAspectRatio == null || targetAspectRatio <= 0) {
      return Rect.fromLTWH(availLeft, availTop, availWidth, availHeight);
    }

    final availAspect = availWidth / availHeight;
    if (availAspect > targetAspectRatio) {
      // Pillarbox horizontally (e.g. tablet landscape).
      final stageWidth = availHeight * targetAspectRatio;
      final offsetX = availLeft + (availWidth - stageWidth) / 2.0;
      return Rect.fromLTWH(offsetX, availTop, stageWidth, availHeight);
    } else {
      // Letterbox vertically.
      final stageHeight = availWidth / targetAspectRatio;
      final offsetY = availTop + (availHeight - stageHeight) / 2.0;
      return Rect.fromLTWH(availLeft, offsetY, availWidth, stageHeight);
    }
  }

  /// Maps a pointer position in viewport/client CSS coordinates to normalized
  /// `[0.0, 1.0] x [0.0, 1.0]` stage coordinates.
  static Offset? clientToNormalized({
    required Offset clientPosition,
    required Rect stageRect,
    bool clampToStage = true,
  }) {
    if (stageRect.width <= 0 || stageRect.height <= 0) return null;
    final rawX = (clientPosition.dx - stageRect.left) / stageRect.width;
    final rawY = (clientPosition.dy - stageRect.top) / stageRect.height;
    if (!clampToStage && (rawX < 0 || rawX > 1 || rawY < 0 || rawY > 1)) {
      return null;
    }
    return Offset(rawX.clamp(0.0, 1.0), rawY.clamp(0.0, 1.0));
  }

  /// Maps normalized `[0.0, 1.0]` stage coordinates to canvas backing-store
  /// pixel coordinates (accounting for DPR / canvas resolution scaling).
  static Offset normalizedToCanvas({
    required Offset normalized,
    required Size canvasPixelSize,
  }) {
    return Offset(
      normalized.dx.clamp(0.0, 1.0) * canvasPixelSize.width,
      normalized.dy.clamp(0.0, 1.0) * canvasPixelSize.height,
    );
  }

  /// Maps client pointer coordinates directly into canvas backing-store pixels
  /// via stage bounds so HiDPI scaling, safe-area offsets, and CSS transforms
  /// never introduce coordinate drift.
  static Offset? clientToCanvas({
    required Offset clientPosition,
    required Rect stageRect,
    required Size canvasPixelSize,
    bool clampToStage = true,
  }) {
    final norm = clientToNormalized(
      clientPosition: clientPosition,
      stageRect: stageRect,
      clampToStage: clampToStage,
    );
    if (norm == null) return null;
    return normalizedToCanvas(
      normalized: norm,
      canvasPixelSize: canvasPixelSize,
    );
  }

  /// Computes the brush radius in canvas backing-store pixels corresponding to
  /// a CSS/logical stage size and backing-store size.
  static double wipeBrushRadiusPx({
    required Size stageCssSize,
    required Size canvasPixelSize,
    double minCssRadius = 42.0,
    double shortestSideFraction = 0.12,
  }) {
    if (stageCssSize.width <= 0 || stageCssSize.height <= 0) return 0;
    final cssRadius = max(
      minCssRadius,
      min(stageCssSize.width, stageCssSize.height) * shortestSideFraction,
    );
    final scaleX = canvasPixelSize.width / stageCssSize.width;
    final scaleY = canvasPixelSize.height / stageCssSize.height;
    return cssRadius * ((scaleX + scaleY) * 0.5);
  }

  /// Tests whether a wipe circle centered at [wipeNormalized] with logical
  /// radius [wipeRadiusCss] overlaps a hide-and-find target at
  /// [targetNormalized] (normalized radius [targetRadiusNorm] relative to stage
  /// shortest side), correcting for stage aspect ratio.
  static bool doesWipeHitTarget({
    required Offset wipeNormalized,
    required double wipeRadiusCss,
    required Offset targetNormalized,
    required double targetRadiusNorm,
    required Size stageCssSize,
  }) {
    if (stageCssSize.width <= 0 || stageCssSize.height <= 0) return false;
    final dx = (wipeNormalized.dx - targetNormalized.dx) * stageCssSize.width;
    final dy = (wipeNormalized.dy - targetNormalized.dy) * stageCssSize.height;
    final targetRadiusCss =
        targetRadiusNorm * min(stageCssSize.width, stageCssSize.height);
    final dist = sqrt(dx * dx + dy * dy);
    return dist <= (wipeRadiusCss + targetRadiusCss);
  }

  /// Rotates a normalized coordinate clockwise by [quarterTurns] (0..3) around
  /// the center `(0.5, 0.5)` so targets track 90°/180°/270° photo rotations.
  static Offset rotateNormalized(Offset point, int quarterTurns) {
    final turns = ((quarterTurns % 4) + 4) % 4;
    final x = point.dx.clamp(0.0, 1.0);
    final y = point.dy.clamp(0.0, 1.0);
    return switch (turns) {
      1 => Offset(1.0 - y, x),
      2 => Offset(1.0 - x, 1.0 - y),
      3 => Offset(y, 1.0 - x),
      _ => Offset(x, y),
    };
  }
}
