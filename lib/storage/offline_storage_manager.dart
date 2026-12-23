import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:path/path.dart' as p;

import '../models/app_settings.dart';
import '../services/library_packs/pack_checks.dart';

class IncompatibleAppVersionException implements Exception {
  IncompatibleAppVersionException(this.requiredVersion, this.currentVersion);
  final String requiredVersion;
  final String currentVersion;

  @override
  String toString() =>
      'Card requires app version $requiredVersion (current: $currentVersion)';
}

class StorageCapExceededException implements Exception {
  StorageCapExceededException(
    this.bucketName,
    this.requestedBytes,
    this.capBytes,
  );
  final String bucketName;
  final int requestedBytes;
  final int capBytes;

  @override
  String toString() =>
      'Storage cap exceeded in $bucketName ($requestedBytes > $capBytes bytes)';
}

class StoredCardRecord {
  const StoredCardRecord({
    required this.cardId,
    required this.sizeBytes,
    required this.installedAt,
    required this.lastViewedAt,
    this.minAppVersion = '1.0.0',
  });

  final String cardId;
  final int sizeBytes;
  final DateTime installedAt;
  final DateTime lastViewedAt;
  final String minAppVersion;

  StoredCardRecord copyWith({DateTime? lastViewedAt, int? sizeBytes}) {
    return StoredCardRecord(
      cardId: cardId,
      sizeBytes: sizeBytes ?? this.sizeBytes,
      installedAt: installedAt,
      lastViewedAt: lastViewedAt ?? this.lastViewedAt,
      minAppVersion: minAppVersion,
    );
  }

  Map<String, dynamic> toJson() => {
    'cardId': cardId,
    'sizeBytes': sizeBytes,
    'installedAt': installedAt.toIso8601String(),
    'lastViewedAt': lastViewedAt.toIso8601String(),
    'minAppVersion': minAppVersion,
  };

  factory StoredCardRecord.fromJson(Map<String, dynamic> json) {
    return StoredCardRecord(
      cardId: (json['cardId'] ?? '').toString(),
      sizeBytes: (json['sizeBytes'] as num?)?.toInt() ?? 0,
      installedAt:
          DateTime.tryParse((json['installedAt'] ?? '').toString()) ??
          DateTime.now(),
      lastViewedAt:
          DateTime.tryParse((json['lastViewedAt'] ?? '').toString()) ??
          DateTime.now(),
      minAppVersion: (json['minAppVersion'] ?? '1.0.0').toString(),
    );
  }
}

/// Manages two completely isolated offline storage buckets:
/// - **Bucket 1 (`library_bank`)**: Rolling offline library queue sized by
///   play-time setting (`15 / 30 / 60 / 120 min`), atomic temp-folder unzip swap,
///   `min_app_version` manifest check, and LRU eviction (oldest viewed first).
/// - **Bucket 2 (`parent_studio`)**: Separate parent-configurable storage cap
///   so personal Parent Studio cards never crowd out Bucket 1.
class OfflineStorageManager {
  OfflineStorageManager({
    required this.rootDir,
    this.currentAppVersion = '1.0.0',
    this.bankDuration = OfflineBankDuration.min30,
    this.libraryBudgetBytesOverride,
    this.libraryMaxCardsOverride,
    this.parentStudioCapBytes = 250 * 1024 * 1024,
  });

  final Directory rootDir;
  final String currentAppVersion;

  OfflineBankDuration bankDuration;
  final int? libraryBudgetBytesOverride;
  final int? libraryMaxCardsOverride;
  int parentStudioCapBytes;

  final Map<String, StoredCardRecord> _bucket1Index = {};
  final Map<String, StoredCardRecord> _bucket2Index = {};
  final Map<String, StoredCardRecord> _quarantineIndex = {};

  /// Recalled card ids (A-RECALL-1), set by `CardRecallLedger`. A bundle for
  /// one of these is refused, whoever asks.
  Set<String> recalledLibraryIds = const {};

  Directory get libraryBucketDir =>
      Directory(p.join(rootDir.path, 'library_bank'));
  Directory get parentStudioBucketDir =>
      Directory(p.join(rootDir.path, 'parent_studio'));
  Directory get _stagingRootDir => Directory(p.join(rootDir.path, '.staging'));

  /// Saved copies of recalled cards. Outside both buckets, so the card server
  /// never serves them and they count toward no budget.
  Directory get libraryQuarantineDir =>
      Directory(p.join(rootDir.path, 'library_quarantine'));

