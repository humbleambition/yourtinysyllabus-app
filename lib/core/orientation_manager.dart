import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// Manages device orientation rules:
/// - Phones (`shortestSide < 600` dp): strictly locked to Portrait.
/// - Tablets / iPads (`shortestSide >= 600` dp): all orientations allowed.
class OrientationManager {
  OrientationManager._();

  static const double tabletShortestSideDp = 600.0;

  static bool isTabletSize(Size logicalSize) {
    return logicalSize.shortestSide >= tabletShortestSideDp;
  }

  static bool isTabletContext(BuildContext context) {
    return isTabletSize(MediaQuery.sizeOf(context));
  }

  static List<DeviceOrientation> preferredOrientationsForSize(Size logicalSize) {
    if (isTabletSize(logicalSize)) {
      return const [
        DeviceOrientation.portraitUp,
        DeviceOrientation.portraitDown,
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ];
    }
    return const [DeviceOrientation.portraitUp];
  }

  static Future<void> applyForSize(Size logicalSize) async {
    await SystemChrome.setPreferredOrientations(
      preferredOrientationsForSize(logicalSize),
    );
  }
}
