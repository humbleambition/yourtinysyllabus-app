import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

/// Lightweight in-app loopback HTTP server (`http://127.0.0.1:<port>/`)
/// that serves offline HTML5 card bundles from bundled Flutter assets and/or
/// local storage directories so ES modules, Canvas, Web Audio, and Three.js
/// work cleanly on iOS WKWebView and Android WebView without `file://` limits.
class LocalCardServer {
  LocalCardServer({
    AssetBundle? assetBundle,
    Map<String, Directory>? localBuckets,
    this.maxCachedBundledCards = 4,
  })  : _assetBundle = assetBundle ?? rootBundle,
        _localBuckets = Map<String, Directory>.from(localBuckets ?? const {});

  final AssetBundle _assetBundle;
  final Map<String, Directory> _localBuckets;
  final int maxCachedBundledCards;

  static final RegExp _safeCardId = RegExp(r'^[A-Za-z0-9_-]+$');
  static const String _bundledManifestKey = 'assets/sample_cards/manifest.json';

  Future<({Map<String, String> approved, Set<String> rejected})>?
      _bundledZipIndexFuture;
  final LinkedHashMap<String, Map<String, Uint8List>> _bundledZipCache =
      LinkedHashMap();

  HttpServer? _server;

  bool get isRunning => _server != null;
  int get port => _server?.port ?? 0;
  String get baseUrl => 'http://127.0.0.1:$port';

  void registerLocalBucket(String bucketName, Directory directory) {
    _localBuckets[bucketName] = directory;
  }

  Future<void> start() async {
    if (_server != null) return;
    _server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    unawaited(_serveRequests(_server!));
  }

  Future<void> stop() async {
    final server = _server;
    _server = null;
    if (server != null) {
      await server.close(force: true);
    }
  }

  Uri urlForBundledCard(
    String cardFolder, {
    String entryFile = 'index.html',
    Map<String, String>? queryParams,
  }) {
    return Uri(
      scheme: 'http',
      host: '127.0.0.1',
      port: port,
      path: '/assets/sample_cards/$cardFolder/$entryFile',
      queryParameters: (queryParams == null || queryParams.isEmpty) ? null : queryParams,
    );
  }

  Uri urlForLocalCard(
    String bucketName,
    String cardId, {
    String entryFile = 'index.html',
    Map<String, String>? queryParams,
  }) {
    return Uri(
      scheme: 'http',
      host: '127.0.0.1',
      port: port,
      path: '/local/$bucketName/$cardId/$entryFile',
      queryParameters: (queryParams == null || queryParams.isEmpty) ? null : queryParams,
    );
  }

  Future<void> _serveRequests(HttpServer server) async {
    await for (final request in server) {
      try {
        await _handleRequest(request);
      } catch (_) {
        try {
          request.response
            ..statusCode = HttpStatus.internalServerError
            ..write('Internal server error');
          await request.response.close();
        } catch (_) {}
      }
    }
  }

  static const String _cardCspPolicy =
      "default-src 'self' 'unsafe-inline' data: blob:; "
      "script-src 'self' 'unsafe-inline' 'unsafe-eval' data: blob:; "
      "style-src 'self' 'unsafe-inline' data: blob:; "
      "img-src 'self' data: blob:; "
      "media-src 'self' data: blob:; "
      "font-src 'self' data: blob:; "
      "connect-src 'self' data: blob:; "
      "frame-src 'none'; "
      "object-src 'none'; "
      "base-uri 'self'; "
      "form-action 'none';";

  static bool _isHtmlPath(String filePath) {
    final ext = p.extension(filePath).toLowerCase();
    return ext == '.html' || ext == '.htm';
  }

