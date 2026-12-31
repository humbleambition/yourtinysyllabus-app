import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../../models/app_settings.dart';
import '../../models/kid_profile.dart';
import '../../engine/ladder_gate.dart';
import '../../models/learning_card.dart';
import '../../models/taxonomy.dart';
import '../../storage/offline_storage_manager.dart';
import '../family_cloud/family_cloud_provider.dart';
import 'card_recalls.dart';
import 'library_pack_client.dart';
import 'library_pack_models.dart';
import 'library_pack_source.dart';
import 'taxonomy_tile_cache.dart';

/// Manages Pipeline 1: Public Approved Library Packs served read-only from our
/// VPS via plain HTTPS `GET` (zero cookies, zero tracking) into Bucket 1.
///
/// Enforces:
/// - **Exclusive `state == "library"` filter**: unapproved cards are rejected.
/// - **Series integrity & resume**: prefetches unplayed episodes in strict
///   ascending `series_index` order starting after `profile.seriesProgress`.
/// - **Offline Bank & Wi-Fi queueing**:
///   * On Wi-Fi: maintains the parent's `15 / 30 / 60 / 120` minute offline
///     buffer and prefetches the next unplayed card when a card completes/plays.
///   * Off Wi-Fi (offline or cellular with mobile data disabled by default):
///     makes **ZERO** network requests and plays cleanly from Bucket 1 cache.
/// - **Configurable source** ([source]): bundled/local only, or a remote
///   manifest with an optional CDN for the ZIPs. A refused address, a missing
///   or an invalid manifest installs nothing and leaves the bank as it was.
/// - **Revocation is not deletion** (A-REVOKE-1): a card that loses `library`
///   in a later manifest is never downloaded again, but a copy already in the
///   bank stays and keeps playing until normal space clean-up removes it.
/// - **Recall is separate** (A-RECALL-1): only a card named in the index's
///   `recalls` list is taken out of the feed, and its saved copy is set aside,
///   not deleted ([recalls]).
class LibraryPackManager {
  LibraryPackManager({
    required this.storage,
    required this.httpClient,
    required this.stateDir,
    this.connectivityChecker = const DefaultNetworkConnectivityChecker(),
    LibraryPackSourceConfig? source,
    String baseUrl = LibraryPackSourceConfig.defaultManifestUrl,
  }) : source = source ?? LibraryPackSourceConfig(manifestUrl: baseUrl);

  final OfflineStorageManager storage;
  final LibraryPackHttpClient httpClient;
  final Directory stateDir;
  final NetworkConnectivityChecker connectivityChecker;

  /// Can be changed at any time; a sync pass that is running stops at its next
  /// step when it was started for another source.
  LibraryPackSourceConfig source;

  /// Recalled cards and the notes a grown-up sees about them.
  late final CardRecallLedger recalls =
      CardRecallLedger(storage: storage, stateDir: stateDir);

  /// Verified offline cache for `/packs/tiles/*.webp` animated & poster tiles.
  late final TaxonomyTileCache tileCache =
      TaxonomyTileCache(stateDir: stateDir);

