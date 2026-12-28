import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import 'family_cloud_models.dart';
import 'family_cloud_provider.dart';

/// Production-ready WebDAV / Private HTTPS Folder implementation of
/// [FamilyCloudProvider].
///
/// Works identically on iOS and Android against Nextcloud, pCloud, Synology,
/// OwnCloud, or any standard WebDAV-compatible cloud folder using plain HTTPS
/// `PROPFIND`, `GET`, `PUT`, and `DELETE` — with zero third-party OAuth SDKs.
class WebDavFamilyCloudProvider implements TransitionTimerCloudProvider {
  WebDavFamilyCloudProvider({
    required this.config,
    http.Client? client,
    this.timeout = const Duration(seconds: 20),
  })  : _client = client ?? http.Client(),
        _ownsClient = client == null {
    _baseUri = _normalizeBaseUri(
      FamilyInvitePayload.validateEndpointUri(config.endpointUrl),
    );
  }

  final FamilyCloudConfig config;
  final http.Client _client;
  final bool _ownsClient;
  final Duration timeout;
  late final Uri _baseUri;

  static const String _rosterFileName = 'family_roster.json';

  static Uri _normalizeBaseUri(Uri uri) {
    final path = uri.path.endsWith('/') ? uri.path : '${uri.path}/';
    return uri.replace(path: path);
  }

  Uri _fileUri(String fileName) => _baseUri.resolve(fileName);

  Map<String, String> _authHeaders({Map<String, String>? extra}) {
    final headers = <String, String>{
      'User-Agent': 'YourTinySyllabus/1.0',
      ...?extra,
    };
    if (config.bearerToken.trim().isNotEmpty) {
      headers['Authorization'] = 'Bearer ${config.bearerToken.trim()}';
    } else if (config.username.isNotEmpty || config.password.isNotEmpty) {
      final token = base64Encode(
        utf8.encode('${config.username}:${config.password}'),
      );
      headers['Authorization'] = 'Basic $token';
    }
    return headers;
  }

  @override
  Future<bool> testConnection() async {
    try {
      final req = http.Request('PROPFIND', _baseUri)
        ..headers.addAll(_authHeaders(extra: {'Depth': '0'}));
      final streamed = await _client.send(req).timeout(timeout);
      await streamed.stream.drain<void>();
      return streamed.statusCode >= 200 && streamed.statusCode < 300;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<List<RemoteCardEntry>> listCards() async {
    final req = http.Request('PROPFIND', _baseUri)
      ..headers.addAll(
        _authHeaders(
          extra: {
            'Depth': '1',
            'Content-Type': 'application/xml; charset=utf-8',
          },
        ),
      )
      ..body =
          '<?xml version="1.0" encoding="utf-8"?>'
          '<d:propfind xmlns:d="DAV:">'
          '<d:prop><d:getetag/><d:getcontentlength/><d:getlastmodified/></d:prop>'
          '</d:propfind>';

    final streamed = await _client.send(req).timeout(timeout);
    final response = await http.Response.fromStream(streamed);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw HttpExceptionWithStatus(
        response.statusCode,
        'WebDAV PROPFIND failed (${response.statusCode})',
      );
    }

    return parsePropfindXml(response.body);
  }

  @override
  Future<String> uploadCard({
    required String cardId,
    required Uint8List zipBytes,
  }) async {
    final safeId = FamilyCloudProvider.validateCardId(cardId);
    final uri = _fileUri('$safeId.ytscard');
    final response = await _client
        .put(
          uri,
          headers: _authHeaders(extra: {'Content-Type': 'application/zip'}),
          body: zipBytes,
        )
        .timeout(timeout);

    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw HttpExceptionWithStatus(
        response.statusCode,
        'WebDAV PUT failed for $safeId (${response.statusCode})',
      );
    }

    final rawEtag = response.headers['etag']?.trim();
    if (rawEtag != null && rawEtag.isNotEmpty) {
      return _cleanEtag(rawEtag);
    }
    return 'len_${zipBytes.length}_${DateTime.now().millisecondsSinceEpoch}';
  }