  File get _bucket1IndexFile =>
      File(p.join(rootDir.path, 'bucket1_index.json'));
  File get _bucket2IndexFile =>
      File(p.join(rootDir.path, 'bucket2_index.json'));
  File get _quarantineIndexFile =>
      File(p.join(rootDir.path, 'quarantine_index.json'));

  int get libraryBudgetBytes =>
      libraryBudgetBytesOverride ?? bankDuration.budgetBytes;
  int get libraryMaxCards =>
      libraryMaxCardsOverride ?? bankDuration.targetCards;

  int get libraryUsedBytes =>
      _bucket1Index.values.fold(0, (sum, r) => sum + r.sizeBytes);
  int get parentStudioUsedBytes =>
      _bucket2Index.values.fold(0, (sum, r) => sum + r.sizeBytes);
  int get parentStudioRemainingBytes {
    final rem = parentStudioCapBytes - parentStudioUsedBytes;
    return rem < 0 ? 0 : rem;
  }

  Directory parentStudioCardDir(String cardId) =>
      Directory(p.join(parentStudioBucketDir.path, cardId));

  List<StoredCardRecord> get libraryRecords =>
      List.unmodifiable(_bucket1Index.values);
  List<StoredCardRecord> get parentStudioRecords =>
      List.unmodifiable(_bucket2Index.values);

  Future<void> initialize() async {
    await libraryBucketDir.create(recursive: true);
    await parentStudioBucketDir.create(recursive: true);
    await _stagingRootDir.create(recursive: true);
    await _loadIndex(_bucket1IndexFile, _bucket1Index);
    await _loadIndex(_bucket2IndexFile, _bucket2Index);
    await _loadIndex(_quarantineIndexFile, _quarantineIndex);
  }

  Future<void> updateQuotas({
    OfflineBankDuration? bankDuration,
    int? parentStudioCapBytes,
  }) async {
    if (bankDuration != null) {
      this.bankDuration = bankDuration;
      await _evictBucket1LruIfNeeded();
    }
    if (parentStudioCapBytes != null) {
      this.parentStudioCapBytes = parentStudioCapBytes;
    }
  }

  /// Semantic version comparison: returns true if [current] >= [minRequired].
  static bool isAppVersionCompatible(String current, String minRequired) {
    List<int> parse(String v) {
      final clean = v.split('+').first.split('-').first;
      final parts = clean.split('.');
      return [
        for (var i = 0; i < 3; i++)
          i < parts.length ? (int.tryParse(parts[i]) ?? 0) : 0,
      ];
    }

    final c = parse(current);
    final r = parse(minRequired);
    for (var i = 0; i < 3; i++) {
      if (c[i] != r[i]) return c[i] > r[i];
    }
    return true;
  }