  /// Latest parsed two-axis taxonomy from cached `index.json` (defaults when
  /// no remote index has been cached yet).
  PackTaxonomy get taxonomy {
    final raw = _cachedManifestBodies['index.json'];
    if (raw != null) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map<String, dynamic>) {
          final parsed = PackTaxonomy.tryFromJson(decoded['taxonomy']);
          if (parsed != null) return parsed;
        }
      } catch (_) {}
    }
    return PackTaxonomy.defaults;
  }

  final Map<String, LearningCard> _cachedCatalog = {};
  final Map<String, String> _etags = {};
  final Map<String, String> _cachedManifestBodies = {};

  /// Index address the ETags and manifests above were read from. They mean
  /// nothing at another source, so they are dropped once a new one answers.
  String _syncStateSource = '';
  bool _initialized = false;

  File get _catalogFile => File(p.join(stateDir.path, 'library_catalog.json'));
  File get _syncStateFile => File(p.join(stateDir.path, 'pack_sync_state.json'));

  List<LearningCard> get cachedLibraryCards => _cachedCatalog.values
      .where(
        (c) =>
            c.source == CardSourceBucket.library &&
            c.status == CardReviewStatus.reviewed,
      )
      .toList();

  /// Ladder rungs carried by an approved, compatible card in the last pack
  /// manifests read (fresh or cached), limited to cards this child's parent
  /// settings let through ([LadderGate.isReachable]). The feed and the bank
  /// hold a card back for a missing prerequisite only while it is in this set;
  /// a rung no pack ships cannot wedge the cards above it.
  Set<String> shippedLadderRungsFor(KidProfile profile) {
    final rungs = <String>{};
    for (final entry in _cachedManifestBodies.entries) {
      if (entry.key == 'index.json') continue;
      final manifest = _parsedManifest(entry.key, entry.value);
      if (manifest == null) continue;
      for (final card in manifest.cards) {
        final rung = card.ladderRungId;
        if (rung == null || rung.isEmpty) continue;
        if (!card.isApprovedLibraryCard) continue;
        // A recalled card will never arrive, so its rung holds nothing back.
        if (recalls.isRecalled(card.id)) continue;
        if (!OfflineStorageManager.isAppVersionCompatible(
          storage.currentAppVersion,
          card.minAppVersion,
        )) {
          continue;
        }
        if (!LadderGate.isReachable(card.toLearningCard(), profile)) continue;
        rungs.add(rung);
      }
    }
    return rungs;
  }

  final Map<String, (String, LibraryPackManifest?)> _parsedManifests = {};

  LibraryPackManifest? _parsedManifest(String key, String body) {
    final hit = _parsedManifests[key];
    if (hit != null && identical(hit.$1, body)) return hit.$2;
    LibraryPackManifest? parsed;
    try {
      parsed = LibraryPackManifest.fromJson(
        jsonDecode(body) as Map<String, dynamic>,
      );
    } catch (_) {
      parsed = null;
    }
    _parsedManifests[key] = (body, parsed);
    return parsed;
  }

  Future<void> initialize() async {
    if (_initialized) return;
    await stateDir.create(recursive: true);
    await _loadCatalog();
    await _loadSyncState();
    await recalls.load();
    await tileCache.loadExisting();
    await _pruneMissingFromBucket1();
    _initialized = true;
  }

  /// Estimates remaining unplayed cached minutes in Bucket 1 for [profile].
  int unplayedCachedSeconds(KidProfile profile, {DateTime? now}) {
    final childAge = profile.ageInYears(now);
    final seenIds = profile.recentlySeen.map((r) => r.cardId).toSet();
    final cached = cachedLibraryCards;
    final ladderGate =
        LadderGate(cached, pendingRungs: shippedLadderRungsFor(profile));
    var totalSeconds = 0;

    for (final card in cached) {
      if (card.isExcludedFromNormalFeed) continue;
      if (childAge < card.minAge || childAge > card.maxAge) continue;
      // A ladder-locked card cannot be played yet, so it does not fill the bank.
      if (!ladderGate.isUnlocked(card, profile, childAge)) continue;
      if (!card.isEnabledForTopics(profile.enabledTopics)) continue;
      if (!_hasEnabledLanguage(card, profile)) continue;
      if (seenIds.contains(card.id)) continue;
      if (card.seriesId != null &&
          card.seriesOrder != null &&
          card.seriesOrder! <= (profile.seriesProgress[card.seriesId!] ?? 0)) {
        continue;
      }
      totalSeconds += card.estimatedSeconds;
    }
    return totalSeconds;
  }

  int unplayedCachedMinutes(KidProfile profile, {DateTime? now}) {
    return (unplayedCachedSeconds(profile, now: now) / 60).ceil();
  }

  /// Called as each card is played/completed:
  /// - On Wi-Fi (or if cellular downloads are explicitly enabled), prefetches the
  ///   next unplayed approved card from the back of the queue to maintain the
  ///   target offline buffer.
  /// - Off Wi-Fi, performs **zero** network requests.
  Future<PackSyncReport> onCardPlayed({
    required KidProfile profile,
    required OfflineBankDuration targetDuration,
    bool allowCellular = false,
    DateTime? now,
  }) {
    return syncAndRefillBuffer(
      profile: profile,
      targetDuration: targetDuration,
      allowCellular: allowCellular,
      maxDownloadsThisPass: 1,
      now: now,
    );
  }

  /// Fetches `/packs/index.json` + compatible pack manifests and prefetches
  /// approved (`state == "library"`) cards in strict series order until the
  /// parent's chosen minute buffer (`15 / 30 / 60 / 120` min) is satisfied.
  Future<PackSyncReport> syncAndRefillBuffer({
    required KidProfile profile,
    required OfflineBankDuration targetDuration,
    bool allowCellular = false,
    int? maxDownloadsThisPass,
    DateTime? now,
  }) async {
    await initialize();
    await _pruneMissingFromBucket1();

    final targetSeconds = targetDuration.minutes * 60;
    final currentSeconds = unplayedCachedSeconds(profile, now: now);

    if (maxDownloadsThisPass != null && currentSeconds >= targetSeconds) {
      return PackSyncReport(
        cachedUnplayedMinutes: (currentSeconds / 60).ceil(),
        targetMinutes: targetDuration.minutes,
      );
    }

    final active = source.resolve();
    if (!active.isRemote) {
      return PackSyncReport(
        skippedLocalOnly: true,
        failedIds: {if (active.problem != null) 'source': active.problem!},
        cachedUnplayedMinutes: (currentSeconds / 60).ceil(),
        targetMinutes: targetDuration.minutes,
      );
    }
    bool sourceChanged() => source.resolve() != active;

    if (!allowCellular) {
      final onWifi = await connectivityChecker.isOnWifi();
      if (!onWifi) {
        return PackSyncReport(
          skippedDueToOffline: true,
          cachedUnplayedMinutes: (currentSeconds / 60).ceil(),
          targetMinutes: targetDuration.minutes,
        );
      }
    }

    final downloadedIds = <String>[];
    final rejectedUnapprovedIds = <String>[];
    final refusedCards = <String, String>{};
    final failedIds = <String, String>{};
    final RecallChange recallChange;

    final sourceKey = active.indexUri.toString();
    final LibraryPackIndex packIndex;
    try {
      final sameSource = _syncStateSource == sourceKey;
      final (index, body, etag) = await _fetchChecked(
        active.indexUri!,
        cachedBody: sameSource ? _cachedManifestBodies['index.json'] : null,
        cachedEtag: sameSource ? _etags['index.json'] : null,
        parse: LibraryPackIndex.fromJson,
      );
      if (sourceChanged()) return _stoppedReport(profile, targetDuration, now);
      if (_syncStateSource != sourceKey) {
        _etags.clear();
        _cachedManifestBodies.clear();
        _syncStateSource = sourceKey;
      }
      _remember('index.json', body, etag);
      packIndex = index;
      // Recalls first, before anything is downloaded on this pass.
      recallChange = await _applyRecalls(index.recalls, now);
      // Sync verified animated WebP + static poster tiles on the same Wi-Fi pass.
      if (index.taxonomy != null && !sourceChanged()) {
        final tileFailures = await tileCache.syncTiles(
          index.taxonomy!,
          source: active,
          httpClient: httpClient,
          isCancelled: sourceChanged,
        );
        for (final entry in tileFailures.entries) {
          failedIds[entry.key] = entry.value;
        }
      }
    } catch (err) {
      return PackSyncReport(
        skippedDueToOffline: err is SocketException,
        failedIds: {'index.json': err.toString()},
        cachedUnplayedMinutes: (currentSeconds / 60).ceil(),
        targetMinutes: targetDuration.minutes,
      );
    }

    // Forget manifests of packs the index no longer lists, so a retired pack's
    // rungs stop counting as shipped (see [shippedLadderRungsFor]).
    final listedManifests = {for (final s in packIndex.packs) s.manifestPath};
    _cachedManifestBodies.removeWhere(
      (key, _) => key != 'index.json' && !listedManifests.contains(key),
    );
    _etags.removeWhere(
      (key, _) => key != 'index.json' && !listedManifests.contains(key),
    );

    final childAge = profile.ageInYears(now);
    final candidateCards = <PackCardDescriptor>[];

    for (final summary in packIndex.packs) {
      if (!OfflineStorageManager.isAppVersionCompatible(
        storage.currentAppVersion,
        summary.minAppVersion,
      )) {
        continue;
      }
      if (childAge < summary.minAge || childAge > summary.maxAge) continue;
      if (!summary.excludeFromNormalFeed &&
          !profile.enabledTopics.contains(summary.topic) &&
          !taxonomy
              .mappedTopicsForLegacy(summary.topic)
              .any(profile.enabledTopics.contains)) {
        continue;
      }

      final manifestKey = summary.manifestPath;
      try {
        final (manifest, body, etag) = await _fetchChecked(
          active.manifestUri(manifestKey),
          cachedBody: _cachedManifestBodies[manifestKey],
          cachedEtag: _etags[manifestKey],
          parse: LibraryPackManifest.fromJson,
        );
        if (sourceChanged()) return _stoppedReport(profile, targetDuration, now);
        if (manifest.packId != summary.packId) {
          throw FormatException(
            'Manifest is for pack "${manifest.packId}", not "${summary.packId}"',
          );
        }
        _remember(manifestKey, body, etag);
        refusedCards.addAll(manifest.refused);
        for (final card in manifest.cards) {
          if (!card.isApprovedLibraryCard) {
            rejectedUnapprovedIds.add(card.id);
            continue;
          }
          if (recalls.isRecalled(card.id)) {
            refusedCards[card.id] = 'recalled';
            continue;
          }
          if (!OfflineStorageManager.isAppVersionCompatible(
            storage.currentAppVersion,
            card.minAppVersion,
          )) {
            continue;
          }
          if (childAge < card.minAge || childAge > card.maxAge) continue;
          if (!card.excludeFromNormalFeed &&
              !summary.excludeFromNormalFeed &&
              !card.toLearningCard().isEnabledForTopics(profile.enabledTopics)) {
            continue;
          }
          if (!_hasEnabledLanguage(card.toLearningCard(), profile)) continue;
          candidateCards.add(card);
        }
      } catch (err) {
        failedIds[manifestKey] = err.toString();
      }
    }

    // Order candidates: series cards strictly ascending after seriesProgress,
    // followed by standalone cards not yet cached.
    final orderedCandidates = _orderDownloadCandidates(candidateCards, profile);

    var bufferedSeconds = unplayedCachedSeconds(profile, now: now);

    for (final descriptor in orderedCandidates) {
      if (maxDownloadsThisPass != null &&
          downloadedIds.length >= maxDownloadsThisPass) {
        break;
      }
      if (sourceChanged()) break;
      final alreadyCached = await storage.hasLibraryCard(descriptor.id);
      final sameVersion = descriptor.sha256.isEmpty ||
          _cachedCatalog[descriptor.id]?.sha256 == descriptor.sha256;
      if (alreadyCached &&
          _cachedCatalog.containsKey(descriptor.id) &&
          sameVersion) {
        continue;
      }
      // Allow in-place SHA-256 replacement of an already-cached card (for
      // example after a safety-swapped card ZIP replaces an older copy) even
      // when the offline bank is at capacity.
      final isVersionSwap = alreadyCached && !sameVersion;
      final isTransitionBankCard = descriptor.excludeFromNormalFeed;
      if (!isVersionSwap &&
          ((!isTransitionBankCard && bufferedSeconds >= targetSeconds) ||
              storage.libraryRecords.length >= targetDuration.targetCards)) {
        if (!isTransitionBankCard) continue;
        break;
      }

      try {
        final zipBytes =
            await _fetchBundle(active.bundleUris(descriptor.bundlePath));
        if (sourceChanged()) break;
        final evicted = await storage.installLibraryBundleZip(
          cardId: descriptor.id,
          zipBytes: zipBytes,
          minAppVersion: descriptor.minAppVersion,
          packState: descriptor.state,
          now: now,
        );
        for (final evictedId in evicted) {
          _cachedCatalog.remove(evictedId);
        }
        final learningCard = descriptor.toLearningCard();
        _cachedCatalog[descriptor.id] = learningCard;
        downloadedIds.add(descriptor.id);

        bufferedSeconds = unplayedCachedSeconds(profile, now: now);
      } catch (err) {
        failedIds[descriptor.id] = err.toString();
      }
    }

    await _saveCatalog();
    await _saveSyncState();

    final updatedSeconds = unplayedCachedSeconds(profile, now: now);
    return PackSyncReport(
      fetchedIndex: true,
      downloadedCardIds: downloadedIds,
      rejectedUnapprovedIds: rejectedUnapprovedIds,
      refusedCards: refusedCards,
      failedIds: failedIds,
      cachedUnplayedMinutes: (updatedSeconds / 60).ceil(),
      targetMinutes: targetDuration.minutes,
      recalledCardIds: recallChange.hidden,
      restoredCardIds: [for (final c in recallChange.restored) c.id],
    );
  }

  /// Hides what the recall list names and puts back what it lifts. The saved
  /// copies are moved, never deleted (see [CardRecallLedger]).
  Future<RecallChange> _applyRecalls(
    List<CardRecall> list,
    DateTime? now,
  ) async {
    final change = await recalls.apply(
      list,
      now: now,
      cardFor: (id) =>
          _cachedCatalog[id] ??
          LearningCard.bundledSamples.where((c) => c.id == id).firstOrNull,
    );
    for (final id in change.hidden) {
      _cachedCatalog.remove(id);
    }
    for (final card in change.restored) {
      _cachedCatalog[card.id] = card;
    }
    if (change.hidden.isNotEmpty || change.restored.isNotEmpty) {
      await _saveCatalog();
    }
    if (change.feedChanged) recalls.onFeedChanged?.call();
    return change;
  }

  /// Reads one JSON pack file and checks it with [parse] before the caller may
  /// remember it, so a broken answer never replaces the last good copy (and its
  /// ETag never hides the repaired file). Throws when missing or invalid.
  Future<(T, String, String?)> _fetchChecked<T>(
    Uri uri, {
    required String? cachedBody,
    required String? cachedEtag,
    required T Function(Map<String, dynamic>) parse,
  }) async {
    final res = await httpClient.getJson(
      uri,
      ifNoneMatch: cachedBody == null ? null : cachedEtag,
    );
    final body = res.notModified ? cachedBody : res.body;
    final decoded = body == null ? null : jsonDecode(body);
    if (body == null || decoded is! Map<String, dynamic>) {
      throw const FormatException('Pack file is not a JSON object');
    }
    return (parse(decoded), body, res.etag);
  }

  void _remember(String key, String body, String? etag) {
    _cachedManifestBodies[key] = body;
    if (etag == null) {
      _etags.remove(key);
    } else {
      _etags[key] = etag;
    }
  }

  /// Tries each address in turn (CDN first, then beside the manifest).
  Future<List<int>> _fetchBundle(List<Uri> uris) async {
    for (final uri in uris.take(uris.length - 1)) {
      try {
        return await httpClient.getBytes(uri);
      } catch (_) {
        // The next address has the same file.
      }
    }
    return httpClient.getBytes(uris.last);
  }

  PackSyncReport _stoppedReport(
    KidProfile profile,
    OfflineBankDuration target,
    DateTime? now,
  ) =>
      PackSyncReport(
        failedIds: const {'source': 'Pack source changed during the sync'},
        cachedUnplayedMinutes: unplayedCachedMinutes(profile, now: now),
        targetMinutes: target.minutes,
      );

  List<PackCardDescriptor> _orderDownloadCandidates(
    List<PackCardDescriptor> cards,
    KidProfile profile,
  ) {
    final seriesGroups = <String, List<PackCardDescriptor>>{};
    final standalones = <PackCardDescriptor>[];

    for (final card in cards) {
      if (card.seriesId != null && card.seriesId!.isNotEmpty) {
        seriesGroups.putIfAbsent(card.seriesId!, () => []).add(card);
      } else {
        standalones.add(card);
      }
    }

    final ordered = <PackCardDescriptor>[];
    for (final entry in seriesGroups.entries) {
      final sorted = List<PackCardDescriptor>.from(entry.value)
        ..sort((a, b) => (a.seriesIndex ?? 0).compareTo(b.seriesIndex ?? 0));
      final lastCompleted = profile.seriesProgress[entry.key] ?? 0;
      final remaining = sorted
          .where((c) => (c.seriesIndex ?? 0) > lastCompleted)
          .toList();
      final tail = sorted
          .where((c) => (c.seriesIndex ?? 0) <= lastCompleted)
          .toList();
      ordered.addAll(remaining);
      ordered.addAll(tail);
    }
    // Lower rungs / easier cards first so prerequisites arrive before the cards
    // that need them (G-LADDER-2 keeps needs at the same or a lower level).
    int rank(PackCardDescriptor c) =>
        (c.ladderLevel ?? 99) * 100 + (c.difficultyLevel ?? 9) * 10 +
        c.ladderNeeds.length.clamp(0, 9);
    final indexed = standalones.asMap().entries.toList()
      ..sort((a, b) {
        final byRank = rank(a.value).compareTo(rank(b.value));
        return byRank != 0 ? byRank : a.key.compareTo(b.key);
      });
    ordered.addAll(indexed.map((e) => e.value));
    return ordered;
  }

  static bool _hasEnabledLanguage(LearningCard card, KidProfile profile) {
    for (final lang in card.languages) {
      if (profile.isCardHidden(card.id, lang)) continue;
      if ((profile.languageWeights[lang] ?? 0) > 0) return true;
    }
    return false;
  }

  Future<void> _pruneMissingFromBucket1() async {
    final ids = _cachedCatalog.keys.toList();
    var changed = false;
    for (final id in ids) {
      if (!await storage.hasLibraryCard(id)) {
        _cachedCatalog.remove(id);
        changed = true;
      }
    }
    if (changed) {
      await _saveCatalog();
    }
  }

  Future<void> _loadCatalog() async {
    _cachedCatalog.clear();
    if (!await _catalogFile.exists()) return;
    try {
      final decoded = jsonDecode(await _catalogFile.readAsString());
      if (decoded is Map<String, dynamic>) {
        final rawCards = (decoded['cards'] as List?) ?? const [];
        for (final item in rawCards.whereType<Map<String, dynamic>>()) {
          final card = LearningCard.fromJson(item);
          if (card.id.isNotEmpty && card.status == CardReviewStatus.reviewed) {
            _cachedCatalog[card.id] = card;
          }
        }
      }
    } catch (_) {}
  }

  Future<void> _saveCatalog() async {
    final encoded = jsonEncode({
      'schemaVersion': 1,
      'cards': _cachedCatalog.values.map((c) => c.toJson()).toList(),
    });
    final tmp = File('${_catalogFile.path}.tmp');
    await tmp.writeAsString(encoded, flush: true);
    if (await _catalogFile.exists()) {
      await _catalogFile.delete();
    }
    await tmp.rename(_catalogFile.path);
  }

  Future<void> _loadSyncState() async {
    _etags.clear();
    _cachedManifestBodies.clear();
    if (!await _syncStateFile.exists()) return;
    try {
      final decoded = jsonDecode(await _syncStateFile.readAsString());
      if (decoded is Map<String, dynamic>) {
        _syncStateSource = (decoded['source'] ?? '').toString();
        final rawEtags = (decoded['etags'] as Map?) ?? const {};
        for (final e in rawEtags.entries) {
          _etags[e.key.toString()] = e.value.toString();
        }
        final rawBodies = (decoded['manifests'] as Map?) ?? const {};
        for (final e in rawBodies.entries) {
          _cachedManifestBodies[e.key.toString()] = e.value.toString();
        }
      }
    } catch (_) {}
  }

  Future<void> _saveSyncState() async {
    final encoded = jsonEncode({
      'schemaVersion': 1,
      'source': _syncStateSource,
      'etags': _etags,
      'manifests': _cachedManifestBodies,
    });
    final tmp = File('${_syncStateFile.path}.tmp');
    await tmp.writeAsString(encoded, flush: true);
    if (await _syncStateFile.exists()) {
      await _syncStateFile.delete();
    }
    await tmp.rename(_syncStateFile.path);
  }
}
