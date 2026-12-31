import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import '../../models/taxonomy.dart';
import 'library_pack_client.dart';
import 'library_pack_source.dart';

/// Verified local WebP files for one Topic or Game Type tile.
class TaxonomyTileFiles {
  const TaxonomyTileFiles({
    this.animatedFile,
    this.posterFile,
  });

  final File? animatedFile;
  final File? posterFile;

  bool get hasAny => animatedFile != null || posterFile != null;
}

/// Offline cache for `/packs/tiles/*.webp` animated tiles and static posters.
///
/// Validates flat safe `.webp` filenames, RIFF/WEBP container magic bytes (plus
/// `ANIM` chunk for animated tiles), exact byte length, and SHA-256 checksum
/// before atomically persisting to `<stateDir>/tiles/`.
class TaxonomyTileCache {
  TaxonomyTileCache({required this.stateDir});

  final Directory stateDir;

  static final RegExp _safeFileName = RegExp(r'^[A-Za-z0-9_.-]+\.webp$');
  static final RegExp _hex64 = RegExp(r'^[0-9a-fA-F]{64}$');

  final Map<String, File> _cachedByRelPath = {};
  final Map<String, ({int bytes, String sha256})> _digestByRelPath = {};

  Directory get tilesDir => Directory(p.join(stateDir.path, 'tiles'));

  /// Checks whether [data] begins with a valid RIFF....WEBP header.
  static bool isWebp(Uint8List data) {
    if (data.length < 16) return false;
    return data[0] == 0x52 && // R
        data[1] == 0x49 && // I
        data[2] == 0x46 && // F
        data[3] == 0x46 && // F
        data[8] == 0x57 && // W
        data[9] == 0x45 && // E
        data[10] == 0x42 && // B
        data[11] == 0x50; // P
  }

  /// Checks whether [data] is a WebP container containing an `ANIM` chunk.
  static bool isAnimatedWebp(Uint8List data) {
    if (data.length < 24 || !isWebp(data)) return false;
    for (var i = 12; i <= data.length - 4; i++) {
      if (data[i] == 0x41 && // A
          data[i + 1] == 0x4E && // N
          data[i + 2] == 0x49 && // I
          data[i + 3] == 0x4D) {
        // M
        return true;
      }
    }
    return false;
  }

  /// Returns `null` when [data] passes all checks, or a short reason string.
  static String? verifyTileBytes(
    Uint8List data, {
    String expectedSha256 = '',
    int expectedBytes = 0,
    bool requireAnimated = false,
  }) {
    if (data.isEmpty) return 'Tile file is empty';
    if (!isWebp(data)) return 'Tile file is not a valid WebP';
    if (requireAnimated && !isAnimatedWebp(data)) {
      return 'Animated tile WebP is missing ANIM chunk';
    }
    if (expectedBytes > 0 && data.length != expectedBytes) {
      return 'Tile byte length mismatch (${data.length} != $expectedBytes)';
    }
    final cleanSha = expectedSha256.trim().toLowerCase();
    if (cleanSha.isNotEmpty) {
      if (!_hex64.hasMatch(cleanSha)) {
        return 'Invalid expected sha256 format';
      }
      final actual = sha256.convert(data).toString().toLowerCase();
      if (actual != cleanSha) {
        return 'Tile sha256 mismatch';
      }
    }
    return null;
  }

  static String? _fileNameFromRelPath(String relPath) {
    final trimmed = relPath.trim();
    if (!TaxonomyItem.isSafeTileRelativePath(trimmed)) return null;
    final name = trimmed.startsWith('tiles/')
        ? trimmed.substring('tiles/'.length)
        : trimmed;
    if (!_safeFileName.hasMatch(name) || name.contains('..')) return null;
    return name;
  }

  static String _canonicalKey(String relPath) {
    final name = _fileNameFromRelPath(relPath);
    return name == null ? '' : 'tiles/$name';
  }

  File? _fileForRelPath(String relPath) {
    final name = _fileNameFromRelPath(relPath);
    if (name == null) return null;
    return File(p.join(tilesDir.path, name));
  }

  /// Scans existing cached `.webp` tiles on startup for instant offline paint.
  Future<void> loadExisting() async {
    _cachedByRelPath.clear();
    _digestByRelPath.clear();
    if (!await tilesDir.exists()) return;
    await for (final entity in tilesDir.list(followLinks: false)) {
      if (entity is! File) continue;
      final name = p.basename(entity.path);
      if (!_safeFileName.hasMatch(name)) continue;
      try {
        final bytes = await entity.readAsBytes();
        if (!isWebp(bytes)) continue;
        final key = 'tiles/$name';
        _cachedByRelPath[key] = entity;
        _digestByRelPath[key] = (
          bytes: bytes.length,
          sha256: sha256.convert(bytes).toString().toLowerCase(),
        );
      } catch (_) {}
    }
  }