  /// Atomically unzips and installs a library card bundle into Bucket 1.
  /// Checks `min_app_version`, extracts into a temp staging folder, validates
  /// `index.html`, swaps atomically, and runs Bucket 1 LRU eviction.
  ///
  /// Fails closed on approval (A-APPROVE-1): a single-card ZIP must carry a
  /// `manifest.json` with `state == "library"`; a missing manifest, missing
  /// state or any other state is refused. [packState] is the card's `state`
  /// from its pack manifest, already checked by `LibraryPackManager`; when it
  /// is `"library"` the ZIP may omit its own state, but a ZIP that names a
  /// different state is still refused. Only the ZIP's own top-level
  /// `manifest.json` can approve it. A manifest that cannot be read, or whose
  /// `age_set` or series fields are wrong, refuses the ZIP.
  Future<List<String>> installLibraryBundleZip({
    required String cardId,
    required List<int> zipBytes,
    String minAppVersion = '1.0.0',
    String? packState,
    DateTime? now,
  }) async {
    if (packState != null && packState != 'library') {
      throw FormatException('Unapproved library card state: $packState');
    }
    if (recalledLibraryIds.contains(cardId)) {
      throw const FormatException('Card was recalled');
    }

    if (!isAppVersionCompatible(currentAppVersion, minAppVersion)) {
      throw IncompatibleAppVersionException(minAppVersion, currentAppVersion);
    }

    final timestamp = now ?? DateTime.now();
    final stagingDir = Directory(
      p.join(
        _stagingRootDir.path,
        'lib_${cardId}_${timestamp.microsecondsSinceEpoch}',
      ),
    );
    await stagingDir.create(recursive: true);

    try {
      final archive = ZipDecoder().decodeBytes(zipBytes);
      var totalSize = 0;
      var hasIndexHtml = false;
      String? manifestMinVersion;
      String? zipState;

      final stagingNorm = p.normalize(stagingDir.path);
      for (final file in archive) {
        if (!file.isFile) continue;
        final destPath = p.normalize(p.join(stagingNorm, file.name));
        if (!p.isWithin(stagingNorm, destPath)) {
          throw const FormatException('Zip Slip path traversal blocked');
        }
        final outFile = File(destPath);
        await outFile.parent.create(recursive: true);
        final data = file.content as List<int>;
        await outFile.writeAsBytes(data, flush: true);
        totalSize += data.length;

        final base = p.basename(destPath).toLowerCase();
        if (base == 'index.html') hasIndexHtml = true;
        if (base == 'manifest.json') {
          final decoded = jsonDecode(utf8.decode(data));
          final isRoot = p.equals(p.dirname(destPath), stagingNorm);
          if (decoded is Map<String, dynamic>) {
            final state = decoded['state'];
            if (state != null && state != 'library') {
              throw FormatException('Unapproved library card state: $state');
            }
            if (isRoot) {
              zipState = state as String?;
              final fault = packCardFault(
                decoded,
                requireSeriesTotal: packState == null,
              );
              if (fault != null) {
                throw FormatException('Card bundle refused: $fault');
              }
            }
            if (decoded['min_app_version'] != null) {
              manifestMinVersion = decoded['min_app_version'].toString();
            }
          } else if (isRoot) {
            throw const FormatException('Card manifest.json is not an object');
          }
        }
      }

      if (manifestMinVersion != null &&
          !isAppVersionCompatible(currentAppVersion, manifestMinVersion)) {
        throw IncompatibleAppVersionException(
          manifestMinVersion,
          currentAppVersion,
        );
      }
      if (!hasIndexHtml) {
        throw const FormatException('Card bundle missing index.html');
      }
      if (zipState != 'library' && packState != 'library') {
        throw const FormatException(
          'Card bundle has no approved state (manifest.json state "library")',
        );
      }

      final targetDir = Directory(p.join(libraryBucketDir.path, cardId));
      await _atomicSwap(stagingDir, targetDir);

      _bucket1Index[cardId] = StoredCardRecord(
        cardId: cardId,
        sizeBytes: totalSize,
        installedAt: timestamp,
        lastViewedAt: timestamp,
        minAppVersion: manifestMinVersion ?? minAppVersion,
      );
      await _saveIndex(_bucket1IndexFile, _bucket1Index);
      return await _evictBucket1LruIfNeeded(protectedCardId: cardId);
    } finally {
      if (await stagingDir.exists()) {
        await stagingDir.delete(recursive: true);
      }
    }
  }

  /// Updates `lastViewedAt` for LRU tracking in Bucket 1.
  Future<void> markLibraryCardViewed(String cardId, {DateTime? now}) async {
    final existing = _bucket1Index[cardId];
    if (existing == null) return;
    _bucket1Index[cardId] = existing.copyWith(
      lastViewedAt: now ?? DateTime.now(),
    );
    await _saveIndex(_bucket1IndexFile, _bucket1Index);
  }

  /// Updates `lastViewedAt` for LRU Auto-Offload tracking in Bucket 2.
  Future<void> markParentStudioCardViewed(
    String cardId, {
    DateTime? now,
  }) async {
    final existing = _bucket2Index[cardId];
    if (existing == null) return;
    _bucket2Index[cardId] = existing.copyWith(
      lastViewedAt: now ?? DateTime.now(),
    );
    await _saveIndex(_bucket2IndexFile, _bucket2Index);
  }

  /// Safely offloads the oldest-viewed Bucket 2 cards that are verified as
  /// backed up in Family Cloud (`isBackedUpInCloud(cardId) == true`) until at
  /// least [targetFreeBytes] are available (or no backed-up candidates remain).
  ///
  /// Never touches Bucket 1 (`library_bank`) and never deletes unsynced
  /// local-only Parent Studio cards.
  Future<List<String>> offloadOldestParentStudioCards({
    required int targetFreeBytes,
    required bool Function(String cardId) isBackedUpInCloud,
    Set<String> protectedCardIds = const {},
  }) async {
    final offloaded = <String>[];
    if (targetFreeBytes <= 0) return offloaded;

    while (parentStudioRemainingBytes < targetFreeBytes) {
      final candidates = _bucket2Index.values
          .where(
            (r) =>
                !protectedCardIds.contains(r.cardId) &&
                isBackedUpInCloud(r.cardId),
          )
          .toList();
      if (candidates.isEmpty) break;

      // Oldest viewed first (LRU)
      candidates.sort((a, b) => a.lastViewedAt.compareTo(b.lastViewedAt));
      final victim = candidates.first;

      final dir = parentStudioCardDir(victim.cardId);
      if (await dir.exists()) {
        await dir.delete(recursive: true);
      }
      _bucket2Index.remove(victim.cardId);
      offloaded.add(victim.cardId);
    }

    if (offloaded.isNotEmpty) {
      await _saveIndex(_bucket2IndexFile, _bucket2Index);
    }
    return offloaded;
  }

