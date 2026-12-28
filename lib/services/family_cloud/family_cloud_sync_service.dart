import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import '../../models/parent_studio_card.dart';
import '../../storage/parent_studio_repository.dart';
import '../../studio/ytscard_bundler.dart';
import 'family_cloud_models.dart';
import 'family_cloud_provider.dart';

/// Thrown when a single-card transfer is refused because the family allows
/// Wi-Fi only and the device is not on Wi-Fi. Nothing was sent or fetched.
class WifiRequiredException implements Exception {
  const WifiRequiredException();

  @override
  String toString() => 'Family Cloud is waiting for Wi-Fi';
}

/// Cross-platform Family Cloud Sync Engine (iOS + Android, Zero Gatekeeping).
///
/// - **Equal publishing rights**: Any connected parent or remote family
///   contributor uploads `.ytscard` bundles straight into the shared family
///   folder without requiring approval from a gatekeeper device.
/// - **Incremental ETag sync**: Tracks synced card IDs & ETags in
///   `family_sync_state.json` so already-downloaded cards are not re-fetched.
/// - **Recipient filtering & Zip Slip safety**: Validates every downloaded
///   `.ytscard` ZIP via [YtsCardBundler.unpackFromZipBytes] before saving and
///   respects `recipient_profile_ids` for the active child device.
/// - **Resilient offline queue**: Failed uploads are queued in
///   `pendingUploadIds` and automatically retried on the next Wi-Fi sync.
/// - **Wi-Fi only by default**: every transfer asks [canUseNetwork] first. Off
///   Wi-Fi nothing is sent or fetched; uploads wait in the queue.
class FamilyCloudSyncService {
  FamilyCloudSyncService({
    required this.provider,
    required this.repository,
    required this.stateDir,
    this.connectivityChecker = const DefaultNetworkConnectivityChecker(),
    this.wifiOnly = true,
  });

  final FamilyCloudProvider provider;
  final ParentStudioRepository repository;
  final Directory stateDir;
  final NetworkConnectivityChecker connectivityChecker;
  bool wifiOnly;

  final Map<String, SyncedCardMeta> _syncedCards = {};
  final Set<String> _pendingUploadIds = {};
  DateTime? _lastSyncAt;
  bool _initialized = false;

  File get _stateFile => File(p.join(stateDir.path, 'family_sync_state.json'));

  Map<String, SyncedCardMeta> get syncedCards => Map.unmodifiable(_syncedCards);
  Set<String> get pendingUploadIds => Set.unmodifiable(_pendingUploadIds);
  DateTime? get lastSyncAt => _lastSyncAt;

  bool isCardSyncedToCloud(String cardId) => _syncedCards.containsKey(cardId);

  /// Whether a transfer may run now: on Wi-Fi, or when a parent switched
  /// "Sync on Wi-Fi Only" off, or for one pass with [forceCellular].
  Future<bool> canUseNetwork({bool forceCellular = false}) async =>
      !wifiOnly || forceCellular || await connectivityChecker.isOnWifi();

  /// Uploads a lightweight remote Transition Timer payload when network rules
  /// (A-CLOUD-1) allow it. Returns false if deferred (off Wi-Fi) or if the
  /// provider does not support timer state sync.
  Future<bool> publishTimerState(
    RemoteTransitionTimerPayload payload, {
    bool forceCellular = false,
  }) async {
    if (!await canUseNetwork(forceCellular: forceCellular)) return false;
    final p = provider;
    if (p is! TransitionTimerCloudProvider) return false;
    await p.uploadTimerState(payload);
    return true;
  }

  /// Downloads the remote Transition Timer payload when network rules
  /// (A-CLOUD-1) allow it. Returns null when off Wi-Fi or none exists.
  Future<RemoteTransitionTimerPayload?> fetchTimerState({
    bool forceCellular = false,
  }) async {
    if (!await canUseNetwork(forceCellular: forceCellular)) return null;
    final p = provider;
    if (p is! TransitionTimerCloudProvider) return null;
    return p.downloadTimerState();
  }

  Future<void> _requireNetwork() async {
    if (!await canUseNetwork()) throw const WifiRequiredException();
  }

  Future<void> initialize() async {
    if (_initialized) return;
    await stateDir.create(recursive: true);
    await _loadState();
    _initialized = true;
  }

