import 'package:connectivity_plus/connectivity_plus.dart';

import '../family_cloud/family_cloud_provider.dart';

/// Asks the phone itself whether it is on Wi-Fi (or a cable). If the phone
/// gives no answer the reply is "no", so mobile data is never used by mistake.
class DeviceWifiChecker implements NetworkConnectivityChecker {
  DeviceWifiChecker({Future<List<ConnectivityResult>> Function()? check})
      : _check = check ?? (() => Connectivity().checkConnectivity());

  final Future<List<ConnectivityResult>> Function() _check;

  @override
  Future<bool> isOnWifi() async {
    try {
      final links = await _check();
      return !links.contains(ConnectivityResult.mobile) &&
          (links.contains(ConnectivityResult.wifi) ||
              links.contains(ConnectivityResult.ethernet));
    } catch (_) {
      return false;
    }
  }
}