  /// Installs or updates a Parent Studio card inside Bucket 2 (completely
  /// isolated from Bucket 1). Enforces Bucket 2's separate storage cap.
  Future<void> saveParentStudioCard({
    required String cardId,
    required Map<String, List<int>> files,
    DateTime? now,
  }) async {
    final newBytes = files.values.fold<int>(
      0,
      (sum, data) => sum + data.length,
    );
    final existingBytes = _bucket2Index[cardId]?.sizeBytes ?? 0;
    final projectedTotal = parentStudioUsedBytes - existingBytes + newBytes;

    if (projectedTotal > parentStudioCapBytes) {
      throw StorageCapExceededException(
        'parent_studio',
        projectedTotal,
        parentStudioCapBytes,
      );
    }

    final timestamp = now ?? DateTime.now();
    final stagingDir = Directory(
      p.join(
        _stagingRootDir.path,
        'studio_${cardId}_${timestamp.microsecondsSinceEpoch}',
      ),
    );
    await stagingDir.create(recursive: true);

    try {
      final stagingNorm = p.normalize(stagingDir.path);
      for (final entry in files.entries) {
        final destPath = p.normalize(p.join(stagingNorm, entry.key));
        if (!p.isWithin(stagingNorm, destPath)) {
          throw const FormatException('Invalid relative file path');
        }
        final outFile = File(destPath);
        await outFile.parent.create(recursive: true);
        await outFile.writeAsBytes(entry.value, flush: true);
      }

      final targetDir = Directory(p.join(parentStudioBucketDir.path, cardId));
      await _atomicSwap(stagingDir, targetDir);

      _bucket2Index[cardId] = StoredCardRecord(
        cardId: cardId,
        sizeBytes: newBytes,
        installedAt: timestamp,
        lastViewedAt: timestamp,
      );
      await _saveIndex(_bucket2IndexFile, _bucket2Index);
    } finally {
      if (await stagingDir.exists()) {
        await stagingDir.delete(recursive: true);
      }
    }
  }

  static final RegExp _plainCardId = RegExp(r'^[A-Za-z0-9_-]+$');

  bool hasQuarantinedLibraryCard(String cardId) =>
      _quarantineIndex.containsKey(cardId);

  /// Moves a recalled card's saved copy out of Bucket 1 into the quarantine
  /// folder. Nothing is deleted. Returns whether there was a copy to move.
  Future<bool> quarantineLibraryCard(String cardId) async {
    // The id names a folder and comes from a downloaded list.
    if (!_plainCardId.hasMatch(cardId)) return false;
    final record = _bucket1Index.remove(cardId);
    final from = Directory(p.join(libraryBucketDir.path, cardId));
    final hadCopy = await from.exists();
    if (hadCopy) {
      await libraryQuarantineDir.create(recursive: true);
      final to = Directory(p.join(libraryQuarantineDir.path, cardId));
      if (await to.exists()) {
        await to.delete(recursive: true);
      }
      await from.rename(to.path);
      final now = DateTime.now();
      _quarantineIndex[cardId] = record ??
          StoredCardRecord(
            cardId: cardId,
            sizeBytes: 0,
            installedAt: now,
            lastViewedAt: now,
          );
      await _saveIndex(_quarantineIndexFile, _quarantineIndex);
    }
    if (record != null) {
      await _saveIndex(_bucket1IndexFile, _bucket1Index);
    }
    return hadCopy;
  }