  Future<({Map<String, String> approved, Set<String> rejected})>
      _loadBundledZipIndex() {
    return _bundledZipIndexFuture ??= () async {
      final approved = <String, String>{};
      final rejected = <String>{};
      try {
        final raw = await _assetBundle.loadString(_bundledManifestKey);
        final decoded = jsonDecode(raw);
        if (decoded is! Map) {
          return (approved: approved, rejected: rejected);
        }
        final cards = decoded['cards'];
        if (cards is! List) {
          return (approved: approved, rejected: rejected);
        }
        for (final entry in cards) {
          if (entry is! Map) continue;
          final id = entry['id']?.toString().trim() ?? '';
          if (id.isEmpty || !_safeCardId.hasMatch(id)) continue;
          final state = entry['state']?.toString().trim();
          final bundlePath = entry['bundle_path']?.toString().trim() ?? '';
          if (state != 'library' || !_isSafeRelativeAssetPath(bundlePath)) {
            rejected.add(id);
            continue;
          }
          approved[id] = 'assets/sample_cards/$bundlePath';
        }
      } catch (_) {
        // Custom test AssetBundles without a bundled manifest fall back to
        // direct asset loading.
      }
      return (approved: approved, rejected: rejected);
    }();
  }

  static bool _isSafeRelativeAssetPath(String rawPath) {
    if (rawPath.isEmpty ||
        rawPath.startsWith('/') ||
        rawPath.contains('\\') ||
        rawPath.contains('..')) {
      return false;
    }
    return true;
  }

  Future<({bool handled, Uint8List? bytes})> _tryLoadBundledZipEntry(
    String cardFolder,
    String entryPath,
  ) async {
    final index = await _loadBundledZipIndex();
    if (index.rejected.contains(cardFolder)) {
      return (handled: true, bytes: null);
    }
    final zipAssetKey = index.approved[cardFolder];
    if (zipAssetKey == null) {
      return (handled: false, bytes: null);
    }

    final normalizedEntry = entryPath.startsWith('./')
        ? entryPath.substring(2)
        : entryPath;
    if (!_isSafeRelativeAssetPath(normalizedEntry)) {
      return (handled: true, bytes: null);
    }

    final cached = _bundledZipCache.remove(cardFolder);
    if (cached != null) {
      if (maxCachedBundledCards > 0) {
        _bundledZipCache[cardFolder] = cached;
      }
      return (handled: true, bytes: cached[normalizedEntry]);
    }

    try {
      final data = await _assetBundle.load(zipAssetKey);
      final zipBytes =
          data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
      final archive = ZipDecoder().decodeBytes(zipBytes);
      final entries = <String, Uint8List>{};

      for (final file in archive) {
        if (!file.isFile) continue;
        var name = file.name.replaceAll('\\', '/');
        while (name.startsWith('./')) {
          name = name.substring(2);
        }
        if (!_isSafeRelativeAssetPath(name)) {
          return (handled: true, bytes: null);
        }
        final normalized = p.posix.normalize(name);
        if (!_isSafeRelativeAssetPath(normalized)) {
          return (handled: true, bytes: null);
        }
        entries[normalized] = file.content;
      }

      if (!entries.containsKey('index.html') ||
          !entries.containsKey('manifest.json')) {
        return (handled: true, bytes: null);
      }

      final manifestDecoded = jsonDecode(utf8.decode(entries['manifest.json']!));
      if (manifestDecoded is! Map || manifestDecoded['state'] != 'library') {
        return (handled: true, bytes: null);
      }

      if (maxCachedBundledCards > 0) {
        while (_bundledZipCache.length >= maxCachedBundledCards) {
          _bundledZipCache.remove(_bundledZipCache.keys.first);
        }
        _bundledZipCache[cardFolder] = entries;
      }
      return (handled: true, bytes: entries[normalizedEntry]);
    } catch (_) {
      return (handled: true, bytes: null);
    }
  }

  static const String _hideLibraryLangSwitcherStyle =
      '<style data-yts-app-chrome="hide-lang-switcher">'
      '.yts-langs,.yts-top .yts-langs{display:none!important;visibility:hidden!important;pointer-events:none!important;}'
      '</style>';

