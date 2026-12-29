import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../models/app_settings.dart';

/// A dated on-device snapshot of profiles and settings created by a grown-up
/// from Controls > Save / Restore Profiles & Settings.
class LocalBackupSnapshot {
  const LocalBackupSnapshot({
    required this.id,
    required this.savedAt,
    required this.profileCount,
    required this.settings,
  });

  final String id;
  final DateTime savedAt;
  final int profileCount;
  final AppSettings settings;

  Map<String, dynamic> toJson() => {
        'id': id,
        'savedAt': savedAt.toUtc().toIso8601String(),
        'profileCount': profileCount,
        'settings': settings.toJson(),
      };

  static LocalBackupSnapshot? tryFromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = (raw['id'] ?? '').toString().trim();
    final savedAt = DateTime.tryParse((raw['savedAt'] ?? '').toString());
    final rawSettings = raw['settings'];
    if (id.isEmpty || savedAt == null || rawSettings is! Map<String, dynamic>) {
      return null;
    }
    final settings = AppSettings.fromJson(rawSettings);
    final rawCount = raw['profileCount'];
    final count = rawCount is num ? rawCount.toInt() : settings.profiles.length;
    return LocalBackupSnapshot(
      id: id,
      savedAt: savedAt.toUtc(),
      profileCount: count < 0 ? 0 : count,
      settings: settings,
    );
  }
}

/// Persists [AppSettings] (kid profiles, birthdays, language sliders, hidden
/// cards, recently seen history, and storage quotas) locally as JSON on-device.
/// Zero cloud telemetry or device identifiers.
class AppStateStore {
  AppStateStore({Directory? directory}) : _overrideDir = directory;

  static const int maxBackupSnapshots = 2;

  final Directory? _overrideDir;
  Future<void> _writeChain = Future<void>.value();

  Future<Directory> _resolveDir() async {
    final dir = _overrideDir ?? await getApplicationDocumentsDirectory();
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  Future<File> _settingsFile() async {
    final dir = await _resolveDir();
    return File(p.join(dir.path, 'yts_app_state.json'));
  }

  Future<File> _backupSnapshotsFile() async {
    final dir = await _resolveDir();
    return File(p.join(dir.path, 'yts_local_backups.json'));
  }

  Future<AppSettings> load() async {
    try {
      final file = await _settingsFile();
      if (!await file.exists()) {
        return const AppSettings();
      }
      final raw = await file.readAsString();
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        return AppSettings.fromJson(decoded);
      }
    } catch (_) {}
    return const AppSettings();
  }

  Future<void> save(AppSettings settings) {
    final payload =
        const JsonEncoder.withIndent('  ').convert(settings.toJson());
    final op = _writeChain.then((_) async {
      final file = await _settingsFile();
      final tmp = File('${file.path}.tmp');
      await tmp.writeAsString(payload, flush: true);
      if (await file.exists()) {
        await file.delete();
      }
      await tmp.rename(file.path);
    });
    _writeChain = op.catchError((_) {});
    return op;
  }

  /// Returns up to [maxBackupSnapshots] dated snapshots ordered newest-first.
  Future<List<LocalBackupSnapshot>> listBackupSnapshots() async {
    try {
      final file = await _backupSnapshotsFile();
      if (!await file.exists()) return const [];
      final decoded = jsonDecode(await file.readAsString());
      final rawList = decoded is Map
          ? decoded['snapshots']
          : decoded is List
              ? decoded
              : null;
      if (rawList is! List) return const [];
      final snapshots = rawList
          .map(LocalBackupSnapshot.tryFromJson)
          .whereType<LocalBackupSnapshot>()
          .toList()
        ..sort((a, b) => b.savedAt.compareTo(a.savedAt));
      return snapshots.take(maxBackupSnapshots).toList();
    } catch (_) {
      return const [];
    }
  }

  /// Saves a dated snapshot of [settings] and keeps the newest
  /// [maxBackupSnapshots] snapshots on-device.
  Future<LocalBackupSnapshot> saveBackupSnapshot(
    AppSettings settings, {
    DateTime? now,
  }) {
    final savedAt = (now ?? DateTime.now()).toUtc();
    final snapshot = LocalBackupSnapshot(
      id: 'snap_${savedAt.microsecondsSinceEpoch}',
      savedAt: savedAt,
      profileCount: settings.profiles.length,
      settings: settings,
    );
    final op = _writeChain.then((_) async {
      final existing = await listBackupSnapshots();
      final next = [
        snapshot,
        ...existing.where((s) => s.id != snapshot.id),
      ].take(maxBackupSnapshots).toList();
      final file = await _backupSnapshotsFile();
      final payload = const JsonEncoder.withIndent('  ').convert({
        'schemaVersion': 1,
        'snapshots': next.map((s) => s.toJson()).toList(),
      });
      final tmp = File('${file.path}.tmp');
      await tmp.writeAsString(payload, flush: true);
      if (await file.exists()) {
        await file.delete();
      }
      await tmp.rename(file.path);
      return snapshot;
    });
    _writeChain = op.then((_) {}, onError: (_) {});
    return op;
  }

  /// Restores the snapshot identified by [snapshotId] while preserving this
  /// device's own start zone ([AppSettings.keepingDeviceZoneOf], A-GATE-1).
  Future<AppSettings?> restoreBackupSnapshot(
    String snapshotId, {
    required AppSettings currentDeviceSettings,
  }) async {
    final snapshots = await listBackupSnapshots();
    LocalBackupSnapshot? match;
    for (final s in snapshots) {
      if (s.id == snapshotId) {
        match = s;
        break;
      }
    }
    if (match == null) return null;
    final restored = match.settings.keepingDeviceZoneOf(currentDeviceSettings);
    await save(restored);
    return restored;
  }

  String exportBackupJson(AppSettings settings) {
    return const JsonEncoder.withIndent('  ').convert(settings.toJson());
  }

  AppSettings importBackupJson(String rawJson) {
    final decoded = jsonDecode(rawJson);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Backup must be a JSON object');
    }
    return AppSettings.fromJson(decoded);
  }
}