  /// Puts a quarantined copy back into Bucket 1 once its recall is lifted.
  /// Returns whether the card is in the bank afterwards.
  Future<bool> releaseLibraryCard(String cardId) async {
    final record = _quarantineIndex.remove(cardId);
    if (record == null) return false;
    await _saveIndex(_quarantineIndexFile, _quarantineIndex);
    final from = Directory(p.join(libraryQuarantineDir.path, cardId));
    if (!await from.exists()) return false;
    final to = Directory(p.join(libraryBucketDir.path, cardId));
    if (await to.exists()) {
      await from.delete(recursive: true);
    } else {
      await from.rename(to.path);
      _bucket1Index[cardId] = record;
      await _saveIndex(_bucket1IndexFile, _bucket1Index);
    }
    await _evictBucket1LruIfNeeded();
    return hasLibraryCard(cardId);
  }

  /// Deletes a quarantined copy. Only ever called when a grown-up asks.
  Future<void> deleteQuarantinedLibraryCard(String cardId) async {
    if (_quarantineIndex.remove(cardId) == null) return;
    final dir = Directory(p.join(libraryQuarantineDir.path, cardId));
    if (await dir.exists()) {
      await dir.delete(recursive: true);
    }
    await _saveIndex(_quarantineIndexFile, _quarantineIndex);
  }

  Future<bool> hasLibraryCard(String cardId) async {
    if (!_bucket1Index.containsKey(cardId)) return false;
    return Directory(p.join(libraryBucketDir.path, cardId)).exists();
  }

  Future<bool> hasParentStudioCard(String cardId) async {
    if (!_bucket2Index.containsKey(cardId)) return false;
    return Directory(p.join(parentStudioBucketDir.path, cardId)).exists();
  }

  /// Deletes a Parent Studio card from Bucket 2 (never touches Bucket 1).
  Future<bool> deleteParentStudioCard(String cardId) async {
    final removed = _bucket2Index.remove(cardId);
    final dir = parentStudioCardDir(cardId);
    final existed = await dir.exists();
    if (existed) {
      await dir.delete(recursive: true);
    }
    if (removed != null || existed) {
      await _saveIndex(_bucket2IndexFile, _bucket2Index);
      return true;
    }
    return false;
  }

  Future<List<String>> _evictBucket1LruIfNeeded({
    String? protectedCardId,
  }) async {
    final evicted = <String>[];

    while (libraryUsedBytes > libraryBudgetBytes ||
        _bucket1Index.length > libraryMaxCards) {
      final candidates = _bucket1Index.values
          .where((r) => r.cardId != protectedCardId)
          .toList();
      if (candidates.isEmpty) break;

      // Oldest viewed first (LRU)
      candidates.sort((a, b) => a.lastViewedAt.compareTo(b.lastViewedAt));
      final victim = candidates.first;

      final dir = Directory(p.join(libraryBucketDir.path, victim.cardId));
      if (await dir.exists()) {
        await dir.delete(recursive: true);
      }
      _bucket1Index.remove(victim.cardId);
      evicted.add(victim.cardId);
    }

    if (evicted.isNotEmpty) {
      await _saveIndex(_bucket1IndexFile, _bucket1Index);
    }
    return evicted;
  }

  Future<void> _atomicSwap(Directory stagingDir, Directory targetDir) async {
    Directory? backupDir;
    if (await targetDir.exists()) {
      backupDir = Directory(
        '${targetDir.path}.old_${DateTime.now().microsecondsSinceEpoch}',
      );
      await targetDir.rename(backupDir.path);
    }
    try {
      await stagingDir.rename(targetDir.path);
    } catch (err) {
      if (backupDir != null && await backupDir.exists()) {
        await backupDir.rename(targetDir.path);
      }
      rethrow;
    }
    if (backupDir != null && await backupDir.exists()) {
      await backupDir.delete(recursive: true);
    }
  }

  Future<void> _loadIndex(
    File file,
    Map<String, StoredCardRecord> target,
  ) async {
    target.clear();
    if (!await file.exists()) return;
    try {
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is Map<String, dynamic>) {
        for (final entry in decoded.entries) {
          if (entry.value is Map<String, dynamic>) {
            target[entry.key] = StoredCardRecord.fromJson(
              entry.value as Map<String, dynamic>,
            );
          }
        }
      }
    } catch (_) {}
  }

  Future<void> _saveIndex(
    File file,
    Map<String, StoredCardRecord> source,
  ) async {
    final encoded = jsonEncode({
      for (final e in source.entries) e.key: e.value.toJson(),
    });
    final tmp = File('${file.path}.tmp');
    await tmp.writeAsString(encoded, flush: true);
    if (await file.exists()) {
      await file.delete();
    }
    await tmp.rename(file.path);
  }
}
