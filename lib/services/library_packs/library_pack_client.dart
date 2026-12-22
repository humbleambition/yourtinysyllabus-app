import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import 'library_pack_source.dart';

/// Response from a cookie-free, anonymous `GET` request to `/packs/`.
class PackHttpResponse {
  const PackHttpResponse({
    required this.statusCode,
    required this.body,
    this.etag,
    this.notModified = false,
  });

  final int statusCode;
  final String body;
  final String? etag;
  final bool notModified;
}

/// Plain HTTPS `GET` transport for public approved library packs.
/// Zero cookies, zero user/device tracking headers, zero analytics.
abstract class LibraryPackHttpClient {
  Future<PackHttpResponse> getJson(Uri uri, {String? ifNoneMatch});
  Future<Uint8List> getBytes(Uri uri);
}

class HttpLibraryPackClient implements LibraryPackHttpClient {
  HttpLibraryPackClient({
    http.Client? client,
    this.timeout = const Duration(seconds: 20),
  })  : _client = client ?? http.Client(),
        _ownsClient = client == null;

  final http.Client _client;
  final bool _ownsClient;
  final Duration timeout;

  static void validatePackUri(Uri uri) =>
      LibraryPackSourceConfig.validateScheme(uri);

  /// Redirects are not followed: they could lead to a host, or to plain HTTP,
  /// that the source check never saw. A 3xx answer counts as a failed download.
  Future<http.Response> _get(Uri uri, {Map<String, String>? headers}) {
    validatePackUri(uri);
    final request = http.Request('GET', uri)..followRedirects = false;
    if (headers != null) request.headers.addAll(headers);
    return _client
        .send(request)
        .then(http.Response.fromStream)
        .timeout(timeout);
  }

  Map<String, String> _anonymousHeaders({String? ifNoneMatch}) => {
        'Accept': 'application/json',
        if (ifNoneMatch != null && ifNoneMatch.isNotEmpty)
          'If-None-Match': ifNoneMatch,
      };

  @override
  Future<PackHttpResponse> getJson(Uri uri, {String? ifNoneMatch}) async {
    final res =
        await _get(uri, headers: _anonymousHeaders(ifNoneMatch: ifNoneMatch));

    if (res.statusCode == HttpStatus.notModified) {
      return PackHttpResponse(
        statusCode: res.statusCode,
        body: '',
        etag: res.headers['etag'] ?? ifNoneMatch,
        notModified: true,
      );
    }

    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw HttpException(
        'Pack GET failed (${res.statusCode}) for $uri',
        uri: uri,
      );
    }

    return PackHttpResponse(
      statusCode: res.statusCode,
      body: utf8.decode(res.bodyBytes),
      etag: res.headers['etag'],
    );
  }

  @override
  Future<Uint8List> getBytes(Uri uri) async {
    final res = await _get(uri);
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw HttpException(
        'Pack bundle GET failed (${res.statusCode}) for $uri',
        uri: uri,
      );
    }
    return res.bodyBytes;
  }

  void dispose() {
    if (_ownsClient) {
      _client.close();
    }
  }
}

/// Deterministic in-memory mock pack server for unit/widget tests.
class InMemoryLibraryPackClient implements LibraryPackHttpClient {
  final Map<String, ({String body, String etag})> _jsonRoutes = {};
  final Map<String, Uint8List> _binaryRoutes = {};

  int requestCount = 0;
  final List<String> requestedPaths = [];
  bool simulateOffline = false;

  void seedJson(String pathOrUrl, Map<String, dynamic> json, {String etag = 'e1'}) {
    _jsonRoutes[_normalizeKey(pathOrUrl)] = (
      body: jsonEncode(json),
      etag: etag,
    );
  }

  void seedBytes(String pathOrUrl, List<int> bytes) {
    _binaryRoutes[_normalizeKey(pathOrUrl)] = Uint8List.fromList(bytes);
  }

  static String _normalizeKey(String raw) {
    final uri = Uri.tryParse(raw);
    if (uri != null && uri.hasScheme) return uri.path;
    return raw.startsWith('/') ? raw : '/$raw';
  }

  @override
  Future<PackHttpResponse> getJson(Uri uri, {String? ifNoneMatch}) async {
    if (simulateOffline) {
      throw const SocketException('Simulated offline');
    }
    requestCount++;
    requestedPaths.add(uri.path);
    final hit = _jsonRoutes[uri.path];
    if (hit == null) {
      throw HttpException('Not found: ${uri.path}', uri: uri);
    }
    if (ifNoneMatch != null && ifNoneMatch == hit.etag) {
      return PackHttpResponse(
        statusCode: HttpStatus.notModified,
        body: '',
        etag: hit.etag,
        notModified: true,
      );
    }
    return PackHttpResponse(
      statusCode: HttpStatus.ok,
      body: hit.body,
      etag: hit.etag,
    );
  }

  @override
  Future<Uint8List> getBytes(Uri uri) async {
    if (simulateOffline) {
      throw const SocketException('Simulated offline');
    }
    requestCount++;
    requestedPaths.add(uri.path);
    final hit = _binaryRoutes[uri.path];
    if (hit == null) {
      throw HttpException('Not found: ${uri.path}', uri: uri);
    }
    return Uint8List.fromList(hit);
  }
}
