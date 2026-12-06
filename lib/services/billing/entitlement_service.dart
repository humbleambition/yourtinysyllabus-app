import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'billing_provider.dart';
import 'entitlement_models.dart';

/// Manages 2-tier subscription entitlements (Core vs. Family Pro) with a
/// persistent local cache (`entitlement_cache.json`) and a 7-day offline grace
/// period so offline devices keep working smoothly.
class EntitlementService {
  EntitlementService({
    required this.provider,
    required this.stateDir,
    this.offlineGraceDays = 7,
  });

  final BillingProvider provider;
  final Directory stateDir;
  final int offlineGraceDays;

  EntitlementSnapshot _snapshot = EntitlementSnapshot.free();
  bool _initialized = false;

  File get _cacheFile => File(p.join(stateDir.path, 'entitlement_cache.json'));

  EntitlementSnapshot get snapshot => _snapshot;

  SubscriptionTier effectiveTier({DateTime? now}) =>
      _snapshot.effectiveTierAt(now ?? DateTime.now());

  bool hasCore({DateTime? now}) => _snapshot.hasCoreAt(now ?? DateTime.now());

  bool hasFamilyPro({DateTime? now}) =>
      _snapshot.hasFamilyProAt(now ?? DateTime.now());

  bool isInOfflineGrace({DateTime? now}) =>
      _snapshot.isInOfflineGraceAt(now ?? DateTime.now());

  Future<void> initialize() async {
    if (_initialized) return;
    await stateDir.create(recursive: true);
    await _loadCache();
    _initialized = true;
  }

  /// Refreshes entitlement from the billing store. If offline or unconfigured,
  /// preserves the locally cached [EntitlementSnapshot] so the offline grace
  /// period continues uninterrupted.
  Future<EntitlementSnapshot> refresh({DateTime? now}) async {
    await initialize();
    final timestamp = now ?? DateTime.now();
    try {
      final fresh = await provider.fetchCurrentEntitlement();
      _snapshot = fresh.copyWith(
        lastVerifiedAt: timestamp,
        offlineGraceDays: offlineGraceDays,
      );
      await _saveCache();
    } catch (_) {
      // Offline or store unavailable: keep cached snapshot for grace period.
    }
    return _snapshot;
  }

  Future<List<OfferingPackage>> fetchOfferings() => provider.fetchOfferings();

  Future<EntitlementSnapshot> purchase(
    OfferingPackage package, {
    DateTime? now,
  }) async {
    await initialize();
    final timestamp = now ?? DateTime.now();
    final updated = await provider.purchasePackage(package);
    _snapshot = updated.copyWith(
      lastVerifiedAt: timestamp,
      offlineGraceDays: offlineGraceDays,
    );
    await _saveCache();
    return _snapshot;
  }

  Future<EntitlementSnapshot> restore({DateTime? now}) async {
    await initialize();
    final timestamp = now ?? DateTime.now();
    final restored = await provider.restorePurchases();
    _snapshot = restored.copyWith(
      lastVerifiedAt: timestamp,
      offlineGraceDays: offlineGraceDays,
    );
    await _saveCache();
    return _snapshot;
  }

  Future<void> _loadCache() async {
    if (!await _cacheFile.exists()) return;
    try {
      final decoded = jsonDecode(await _cacheFile.readAsString());
      if (decoded is Map<String, dynamic>) {
        _snapshot = EntitlementSnapshot.fromJson(decoded);
      }
    } catch (_) {}
  }

  Future<void> _saveCache() async {
    final encoded = jsonEncode(_snapshot.toJson());
    final tmp = File('${_cacheFile.path}.tmp');
    await tmp.writeAsString(encoded, flush: true);
    if (await _cacheFile.exists()) {
      await _cacheFile.delete();
    }
    await tmp.rename(_cacheFile.path);
  }
}
