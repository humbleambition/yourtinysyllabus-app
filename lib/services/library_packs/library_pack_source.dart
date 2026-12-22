/// Where new library cards come from.
enum LibraryPackMode {
  /// No downloads at all: the built-in sample cards plus whatever is already in
  /// the offline bank.
  bundled,

  /// The pack manifest on our VPS (or another HTTPS host), with an optional CDN
  /// or object-storage base for the card ZIPs.
  remote;

  /// Nothing saved means the normal source; an unknown value is not guessed at
  /// and downloads nothing.
  static LibraryPackMode parse(Object? raw) {
    if (raw == null) return remote;
    return values.firstWhere((m) => m.name == raw, orElse: () => bundled);
  }
}

/// The pack source as configured (not yet checked); see [resolve].
class LibraryPackSourceConfig {
  const LibraryPackSourceConfig({
    this.mode = LibraryPackMode.remote,
    this.manifestUrl = defaultManifestUrl,
    this.cdnBaseUrl = defaultCdnBaseUrl,
  });

  static const vpsBaseUrl = 'https://yourtinysyllabus.app/packs';

  /// Build-time defaults:
  /// `--dart-define=YTS_PACKS_URL=... --dart-define=YTS_PACKS_CDN_URL=...`.
  /// These are public addresses; never put a key or signed URL here.
  static const defaultManifestUrl =
      String.fromEnvironment('YTS_PACKS_URL', defaultValue: vpsBaseUrl);
  static const defaultCdnBaseUrl = String.fromEnvironment('YTS_PACKS_CDN_URL');

  final LibraryPackMode mode;

  /// Either the full address of the top-level manifest (ends in `.json`) or its
  /// folder, in which case `index.json` is read. Blank means our VPS.
  final String manifestUrl;

  /// Optional folder that mirrors the pack folder; used for card ZIPs only.
  final String cdnBaseUrl;

  /// Checks the addresses. Anything invalid resolves to a source that makes no
  /// network calls, so the child keeps playing from the offline bank.
  ResolvedPackSource resolve() {
    if (mode == LibraryPackMode.bundled) return const ResolvedPackSource.local();
    try {
      final raw = manifestUrl.trim().isEmpty ? vpsBaseUrl : manifestUrl.trim();
      final uri = validateEndpoint(raw);
      final indexUri = uri.path.toLowerCase().endsWith('.json')
          ? uri
          : _asFolder(uri).resolve('index.json');
      final cdn = cdnBaseUrl.trim();
      return ResolvedPackSource.remote(
        indexUri: indexUri,
        cdnBase: cdn.isEmpty ? null : _asFolder(validateEndpoint(cdn)),
      );
    } on FormatException catch (err) {
      return ResolvedPackSource.local(problem: err.message);
    }
  }

  static Uri _asFolder(Uri uri) =>
      uri.path.endsWith('/') ? uri : uri.replace(path: '${uri.path}/');

  /// HTTPS only (plain HTTP just for this device's own loopback address).
  static void validateScheme(Uri uri) {
    final isLoopbackHttp = uri.scheme == 'http' &&
        (uri.host == '127.0.0.1' || uri.host == 'localhost');
    if (uri.scheme != 'https' && !isLoopbackHttp) {
      throw FormatException(
        'Library pack downloads must use HTTPS (got ${uri.scheme})',
      );
    }
  }

  /// A plain public address: no sign-in details, query or fragment (which could
  /// carry a key or an id) and no path tricks. Messages never repeat the
  /// address, so a key pasted by mistake is not shown or logged.
  static Uri validateEndpoint(String raw) {
    final uri = Uri.tryParse(raw);
    if (uri == null || uri.host.isEmpty) {
      throw const FormatException('Library pack address is not a full URL');
    }
    validateScheme(uri);
    if (uri.userInfo.isNotEmpty || uri.hasQuery || uri.hasFragment) {
      throw const FormatException(
        'Library pack address must not hold sign-in details, a query or a fragment',
      );
    }
    if (raw.contains('..') ||
        raw.contains('%') ||
        raw.contains(r'\') ||
        raw.contains(RegExp(r'\s'))) {
      throw const FormatException('Library pack address has an unsafe path');
    }
    return uri;
  }
}

/// A checked pack source. [indexUri] is null when nothing may be downloaded.
class ResolvedPackSource {
  const ResolvedPackSource.local({this.problem})
      : indexUri = null,
        cdnBase = null;

  const ResolvedPackSource.remote({required Uri this.indexUri, this.cdnBase})
      : problem = null;

  final Uri? indexUri;
  final Uri? cdnBase;

  /// Why a configured remote source was refused, if it was.
  final String? problem;

  bool get isRemote => indexUri != null;

  Uri manifestUri(String relativePath) => indexUri!.resolve(relativePath);

  /// Where to look for a card ZIP, in order: the CDN, then beside the manifest.
  List<Uri> bundleUris(String relativePath) => [
        if (cdnBase != null) cdnBase!.resolve(relativePath),
        indexUri!.resolve(relativePath),
      ];

  @override
  bool operator ==(Object other) =>
      other is ResolvedPackSource &&
      other.indexUri == indexUri &&
      other.cdnBase == cdnBase;

  @override
  int get hashCode => Object.hash(indexUri, cdnBase);
}
