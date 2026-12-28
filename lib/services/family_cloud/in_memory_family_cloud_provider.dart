import 'dart:io';
import 'dart:typed_data';

import 'family_cloud_models.dart';
import 'family_cloud_provider.dart';

class _StoredRemoteBlob {
  _StoredRemoteBlob({
    required this.bytes,
    required this.etag,
    required this.lastModified,
  });

  final Uint8List bytes;
  final String etag;
  final DateTime lastModified;
}

/// Deterministic in-memory [FamilyCloudProvider] for unit and widget tests.
///
/// Supports simulating offline/flaky network conditions and counting remote
/// downloads so incremental ETag sync can be verified cleanly.
class InMemoryFamilyCloudProvider implements TransitionTimerCloudProvider {
  final Map<String, _StoredRemoteBlob> _cards = {};
  List<FamilyKidRosterEntry> _roster = const [];
  RemoteTransitionTimerPayload? _timerState;

  bool simulateOffline = false;
  final Set<String> failDownloadCardIds = {};
  final Set<String> failUploadCardIds = {};

  int listCallCount = 0;
  int downloadCallCount = 0;
  int uploadCallCount = 0;
  int _etagSeq = 0;

  void _checkOnline() {
    if (simulateOffline) {
      throw const SocketException('Simulated offline Family Cloud');
    }
  }

  @override
  Future<bool> testConnection() async {
    return !simulateOffline;
  }

  @override
  Future<List<RemoteCardEntry>> listCards() async {
    _checkOnline();
    listCallCount++;
    return _cards.entries
        .map(
          (e) => RemoteCardEntry(
            cardId: e.key,
            fileName: '${e.key}.ytscard',
            etag: e.value.etag,
            sizeBytes: e.value.bytes.length,
            lastModified: e.value.lastModified,
          ),
        )
        .toList();
  }

  @override
  Future<String> uploadCard({
    required String cardId,
    required Uint8List zipBytes,
  }) async {
    _checkOnline();
    final safeId = FamilyCloudProvider.validateCardId(cardId);
    if (failUploadCardIds.contains(safeId)) {
      throw SocketException('Simulated upload failure for $safeId');
    }
    uploadCallCount++;
    _etagSeq++;
    final etag = 'mem-etag-$_etagSeq-${zipBytes.length}';
    _cards[safeId] = _StoredRemoteBlob(
      bytes: Uint8List.fromList(zipBytes),
      etag: etag,
      lastModified: DateTime.now(),
    );
    return etag;
  }

  @override
  Future<Uint8List> downloadCard(String cardId) async {
    _checkOnline();
    final safeId = FamilyCloudProvider.validateCardId(cardId);
    if (failDownloadCardIds.contains(safeId)) {
      throw SocketException('Simulated download failure for $safeId');
    }
    final blob = _cards[safeId];
    if (blob == null) {
      throw StateError('Remote card not found: $safeId');
    }
    downloadCallCount++;
    return Uint8List.fromList(blob.bytes);
  }

  @override
  Future<void> deleteCard(String cardId) async {
    _checkOnline();
    final safeId = FamilyCloudProvider.validateCardId(cardId);
    _cards.remove(safeId);
  }

  @override
  Future<void> uploadRoster(List<FamilyKidRosterEntry> kids) async {
    _checkOnline();
    _roster = List<FamilyKidRosterEntry>.from(kids);
  }

  @override
  Future<List<FamilyKidRosterEntry>> downloadRoster() async {
    _checkOnline();
    return List<FamilyKidRosterEntry>.from(_roster);
  }

  @override
  Future<void> uploadTimerState(RemoteTransitionTimerPayload payload) async {
    _checkOnline();
    _timerState = RemoteTransitionTimerPayload.tryFromJson(payload.toJson());
  }

  @override
  Future<RemoteTransitionTimerPayload?> downloadTimerState() async {
    _checkOnline();
    return _timerState;
  }

  /// Test helper: directly seeds a raw `.ytscard` blob (including malformed
  /// ZIPs for security testing).
  void seedRawCard(String cardId, Uint8List bytes, {String? etag}) {
    _etagSeq++;
    _cards[cardId] = _StoredRemoteBlob(
      bytes: Uint8List.fromList(bytes),
      etag: etag ?? 'seed-etag-$_etagSeq',
      lastModified: DateTime.now(),
    );
  }

  bool containsCard(String cardId) => _cards.containsKey(cardId);
}