  /// Publishes a local Bucket 2 card to the shared Family Cloud folder.
  /// If off Wi-Fi, offline or the upload fails, queues [cardId] for automatic retry on the
  /// next Wi-Fi sync.
  Future<bool> publishLocalCard(String cardId, {DateTime? now}) async {
    await initialize();
    final timestamp = now ?? DateTime.now();
    try {
      await _requireNetwork();
      final zipBytes = await repository.exportYtsCardBytes(cardId);
      final etag = await provider.uploadCard(cardId: cardId, zipBytes: zipBytes);
      _syncedCards[cardId] = SyncedCardMeta(
        cardId: cardId,
        etag: etag,
        syncedAt: timestamp,
        uploadedByLocal: true,
        offloadedLocally: false,
        sizeBytes: zipBytes.length,
      );
      _pendingUploadIds.remove(cardId);
      await _saveState();
      return true;
    } catch (_) {
      _pendingUploadIds.add(cardId);
      await _saveState();
      return false;
    }
  }

  /// Validates and uploads `.ytscard` ZIP bytes directly to the shared Family
  /// Cloud folder (used by remote Contributor Mode).
  Future<ParentStudioCardManifest> publishBundleBytesDirectly(
    Uint8List zipBytes, {
    DateTime? now,
  }) async {
    await initialize();
    final unpacked = YtsCardBundler.unpackFromZipBytes(zipBytes);
    await _requireNetwork();
    final etag = await provider.uploadCard(
      cardId: unpacked.manifest.id,
      zipBytes: zipBytes,
    );
    _syncedCards[unpacked.manifest.id] = SyncedCardMeta(
      cardId: unpacked.manifest.id,
      etag: etag,
      syncedAt: now ?? DateTime.now(),
      uploadedByLocal: true,
      offloadedLocally: false,
      sizeBytes: zipBytes.length,
    );
    _pendingUploadIds.remove(unpacked.manifest.id);
    await _saveState();
    return unpacked.manifest;
  }

  /// Marks a card as locally offloaded (still safely stored in Family Cloud) so
  /// incremental sync does not immediately re-download it unless explicitly
  /// requested.
  Future<void> markOffloadedLocally(String cardId) async {
    await initialize();
    final existing = _syncedCards[cardId];
    if (existing == null) return;
    _syncedCards[cardId] = existing.copyWith(offloadedLocally: true);
    await _saveState();
  }

  /// Re-downloads a previously offloaded card from Family Cloud back into
  /// Bucket 2 on demand.
  Future<ParentStudioCardManifest> restoreOffloadedCard(
    String cardId, {
    DateTime? now,
  }) async {
    await initialize();
    await _requireNetwork();
    final zipBytes = await provider.downloadCard(cardId);
    final manifest = await repository.importYtsCardBytes(zipBytes, now: now);
    final existing = _syncedCards[cardId];
    if (existing != null) {
      _syncedCards[cardId] = existing.copyWith(
        offloadedLocally: false,
        syncedAt: now ?? DateTime.now(),
      );
      await _saveState();
    }
    return manifest;
  }

  /// Safely offloads oldest-viewed local Bucket 2 cards that are verified as
  /// synced in Family Cloud when Bucket 2 approaches its cap or needs room for
  /// [neededBytes]. Never touches Bucket 1 or unsynced local-only cards.
  Future<List<String>> autoOffloadBucket2IfNeeded({
    int neededBytes = 0,
    double highWaterMark = 0.90,
    Set<String> protectedCardIds = const {},
  }) async {
    await initialize();
    final cap = repository.capBytes;
    if (cap <= 0) return const [];

    final targetHeadroomFromRatio = ((1.0 - highWaterMark) * cap).round();
    final targetFree = neededBytes > targetHeadroomFromRatio
        ? neededBytes
        : (repository.usageFraction >= highWaterMark
            ? targetHeadroomFromRatio
            : 0);
    if (targetFree <= 0) return const [];

    final offloaded = await repository.storage.offloadOldestParentStudioCards(
      targetFreeBytes: targetFree,
      isBackedUpInCloud: isCardSyncedToCloud,
      protectedCardIds: protectedCardIds,
    );
    for (final id in offloaded) {
      final existing = _syncedCards[id];
      if (existing != null) {
        _syncedCards[id] = existing.copyWith(offloadedLocally: true);
      }
    }
    if (offloaded.isNotEmpty) {
      await _saveState();
    }
    return offloaded;
  }

