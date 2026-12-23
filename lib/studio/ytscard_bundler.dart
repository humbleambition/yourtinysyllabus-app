import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:path/path.dart' as p;

import '../models/parent_studio_card.dart';
import 'ytscard_html_generator.dart';

/// Result of unpacking and validating a `.ytscard` ZIP archive.
class UnpackedYtsCard {
  const UnpackedYtsCard({
    required this.manifest,
    required this.files,
  });

  final ParentStudioCardManifest manifest;
  final Map<String, List<int>> files;

  int get totalBytes => files.values.fold(0, (sum, data) => sum + data.length);
}

/// Packs and unpacks self-contained `.ytscard` ZIP bundles.
///
/// A `.ytscard` file is a standard ZIP archive containing:
/// - `manifest.json`
/// - `index.html` (generated playable HTML5 card using the Phase 1 JS bridge)
/// - `media.<ext>` (the parent's photo or video)
/// - optional `audio/<clip>.<ext>` recorded voice clips
class YtsCardBundler {
  const YtsCardBundler._();

  static const String fileExtension = '.ytscard';

  /// Builds the complete in-memory file map for a Parent Studio card, computing
  /// `size_bytes` and embedding a fresh playable `index.html` and `manifest.json`.
  static UnpackedYtsCard buildBundleFiles({
    required ParentStudioCardManifest manifest,
    required List<int> mediaBytes,
    Map<String, List<int>> extraAudioFiles = const {},
  }) {
    final files = <String, List<int>>{};

    final normalizedMediaPath = _validateRelativePath(manifest.mediaFile);
    files[normalizedMediaPath] = mediaBytes;

    for (final entry in extraAudioFiles.entries) {
      final rel = _validateRelativePath(entry.key);
      files[rel] = entry.value;
    }

    // Generate index.html with the manifest metadata
    final preliminaryHtml = utf8.encode(YtsCardHtmlGenerator.generate(manifest));
    final preliminaryManifestBytes =
        utf8.encode(const JsonEncoder.withIndent('  ').convert(manifest.toJson()));

    final basePayloadBytes = files.values.fold<int>(0, (s, b) => s + b.length) +
        preliminaryHtml.length +
        preliminaryManifestBytes.length;

    final finalizedManifest = manifest.copyWith(sizeBytes: basePayloadBytes);
    final finalHtml = utf8.encode(YtsCardHtmlGenerator.generate(finalizedManifest));
    final finalManifestBytes = utf8.encode(
      const JsonEncoder.withIndent('  ').convert(finalizedManifest.toJson()),
    );

    final exactTotal = files.values.fold<int>(0, (s, b) => s + b.length) +
        finalHtml.length +
        finalManifestBytes.length;
    final exactManifest = finalizedManifest.copyWith(sizeBytes: exactTotal);

    files['index.html'] = utf8.encode(YtsCardHtmlGenerator.generate(exactManifest));
    files['manifest.json'] = utf8.encode(
      const JsonEncoder.withIndent('  ').convert(exactManifest.toJson()),
    );

    return UnpackedYtsCard(manifest: exactManifest, files: files);
  }

  /// Encodes a file map (typically from [buildBundleFiles] or read from Bucket 2)
  /// into a portable `.ytscard` ZIP archive.
  static Uint8List packToZipBytes(Map<String, List<int>> files) {
    final archive = Archive();
    final sortedKeys = files.keys.toList()..sort();
    for (final relPath in sortedKeys) {
      final safePath = _validateRelativePath(relPath);
      final data = files[relPath]!;
      archive.addFile(ArchiveFile(safePath, data.length, data));
    }
    final encoded = ZipEncoder().encode(archive);
    return Uint8List.fromList(encoded);
  }

  /// Decodes and validates a `.ytscard` ZIP archive.
  ///
  /// Enforces:
  /// - Strict Zip Slip path traversal protection (blocks `..`, absolute paths,
  ///   Windows drive letters, and backslashes escaping root).
  /// - A card id of letters, digits, `_` and `-` only (it names a folder).
  /// - Required `manifest.json` with valid `id` and `media_file`.
  /// - Required `index.html` and presence of the referenced `media_file`.
  static UnpackedYtsCard unpackFromZipBytes(List<int> zipBytes) {
    final Archive archive;
    try {
      archive = ZipDecoder().decodeBytes(zipBytes);
    } catch (err) {
      throw FormatException('Invalid .ytscard ZIP archive: $err');
    }

    final files = <String, List<int>>{};
    for (final file in archive) {
      if (!file.isFile) continue;
      final safePath = _validateRelativePath(file.name);
      files[safePath] = List<int>.from(file.content as List<int>);
    }

    final manifestBytes = files['manifest.json'];
    if (manifestBytes == null) {
      throw const FormatException('.ytscard bundle missing manifest.json');
    }
    if (!files.containsKey('index.html')) {
      throw const FormatException('.ytscard bundle missing index.html');
    }

    final dynamic decoded;
    try {
      decoded = jsonDecode(utf8.decode(manifestBytes));
    } catch (err) {
      throw FormatException('Invalid manifest.json in .ytscard: $err');
    }
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('manifest.json must be a JSON object');
    }

    final manifest = ParentStudioCardManifest.fromJson(decoded);
    if (manifest.id.trim().isEmpty) {
      throw const FormatException('manifest.json missing card id');
    }
    // The id becomes a folder name, so it may never carry a path.
    if (!RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(manifest.id)) {
      throw const FormatException('manifest.json has an unsafe card id');
    }
    if (manifest.mediaFile.trim().isEmpty) {
      throw const FormatException('manifest.json missing media_file');
    }

    final safeMediaFile = _validateRelativePath(manifest.mediaFile);
    if (!files.containsKey(safeMediaFile)) {
      throw FormatException(
        '.ytscard bundle missing referenced media_file: $safeMediaFile',
      );
    }

    final totalBytes = files.values.fold<int>(0, (s, b) => s + b.length);
    return UnpackedYtsCard(
      manifest: manifest.copyWith(sizeBytes: totalBytes),
      files: files,
    );
  }

  /// Validates and normalizes a relative archive path, throwing [FormatException]
  /// on any Zip Slip / path traversal attempt.
  static String _validateRelativePath(String rawPath) {
    final slashPath = rawPath.replaceAll('\\', '/').trim();
    if (slashPath.isEmpty) {
      throw const FormatException('Empty path in .ytscard bundle');
    }
    if (slashPath.startsWith('/') ||
        RegExp(r'^[A-Za-z]:').hasMatch(slashPath)) {
      throw const FormatException('Zip Slip absolute path blocked');
    }
    final normalized = p.posix.normalize(slashPath);
    if (normalized == '.' ||
        normalized == '..' ||
        normalized.startsWith('../') ||
        normalized.contains('/../') ||
        normalized.startsWith('/')) {
      throw const FormatException('Zip Slip path traversal blocked');
    }
    return normalized;
  }
}
