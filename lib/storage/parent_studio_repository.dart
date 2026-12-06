import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import '../models/parent_studio_card.dart';
import '../studio/ytscard_bundler.dart';
import 'offline_storage_manager.dart';

/// Repository for Parent Studio ("Made by You") cards stored inside
/// [OfflineStorageManager]'s isolated Bucket 2 (`parent_studio`).
///
/// 100% local/on-device: zero cloud uploads, zero third-party analytics, and
/// strictly isolated from Bucket 1 (`library_bank`).
class ParentStudioRepository {
  ParentStudioRepository({required this.storage});

  final OfflineStorageManager storage;

  int get usedBytes => storage.parentStudioUsedBytes;
  int get capBytes => storage.parentStudioCapBytes;
  int get remainingBytes => storage.parentStudioRemainingBytes;

  double get usageFraction {
    if (capBytes <= 0) return 1.0;
    return (usedBytes / capBytes).clamp(0.0, 1.0);
  }

  /// Returns `true` if adding [additionalBytes] (optionally replacing an
  /// existing card) would exceed Bucket 2's configured storage cap.
  bool wouldExceedCap(int additionalBytes, {String? replacingCardId}) {
    var existingBytes = 0;
    if (replacingCardId != null) {
      for (final r in storage.parentStudioRecords) {
        if (r.cardId == replacingCardId) {
          existingBytes = r.sizeBytes;
          break;
        }
      }
    }
    return (usedBytes - existingBytes + additionalBytes) > capBytes;
  }

  /// Returns the on-disk media file for a stored Parent Studio card (e.g. for
  /// showing a thumbnail in the Parent Studio grid).
  File mediaFileForCard(ParentStudioCardManifest manifest) {
    final cardDir = storage.parentStudioCardDir(manifest.id);
    return File(p.join(cardDir.path, manifest.mediaFile));
  }

  /// Compiles a Parent Studio card into a self-contained HTML5 bundle and saves
  /// it atomically into Bucket 2 (`parent_studio`).
  ///
  /// Throws [StorageCapExceededException] if Bucket 2's cap would be exceeded
  /// (Bucket 1 is never touched).
  Future<ParentStudioCardManifest> saveCard({
    required ParentStudioCardManifest manifest,
    required List<int> mediaBytes,
    Map<String, List<int>> extraAudioFiles = const {},
    DateTime? now,
  }) async {
    final bundled = YtsCardBundler.buildBundleFiles(
      manifest: manifest,
      mediaBytes: mediaBytes,
      extraAudioFiles: extraAudioFiles,
    );

    await storage.saveParentStudioCard(
      cardId: bundled.manifest.id,
      files: bundled.files,
      now: now,
    );
    return bundled.manifest;
  }

  /// Lists all Parent Studio cards currently in Bucket 2, newest first.
  Future<List<ParentStudioCardManifest>> listCards() async {
    final results = <ParentStudioCardManifest>[];
    for (final record in storage.parentStudioRecords) {
      final manifest = await getCard(record.cardId);
      if (manifest != null) {
        results.add(manifest);
      }
    }
    results.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return results;
  }

  /// Reads the `manifest.json` of a single Parent Studio card from Bucket 2.
  Future<ParentStudioCardManifest?> getCard(String cardId) async {
    final dir = storage.parentStudioCardDir(cardId);
    final manifestFile = File(p.join(dir.path, 'manifest.json'));
    if (!await manifestFile.exists()) return null;
    try {
      final decoded = jsonDecode(await manifestFile.readAsString());
      if (decoded is! Map<String, dynamic>) return null;
      return ParentStudioCardManifest.fromJson(decoded);
    } catch (_) {
      return null;
    }
  }

  /// Updates a card's metadata/recipients/studio edits in Bucket 2, keeping its
  /// existing media and recorded audio files while regenerating `manifest.json`
  /// and `index.html`.
  Future<ParentStudioCardManifest> updateCardMetadata(
    ParentStudioCardManifest updated, {
    Map<String, List<int>> additionalAudioFiles = const {},
    DateTime? now,
  }) async {
    final existingFiles = await _readCardDirectoryFiles(updated.id);
    if (existingFiles.isEmpty) {
      throw StateError('Parent Studio card not found: ${updated.id}');
    }

    final mediaBytes = existingFiles[updated.mediaFile];
    if (mediaBytes == null) {
      throw StateError(
        'Media file ${updated.mediaFile} missing for card ${updated.id}',
      );
    }

    final extraAudio = <String, List<int>>{};
    for (final entry in existingFiles.entries) {
      if (entry.key == updated.mediaFile ||
          entry.key == 'manifest.json' ||
          entry.key == 'index.html') {
        continue;
      }
      extraAudio[entry.key] = entry.value;
    }
    extraAudio.addAll(additionalAudioFiles);

    return saveCard(
      manifest: updated,
      mediaBytes: mediaBytes,
      extraAudioFiles: extraAudio,
      now: now,
    );
  }

  /// Deletes a Parent Studio card from Bucket 2.
  Future<bool> deleteCard(String cardId) {
    return storage.deleteParentStudioCard(cardId);
  }

  /// Exports a stored Parent Studio card as portable `.ytscard` ZIP bytes.
  Future<Uint8List> exportYtsCardBytes(String cardId) async {
    final files = await _readCardDirectoryFiles(cardId);
    if (files.isEmpty) {
      throw StateError('Parent Studio card not found: $cardId');
    }
    return YtsCardBundler.packToZipBytes(files);
  }

  /// Exports a stored Parent Studio card to a `.ytscard` file on disk.
  Future<File> exportYtsCardToFile(String cardId, File destination) async {
    final bytes = await exportYtsCardBytes(cardId);
    await destination.parent.create(recursive: true);
    await destination.writeAsBytes(bytes, flush: true);
    return destination;
  }

  /// Imports a `.ytscard` ZIP archive into Bucket 2 after validating the ZIP,
  /// checking Zip Slip safety, checking `min_app_version`, and enforcing
  /// Bucket 2's storage cap.
  Future<ParentStudioCardManifest> importYtsCardBytes(
    List<int> zipBytes, {
    DateTime? now,
  }) async {
    final unpacked = YtsCardBundler.unpackFromZipBytes(zipBytes);

    if (!OfflineStorageManager.isAppVersionCompatible(
      storage.currentAppVersion,
      unpacked.manifest.minAppVersion,
    )) {
      throw IncompatibleAppVersionException(
        unpacked.manifest.minAppVersion,
        storage.currentAppVersion,
      );
    }

    await storage.saveParentStudioCard(
      cardId: unpacked.manifest.id,
      files: unpacked.files,
      now: now,
    );
    return unpacked.manifest;
  }

  /// Convenience wrapper to import a `.ytscard` file from disk.
  Future<ParentStudioCardManifest> importYtsCardFile(
    File sourceFile, {
    DateTime? now,
  }) async {
    final bytes = await sourceFile.readAsBytes();
    return importYtsCardBytes(bytes, now: now);
  }

  Future<Map<String, List<int>>> _readCardDirectoryFiles(String cardId) async {
    final dir = storage.parentStudioCardDir(cardId);
    if (!await dir.exists()) return const {};
    final files = <String, List<int>>{};
    await for (final entity in dir.list(recursive: true, followLinks: false)) {
      if (entity is! File) continue;
      final rel = p
          .relative(entity.path, from: dir.path)
          .replaceAll('\\', '/');
      files[rel] = await entity.readAsBytes();
    }
    return files;
  }
}