  /// Runs a full bidirectional incremental sync pass:
  /// 1. Checks Wi-Fi requirement (unless [forceCellular] is true).
  /// 2. Uploads pending local Bucket 2 cards (equal publishing rights).
  /// 3. Lists remote `.ytscard` files and downloads only new or updated ETags.
  /// 4. Validates every downloaded ZIP with Zip Slip guard and filters by
  ///    [deviceProfileIds] if provided.
  Future<FamilySyncResult> syncNow({
    List<String>? deviceProfileIds,
    bool forceCellular = false,
    bool uploadLocalCards = true,
    bool autoOffloadEnabled = true,
    bool autoApproveFamilyUploads = true,
    String? targetProfileId,
    String? sourceFolderId,
    Future<List<String>> Function(int neededBytes)? beforeDownloadEvict,
    DateTime? now,
  }) async {
    await initialize();
    final timestamp = now ?? DateTime.now();

    if (!await canUseNetwork(forceCellular: forceCellular)) {
      return FamilySyncResult(skippedDueToOffline: true, syncedAt: timestamp);
    }

    final uploadedIds = <String>[];
    final downloadedIds = <String>[];
    final skippedIds = <String>[];
    final offloadedIds = <String>[];
    final failedIds = <String, String>{};

    // Step 1: Upload local cards not yet synced + retry pending uploads.
    if (uploadLocalCards) {
      final localCards = await repository.listCards();
      final localMap = {for (final c in localCards) c.id: c};
      final toUpload = <String>{
        for (final pendingId in _pendingUploadIds)
          if (targetProfileId == null ||
              (localMap[pendingId]?.recipientProfileIds.contains(targetProfileId) ?? false))
            pendingId,
        for (final card in localCards)
          if (!_syncedCards.containsKey(card.id) &&
              (targetProfileId == null ||
                  card.recipientProfileIds.contains(targetProfileId)))
            card.id,
      };

      for (final cardId in toUpload) {
        final existsLocally = await repository.storage.hasParentStudioCard(cardId);
        if (!existsLocally) {
          _pendingUploadIds.remove(cardId);
          continue;
        }
        try {
          final zipBytes = await repository.exportYtsCardBytes(cardId);
          final etag = await provider.uploadCard(
            cardId: cardId,
            zipBytes: zipBytes,
          );
          _syncedCards[cardId] = SyncedCardMeta(
            cardId: cardId,
            etag: etag,
            syncedAt: timestamp,
            uploadedByLocal: true,
            offloadedLocally: false,
            sizeBytes: zipBytes.length,
          );
          _pendingUploadIds.remove(cardId);
          uploadedIds.add(cardId);
        } catch (err) {
          _pendingUploadIds.add(cardId);
          failedIds[cardId] = 'Upload failed: $err';
        }
      }
    }

    // Step 2: List remote cards and pull new/changed ETags incrementally.
    final List<RemoteCardEntry> remoteEntries;
    try {
      remoteEntries = await provider.listCards();
    } catch (err) {
      await _saveState();
      return FamilySyncResult(
        uploadedIds: uploadedIds,
        failedIds: {...failedIds, '_list': 'List failed: $err'},
        skippedDueToOffline: err is SocketException,
        syncedAt: timestamp,
      );
    }

    for (final entry in remoteEntries) {
      final existing = _syncedCards[entry.cardId];
      if (existing != null && existing.etag == entry.etag) {
        // Already synced at this ETag (either present locally or intentionally
        // offloaded). Do not re-fetch.
        skippedIds.add(entry.cardId);
        continue;
      }

      try {
        final zipBytes = await provider.downloadCard(entry.cardId);
        // Validate ZIP integrity & Zip Slip before touching Bucket 2.
        final unpacked = YtsCardBundler.unpackFromZipBytes(zipBytes);

        // Respect recipient_profile_ids for this device if provided.
        if (targetProfileId == null &&
            deviceProfileIds != null &&
            deviceProfileIds.isNotEmpty &&
            !_matchesAnyProfile(unpacked.manifest, deviceProfileIds)) {
          _syncedCards[entry.cardId] = SyncedCardMeta(
            cardId: entry.cardId,
            etag: entry.etag,
            syncedAt: timestamp,
            uploadedByLocal: false,
            offloadedLocally: true,
            sizeBytes: zipBytes.length,
          );
          skippedIds.add(entry.cardId);
          continue;
        }

        // Optional Bucket 2 Auto-Offload hook before saving when near cap.
        if (repository.wouldExceedCap(
          unpacked.totalBytes,
          replacingCardId: unpacked.manifest.id,
        )) {
          if (beforeDownloadEvict != null) {
            final freed = await beforeDownloadEvict(unpacked.totalBytes);
            offloadedIds.addAll(freed);
          } else if (autoOffloadEnabled) {
            final freed = await autoOffloadBucket2IfNeeded(
              neededBytes: unpacked.totalBytes,
              protectedCardIds: {unpacked.manifest.id},
            );
            offloadedIds.addAll(freed);
          }
        }

        final imported =
            await repository.importYtsCardBytes(zipBytes, now: timestamp);
        final updatedRecipients = targetProfileId != null
            ? <String>[targetProfileId]
            : imported.recipientProfileIds;
        await repository.updateCardMetadata(
          imported.copyWith(
            recipientProfileIds: updatedRecipients,
            receivedAt: timestamp,
            uploadedByContributor: true,
            approvalStatus: autoApproveFamilyUploads
                ? FamilyCardApprovalStatus.approved
                : FamilyCardApprovalStatus.pendingReview,
            sourceFolderId: sourceFolderId,
          ),
          now: timestamp,
        );
        _syncedCards[entry.cardId] = SyncedCardMeta(
          cardId: entry.cardId,
          etag: entry.etag,
          syncedAt: timestamp,
          uploadedByLocal: false,
          offloadedLocally: false,
          sizeBytes: zipBytes.length,
        );
        downloadedIds.add(entry.cardId);
      } catch (err) {
        failedIds[entry.cardId] = 'Download/import failed: $err';
      }
    }

    _lastSyncAt = timestamp;
    await _saveState();

    return FamilySyncResult(
      uploadedIds: uploadedIds,
      downloadedIds: downloadedIds,
      skippedIds: skippedIds,
      offloadedIds: offloadedIds,
      failedIds: failedIds,
      syncedAt: timestamp,
    );
  }