  @override
  Future<Uint8List> downloadCard(String cardId) async {
    final safeId = FamilyCloudProvider.validateCardId(cardId);
    final uri = _fileUri('$safeId.ytscard');
    final response =
        await _client.get(uri, headers: _authHeaders()).timeout(timeout);

    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw HttpExceptionWithStatus(
        response.statusCode,
        'WebDAV GET failed for $safeId (${response.statusCode})',
      );
    }
    return response.bodyBytes;
  }

  @override
  Future<void> deleteCard(String cardId) async {
    final safeId = FamilyCloudProvider.validateCardId(cardId);
    final uri = _fileUri('$safeId.ytscard');
    final response =
        await _client.delete(uri, headers: _authHeaders()).timeout(timeout);
    if (response.statusCode == 404) return;
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw HttpExceptionWithStatus(
        response.statusCode,
        'WebDAV DELETE failed for $safeId (${response.statusCode})',
      );
    }
  }

  @override
  Future<void> uploadRoster(List<FamilyKidRosterEntry> kids) async {
    final uri = _fileUri(_rosterFileName);
    final payload = jsonEncode({
      'schemaVersion': 1,
      'updatedAt': DateTime.now().toIso8601String(),
      'kids': kids.map((k) => k.toJson()).toList(),
    });
    final response = await _client
        .put(
          uri,
          headers: _authHeaders(
            extra: {'Content-Type': 'application/json; charset=utf-8'},
          ),
          body: payload,
        )
        .timeout(timeout);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw HttpExceptionWithStatus(
        response.statusCode,
        'WebDAV roster PUT failed (${response.statusCode})',
      );
    }
  }

  @override
  Future<List<FamilyKidRosterEntry>> downloadRoster() async {
    final uri = _fileUri(_rosterFileName);
    final response =
        await _client.get(uri, headers: _authHeaders()).timeout(timeout);
    if (response.statusCode == 404) return const [];
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw HttpExceptionWithStatus(
        response.statusCode,
        'WebDAV roster GET failed (${response.statusCode})',
      );
    }
    try {
      final decoded = jsonDecode(response.body);
      if (decoded is Map<String, dynamic>) {
        final rawKids = (decoded['kids'] as List?) ?? const [];
        return rawKids
            .whereType<Map<String, dynamic>>()
            .map(FamilyKidRosterEntry.fromJson)
            .where((k) => k.id.isNotEmpty)
            .toList();
      }
    } catch (_) {}
    return const [];
  }

  @override
  Future<void> uploadTimerState(RemoteTransitionTimerPayload payload) async {
    final uri = _fileUri(RemoteTransitionTimerPayload.fileName);
    final response = await _client
        .put(
          uri,
          headers: _authHeaders(
            extra: {'Content-Type': 'application/json; charset=utf-8'},
          ),
          body: jsonEncode(payload.toJson()),
        )
        .timeout(timeout);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw HttpExceptionWithStatus(
        response.statusCode,
        'WebDAV timer state PUT failed (${response.statusCode})',
      );
    }
  }

  @override
  Future<RemoteTransitionTimerPayload?> downloadTimerState() async {
    final uri = _fileUri(RemoteTransitionTimerPayload.fileName);
    final response =
        await _client.get(uri, headers: _authHeaders()).timeout(timeout);
    if (response.statusCode == 404) return null;
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw HttpExceptionWithStatus(
        response.statusCode,
        'WebDAV timer state GET failed (${response.statusCode})',
      );
    }
    try {
      return RemoteTransitionTimerPayload.tryFromJson(
        jsonDecode(response.body),
      );
    } catch (_) {
      return null;
    }
  }

  void dispose() {
    if (_ownsClient) {
      _client.close();
    }
  }

  /// Parses a standard WebDAV `207 Multi-Status` XML body into `.ytscard`
  /// [RemoteCardEntry] items (namespace-agnostic: handles `d:`, `D:`, or no prefix).
  static List<RemoteCardEntry> parsePropfindXml(String xmlBody) {
    final entries = <RemoteCardEntry>[];
    final responsePattern = RegExp(
      r'<(?:[A-Za-z0-9_-]+:)?response\b[^>]*>([\s\S]*?)</(?:[A-Za-z0-9_-]+:)?response>',
      caseSensitive: false,
    );

    String? extractTag(String block, String tagName) {
      final pattern = RegExp(
        '<(?:[A-Za-z0-9_-]+:)?$tagName\\b[^>]*>([\\s\\S]*?)</(?:[A-Za-z0-9_-]+:)?$tagName>',
        caseSensitive: false,
      );
      final match = pattern.firstMatch(block);
      return match?.group(1)?.trim();
    }

    for (final match in responsePattern.allMatches(xmlBody)) {
      final block = match.group(1) ?? '';
      final hrefRaw = extractTag(block, 'href');
      if (hrefRaw == null || hrefRaw.isEmpty) continue;

      final decodedHref = Uri.decodeFull(hrefRaw);
      final segments =
          decodedHref.split('/').where((s) => s.isNotEmpty).toList();
      if (segments.isEmpty) continue;
      final fileName = segments.last;
      if (!fileName.toLowerCase().endsWith('.ytscard')) continue;

      final cardId = fileName.substring(0, fileName.length - '.ytscard'.length);
      if (!RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(cardId)) continue;

      final etagRaw = extractTag(block, 'getetag') ?? '';
      final lengthRaw = extractTag(block, 'getcontentlength') ?? '';
      final modRaw = extractTag(block, 'getlastmodified');

      entries.add(
        RemoteCardEntry(
          cardId: cardId,
          fileName: fileName,
          etag: etagRaw.isNotEmpty ? _cleanEtag(etagRaw) : 'etag_$cardId',
          sizeBytes: int.tryParse(lengthRaw) ?? 0,
          lastModified: modRaw != null ? _tryParseHttpDate(modRaw) : null,
        ),
      );
    }

    return entries;
  }

  static String _cleanEtag(String raw) {
    var cleaned = raw.trim();
    if (cleaned.startsWith('W/')) {
      cleaned = cleaned.substring(2).trim();
    }
    if (cleaned.startsWith('"') && cleaned.endsWith('"') && cleaned.length >= 2) {
      cleaned = cleaned.substring(1, cleaned.length - 1);
    }
    if (cleaned.startsWith('&quot;') && cleaned.endsWith('&quot;')) {
      cleaned = cleaned.substring(6, cleaned.length - 6);
    }
    return cleaned;
  }

  static DateTime? _tryParseHttpDate(String raw) {
    final iso = DateTime.tryParse(raw);
    if (iso != null) return iso;
    return null;
  }
}

class HttpExceptionWithStatus implements Exception {
  HttpExceptionWithStatus(this.statusCode, this.message);
  final int statusCode;
  final String message;

  @override
  String toString() => message;
}