  bool _isCachedMatching(
    String relPath, {
    required String expectedSha256,
    required int expectedBytes,
    required bool requireAnimated,
  }) {
    final key = _canonicalKey(relPath);
    if (key.isEmpty) return false;
    final file = _cachedByRelPath[key];
    final digest = _digestByRelPath[key];
    if (file == null || digest == null || !file.existsSync()) return false;
    if (expectedBytes > 0 && digest.bytes != expectedBytes) return false;
    final cleanSha = expectedSha256.trim().toLowerCase();
    if (cleanSha.isNotEmpty && digest.sha256 != cleanSha) return false;
    if (requireAnimated) {
      try {
        if (!isAnimatedWebp(file.readAsBytesSync())) return false;
      } catch (_) {
        return false;
      }
    }
    return true;
  }

  /// Returns verified local animated & poster files for [item] (or null per
  /// slot when missing or failing byte/hash verification).
  TaxonomyTileFiles resolveTileFiles(TaxonomyItem item) {
    File? anim;
    File? poster;

    if (item.tilePoster.isNotEmpty &&
        _isCachedMatching(
          item.tilePoster,
          expectedSha256: item.posterSha256,
          expectedBytes: item.posterBytes,
          requireAnimated: false,
        )) {
      poster = _cachedByRelPath[_canonicalKey(item.tilePoster)];
    }

    if (item.tileAnimated.isNotEmpty &&
        _isCachedMatching(
          item.tileAnimated,
          expectedSha256: item.sha256,
          expectedBytes: item.bytes,
          requireAnimated: true,
        )) {
      anim = _cachedByRelPath[_canonicalKey(item.tileAnimated)];
    }

    return TaxonomyTileFiles(animatedFile: anim, posterFile: poster);
  }

  /// Downloads any missing or hash/byte-mismatched poster and animated WebP
  /// tiles from [source] (CDN first, then beside the manifest). Returns a map
  /// of failed relative paths -> reason string without throwing.
  Future<Map<String, String>> syncTiles(
    PackTaxonomy taxonomy, {
    required ResolvedPackSource source,
    required LibraryPackHttpClient httpClient,
    bool Function()? isCancelled,
  }) async {
    final failures = <String, String>{};
    if (!source.isRemote) return failures;
    await tilesDir.create(recursive: true);

    final items = <TaxonomyItem>[...taxonomy.topics, ...taxonomy.gameTypes];
    final targets = <({
      String relPath,
      String sha256,
      int bytes,
      bool requireAnimated,
    })>[
      for (final item in items) ...[
        if (item.tilePoster.isNotEmpty)
          (
            relPath: item.tilePoster,
            sha256: item.posterSha256,
            bytes: item.posterBytes,
            requireAnimated: false,
          ),
        if (item.tileAnimated.isNotEmpty)
          (
            relPath: item.tileAnimated,
            sha256: item.sha256,
            bytes: item.bytes,
            requireAnimated: true,
          ),
      ],
    ];

    for (final target in targets) {
      if (isCancelled?.call() == true) break;
      final file = _fileForRelPath(target.relPath);
      final key = _canonicalKey(target.relPath);
      if (file == null || key.isEmpty) {
        failures[target.relPath] = 'Unsafe tile path';
        continue;
      }

      if (_isCachedMatching(
        target.relPath,
        expectedSha256: target.sha256,
        expectedBytes: target.bytes,
        requireAnimated: target.requireAnimated,
      )) {
        continue;
      }

      try {
        final bytes = await _fetchBytes(
          source.bundleUris(target.relPath),
          httpClient,
        );
        if (isCancelled?.call() == true) break;

        final problem = verifyTileBytes(
          bytes,
          expectedSha256: target.sha256,
          expectedBytes: target.bytes,
          requireAnimated: target.requireAnimated,
        );
        if (problem != null) {
          failures[target.relPath] = problem;
          continue;
        }

        final tmp = File('${file.path}.tmp');
        await tmp.writeAsBytes(bytes, flush: true);
        if (await file.exists()) {
          await file.delete();
        }
        await tmp.rename(file.path);

        _cachedByRelPath[key] = file;
        _digestByRelPath[key] = (
          bytes: bytes.length,
          sha256: sha256.convert(bytes).toString().toLowerCase(),
        );
      } catch (err) {
        failures[target.relPath] = err.toString();
      }
    }

    return failures;
  }

  Future<Uint8List> _fetchBytes(
    List<Uri> uris,
    LibraryPackHttpClient httpClient,
  ) async {
    for (final uri in uris.take(uris.length - 1)) {
      try {
        return await httpClient.getBytes(uri);
      } catch (_) {
        // Fallback to the next address in order.
      }
    }
    return httpClient.getBytes(uris.last);
  }
}