  static bool _matchesAnyProfile(
    ParentStudioCardManifest manifest,
    List<String> deviceProfileIds,
  ) {
    if (manifest.isForAllKids) return true;
    for (final pid in deviceProfileIds) {
      if (manifest.recipientProfileIds.contains(pid)) return true;
    }
    return false;
  }

  Future<void> _loadState() async {
    _syncedCards.clear();
    _pendingUploadIds.clear();
    if (!await _stateFile.exists()) return;
    try {
      final decoded = jsonDecode(await _stateFile.readAsString());
      if (decoded is! Map<String, dynamic>) return;
      final rawSynced = decoded['syncedCards'];
      if (rawSynced is Map<String, dynamic>) {
        for (final entry in rawSynced.entries) {
          if (entry.value is Map<String, dynamic>) {
            _syncedCards[entry.key] =
                SyncedCardMeta.fromJson(entry.value as Map<String, dynamic>);
          }
        }
      }
      final rawPending = (decoded['pendingUploadIds'] as List?) ?? const [];
      for (final id in rawPending) {
        final s = id.toString();
        if (s.isNotEmpty) _pendingUploadIds.add(s);
      }
      if (decoded['lastSyncAt'] != null) {
        _lastSyncAt = DateTime.tryParse(decoded['lastSyncAt'].toString());
      }
    } catch (_) {}
  }

  Future<void> _saveState() async {
    final encoded = jsonEncode({
      'schemaVersion': 1,
      'lastSyncAt': _lastSyncAt?.toIso8601String(),
      'pendingUploadIds': _pendingUploadIds.toList(),
      'syncedCards': {
        for (final e in _syncedCards.entries) e.key: e.value.toJson(),
      },
    });
    final tmp = File('${_stateFile.path}.tmp');
    await tmp.writeAsString(encoded, flush: true);
    if (await _stateFile.exists()) {
      await _stateFile.delete();
    }
    await tmp.rename(_stateFile.path);
  }
}