  /// Hides the card's Review-App language switcher when served inside the kid
  /// app's library feed, without modifying ZIP files or their SHA-256 hashes.
  static Uint8List injectLibraryCardChrome(Uint8List bytes) {
    final html = utf8.decode(bytes, allowMalformed: true);
    if (html.contains('data-yts-app-chrome="hide-lang-switcher"')) {
      return bytes;
    }
    final headClose = RegExp(r'</head>', caseSensitive: false).firstMatch(html);
    final patched = headClose != null
        ? '${html.substring(0, headClose.start)}$_hideLibraryLangSwitcherStyle${html.substring(headClose.start)}'
        : '$_hideLibraryLangSwitcherStyle$html';
    return Uint8List.fromList(utf8.encode(patched));
  }

  Future<void> _sendBytes(
    HttpRequest request,
    Uint8List bytes,
    String filePath, {
    bool hideLibraryLangSwitcher = false,
  }) async {
    final res = request.response;
    final payload = (hideLibraryLangSwitcher && _isHtmlPath(filePath))
        ? injectLibraryCardChrome(bytes)
        : bytes;
    final totalLength = payload.length;
    res.headers.contentType = _contentTypeForPath(filePath);
    if (_isHtmlPath(filePath)) {
      res.headers.set('Content-Security-Policy', _cardCspPolicy);
    }
    res.headers.set('Accept-Ranges', 'bytes');

    final rangeHeader = request.headers.value(HttpHeaders.rangeHeader);
    if (rangeHeader != null &&
        rangeHeader.startsWith('bytes=') &&
        totalLength > 0) {
      final spec =
          rangeHeader.substring('bytes='.length).split(',').first.trim();
      final parts = spec.split('-');
      final start = int.tryParse(parts[0]) ?? 0;
      final parsedEnd = parts.length > 1 && parts[1].isNotEmpty
          ? int.tryParse(parts[1])
          : null;
      final end = (parsedEnd ?? (totalLength - 1)).clamp(0, totalLength - 1);

      if (start < 0 || start >= totalLength || start > end) {
        res.statusCode = HttpStatus.requestedRangeNotSatisfiable;
        res.headers.set('Content-Range', 'bytes */$totalLength');
        await res.close();
        return;
      }

      final slice = payload.sublist(start, end + 1);
      res.statusCode = HttpStatus.partialContent;
      res.headers.set('Content-Range', 'bytes $start-$end/$totalLength');
      res.headers.contentLength = slice.length;
      if (request.method == 'GET') {
        res.add(slice);
      }
      await res.close();
      return;
    }

    res.statusCode = HttpStatus.ok;
    res.headers.contentLength = totalLength;
    if (request.method == 'GET') {
      res.add(payload);
    }
    await res.close();
  }

