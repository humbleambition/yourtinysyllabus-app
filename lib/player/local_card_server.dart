import 'dart:async';
import 'dart:io';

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
  })  : _assetBundle = assetBundle ?? rootBundle,
        _localBuckets = Map<String, Directory>.from(localBuckets ?? const {});

  final AssetBundle _assetBundle;
  final Map<String, Directory> _localBuckets;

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

  Future<void> _handleRequest(HttpRequest request) async {
    final res = request.response;
    res.headers.set('Access-Control-Allow-Origin', '*');
    res.headers.set('Cache-Control', 'no-store');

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
      try {
        final data = await _assetBundle.load(assetKey);
        final bytes = data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
        res.statusCode = HttpStatus.ok;
        res.headers.contentType = _contentTypeForPath(assetKey);
        res.headers.contentLength = bytes.length;
        if (request.method == 'GET') {
          res.add(bytes);
        }
        await res.close();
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
      res.statusCode = HttpStatus.ok;
      res.headers.contentType = _contentTypeForPath(targetPath);
      res.headers.contentLength = bytes.length;
      if (request.method == 'GET') {
        res.add(bytes);
      }
      await res.close();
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
      case '.mp3':
        return ContentType('audio', 'mpeg');
      case '.wav':
        return ContentType('audio', 'wav');
      case '.ogg':
        return ContentType('audio', 'ogg');
      case '.wasm':
        return ContentType('application', 'wasm');
      case '.glb':
        return ContentType('model', 'gltf-binary');
      default:
        return ContentType.binary;
    }
  }
}
