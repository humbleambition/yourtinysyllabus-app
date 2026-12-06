import 'package:flutter/material.dart';

import '../../core/orientation_manager.dart';

/// Viewport shell for the Kid Feed:
/// - Enforces safe-area padding above the iOS Home Bar / Android gesture bar
///   with a minimum bottom buffer so kids don't accidentally swipe out of the app.
/// - On tablets in Landscape (or wide aspect ratios), centers the 9:16 portrait
///   card with clean dark pillarboxing.
class KidViewportShell extends StatelessWidget {
  const KidViewportShell({
    super.key,
    required this.child,
    this.onUserInteraction,
    this.pillarboxColor = const Color(0xFF0B0D12),
    this.minBottomSafeBuffer = 12.0,
  });

  final Widget child;
  final VoidCallback? onUserInteraction;
  final Color pillarboxColor;
  final double minBottomSafeBuffer;

  static const double cardAspectRatio = 9 / 16;

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final padding = MediaQuery.paddingOf(context);
    final isTablet = OrientationManager.isTabletSize(size);
    final isLandscape = size.width > size.height;

    final bottomInset =
        padding.bottom > minBottomSafeBuffer ? padding.bottom : minBottomSafeBuffer;

    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (_) => onUserInteraction?.call(),
      onPointerMove: (_) => onUserInteraction?.call(),
      child: ColoredBox(
        color: pillarboxColor,
        child: Padding(
          padding: EdgeInsets.only(
            top: padding.top,
            bottom: bottomInset,
            left: padding.left,
            right: padding.right,
          ),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final availableWidth = constraints.maxWidth;
              final availableHeight = constraints.maxHeight;
              final availableAspect =
                  availableHeight > 0 ? availableWidth / availableHeight : cardAspectRatio;

              final shouldPillarbox =
                  (isTablet && isLandscape) || availableAspect > (cardAspectRatio + 0.08);

              if (!shouldPillarbox) {
                return SizedBox.expand(child: child);
              }

              return Center(
                child: AspectRatio(
                  aspectRatio: cardAspectRatio,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(20),
                    child: child,
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}