  Future<void> _handleRequest(HttpRequest request) async {
    final res = request.response;
    res.headers.set('Access-Control-Allow-Origin', '*');
    res.headers.set('Cache-Control', 'no-store');
    res.headers.set('X-Content-Type-Options', 'nosniff');

    if (request.method != 'GET' && request.method != 'HEAD') {
      res.statusCode = HttpStatus.methodNotAllowed;
      await res.close();
      return;
    }

    final rawPath = request.uri.path;
    final normalized = p.posix.normalize(rawPath);
    if (normalized.contains('..')) {
      res.statusCode = HttpStatus.forbidden;
      await res.close();
      return;
    }

    if (normalized.startsWith('/assets/')) {
      final assetKey = normalized.substring(1); // strip leading '/'
      const samplePrefix = 'assets/sample_cards/';
      if (assetKey.startsWith(samplePrefix)) {
        final relative = assetKey.substring(samplePrefix.length);
        final slash = relative.indexOf('/');
        if (slash > 0 && slash < relative.length - 1) {
          final cardFolder = relative.substring(0, slash);
          final entryPath = relative.substring(slash + 1);
          final zipResult = await _tryLoadBundledZipEntry(cardFolder, entryPath);
          if (zipResult.handled) {
            if (zipResult.bytes == null) {
              res.statusCode = HttpStatus.notFound;
              await res.close();
              return;
            }
            await _sendBytes(
              request,
              zipResult.bytes!,
              entryPath,
              hideLibraryLangSwitcher: true,
            );
            return;
          }
        }
      }

      try {
        final data = await _assetBundle.load(assetKey);
        final bytes =
            data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
        await _sendBytes(
          request,
          bytes,
          assetKey,
          hideLibraryLangSwitcher: assetKey.startsWith(samplePrefix),
        );
        return;
      } catch (_) {
        res.statusCode = HttpStatus.notFound;
        await res.close();
        return;
      }
    }

    if (normalized.startsWith('/local/')) {
      final segments = normalized.split('/').where((s) => s.isNotEmpty).toList();
      if (segments.length < 3) {
        res.statusCode = HttpStatus.notFound;
        await res.close();
        return;
      }
      final bucketName = segments[1];
      final bucketDir = _localBuckets[bucketName];
      if (bucketDir == null) {
        res.statusCode = HttpStatus.notFound;
        await res.close();
        return;
      }
      final relativeParts = segments.sublist(2);
      final targetPath = p.normalize(p.joinAll([bucketDir.path, ...relativeParts]));
      final rootNormalized = p.normalize(bucketDir.path);
      if (!p.isWithin(rootNormalized, targetPath) && targetPath != rootNormalized) {
        res.statusCode = HttpStatus.forbidden;
        await res.close();
        return;
      }

      final file = File(targetPath);
      if (!await file.exists()) {
        res.statusCode = HttpStatus.notFound;
        await res.close();
        return;
      }

      final bytes = await file.readAsBytes();
      await _sendBytes(
        request,
        bytes,
        targetPath,
        hideLibraryLangSwitcher: bucketName == 'library_bank',
      );
      return;
    }

    res.statusCode = HttpStatus.notFound;
    await res.close();
  }

  static ContentType _contentTypeForPath(String filePath) {
    switch (p.extension(filePath).toLowerCase()) {
      case '.html':
      case '.htm':
        return ContentType('text', 'html', charset: 'utf-8');
      case '.js':
      case '.mjs':
        return ContentType('application', 'javascript', charset: 'utf-8');
      case '.css':
        return ContentType('text', 'css', charset: 'utf-8');
      case '.json':
        return ContentType('application', 'json', charset: 'utf-8');
      case '.svg':
        return ContentType('image', 'svg+xml', charset: 'utf-8');
      case '.png':
        return ContentType('image', 'png');
      case '.jpg':
      case '.jpeg':
        return ContentType('image', 'jpeg');
      case '.webp':
        return ContentType('image', 'webp');
      case '.gif':
        return ContentType('image', 'gif');
      case '.woff':
        return ContentType('font', 'woff');
      case '.woff2':
        return ContentType('font', 'woff2');
      case '.ttf':
        return ContentType('font', 'ttf');
      case '.otf':
        return ContentType('font', 'otf');
      case '.mp3':
        return ContentType('audio', 'mpeg');
      case '.m4a':
        return ContentType('audio', 'mp4');
      case '.aac':
        return ContentType('audio', 'aac');
      case '.wav':
        return ContentType('audio', 'wav');
      case '.ogg':
        return ContentType('audio', 'ogg');
      case '.mp4':
        return ContentType('video', 'mp4');
      case '.mov':
        return ContentType('video', 'quicktime');
      case '.webm':
        return ContentType('video', 'webm');
      case '.wasm':
        return ContentType('application', 'wasm');
      case '.glb':
        return ContentType('model', 'gltf-binary');
      default:
        return ContentType.binary;
    }
  }
}
