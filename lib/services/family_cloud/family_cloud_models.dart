import 'dart:convert';
import 'dart:io';

/// Lightweight child descriptor shared inside a Family Invite or `family_roster.json`
/// so remote family contributors can pick recipient checkboxes without any server
/// or user account. Contains only display nickname, avatar emoji, and local profile ID.
class FamilyKidRosterEntry {
  const FamilyKidRosterEntry({
    required this.id,
    required this.name,
    this.avatar = '🦊',
  });

  final String id;
  final String name;
  final String avatar;

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'avatar': avatar,
      };

  factory FamilyKidRosterEntry.fromJson(Map<String, dynamic> json) {
    return FamilyKidRosterEntry(
      id: (json['id'] ?? '').toString(),
      name: (json['name'] ?? 'Little Explorer').toString(),
      avatar: (json['avatar'] ?? '🦊').toString(),
    );
  }
}

/// Configuration for "Bring Your Own Family Cloud" (private HTTPS/WebDAV folder).
/// Zero company servers, zero third-party OAuth SDKs.
class FamilyCloudConfig {
  const FamilyCloudConfig({
    this.enabled = false,
    this.endpointUrl = '',
    this.username = '',
    this.password = '',
    this.bearerToken = '',
    this.familyName = 'Our Family Folder',
    this.wifiOnly = true,
  });

  final bool enabled;
  final String endpointUrl;
  final String username;
  final String password;
  final String bearerToken;
  final String familyName;
  final bool wifiOnly;

  bool get isConfigured => enabled && endpointUrl.trim().isNotEmpty;

  FamilyCloudConfig copyWith({
    bool? enabled,
    String? endpointUrl,
    String? username,
    String? password,
    String? bearerToken,
    String? familyName,
    bool? wifiOnly,
  }) {
    return FamilyCloudConfig(
      enabled: enabled ?? this.enabled,
      endpointUrl: endpointUrl ?? this.endpointUrl,
      username: username ?? this.username,
      password: password ?? this.password,
      bearerToken: bearerToken ?? this.bearerToken,
      familyName: familyName ?? this.familyName,
      wifiOnly: wifiOnly ?? this.wifiOnly,
    );
  }

  Map<String, dynamic> toJson() => {
        'enabled': enabled,
        'endpointUrl': endpointUrl,
        'username': username,
        'password': password,
        'bearerToken': bearerToken,
        'familyName': familyName,
        'wifiOnly': wifiOnly,
      };

  factory FamilyCloudConfig.fromJson(Map<String, dynamic> json) {
    return FamilyCloudConfig(
      enabled: (json['enabled'] as bool?) ?? false,
      endpointUrl: (json['endpointUrl'] ?? '').toString(),
      username: (json['username'] ?? '').toString(),
      password: (json['password'] ?? '').toString(),
      bearerToken: (json['bearerToken'] ?? '').toString(),
      familyName: (json['familyName'] ?? 'Our Family Folder').toString(),
      wifiOnly: (json['wifiOnly'] as bool?) ?? true,
    );
  }
}

/// Compact, shareable Family Invite link/code (`ytsfamily://join?v=1&d=...`)
/// that lets a remote parent or grandparent connect in one paste/scan without
/// creating an account or signing in with an OAuth SDK.
class FamilyInvitePayload {
  const FamilyInvitePayload({
    required this.endpointUrl,
    this.username = '',
    this.password = '',
    this.bearerToken = '',
    this.familyName = 'Our Family Folder',
    this.kids = const [],
    this.version = 1,
  });

  static const String scheme = 'ytsfamily';
  static const String prefix = 'ytsfamily://join?v=1&d=';

  final String endpointUrl;
  final String username;
  final String password;
  final String bearerToken;
  final String familyName;
  final List<FamilyKidRosterEntry> kids;
  final int version;

  /// Validates that [url] is HTTPS (or loopback HTTP for local tests).
  static Uri validateEndpointUri(String url) {
    final trimmed = url.trim();
    final uri = Uri.tryParse(trimmed);
    if (uri == null || !uri.hasScheme || uri.host.isEmpty) {
      throw const FormatException('Family Cloud URL must be a valid URL');
    }
    final isHttps = uri.scheme == 'https';
    final isLoopbackHttp = uri.scheme == 'http' &&
        (uri.host == '127.0.0.1' || uri.host == 'localhost');
    if (!isHttps && !isLoopbackHttp) {
      throw const FormatException(
        'Family Cloud URL must use HTTPS for privacy and security',
      );
    }
    return uri;
  }

  /// Encodes this invite into a compact shareable link string.
  String encode() {
    validateEndpointUri(endpointUrl);
    final map = <String, dynamic>{
      'v': version,
      'u': endpointUrl.trim(),
      if (username.isNotEmpty) 'n': username,
      if (password.isNotEmpty) 'p': password,
      if (bearerToken.isNotEmpty) 't': bearerToken,
      if (familyName.isNotEmpty) 'f': familyName,
      if (kids.isNotEmpty) 'k': kids.map((k) => k.toJson()).toList(),
    };
    final jsonBytes = utf8.encode(jsonEncode(map));
    final compressed = gzip.encode(jsonBytes);
    final encoded = base64Url.encode(compressed).replaceAll('=', '');
    return '$prefix$encoded';
  }

  /// Decodes a `ytsfamily://join?v=1&d=...` link or bare base64url payload.
  factory FamilyInvitePayload.decode(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) {
      throw const FormatException('Invite code is empty');
    }

    String dataSegment;
    if (trimmed.startsWith('$scheme://')) {
      final uri = Uri.tryParse(trimmed);
      if (uri == null || uri.scheme != scheme) {
        throw const FormatException('Invalid Family Invite link');
      }
      dataSegment = uri.queryParameters['d'] ?? '';
    } else {
      dataSegment = trimmed;
    }

    if (dataSegment.isEmpty) {
      throw const FormatException('Family Invite link missing payload data');
    }

    // Restore base64 padding
    final mod = dataSegment.length % 4;
    if (mod != 0) {
      dataSegment = '$dataSegment${'=' * (4 - mod)}';
    }

    final Map<String, dynamic> map;
    try {
      final compressed = base64Url.decode(dataSegment);
      final jsonBytes = gzip.decode(compressed);
      final decoded = jsonDecode(utf8.decode(jsonBytes));
      if (decoded is! Map<String, dynamic>) {
        throw const FormatException('Invite payload must be a JSON object');
      }
      map = decoded;
    } catch (err) {
      throw FormatException('Could not decode Family Invite: $err');
    }

    final endpoint = (map['u'] ?? '').toString().trim();
    validateEndpointUri(endpoint);

    final rawKids = (map['k'] as List?) ?? const [];
    final kids = rawKids
        .whereType<Map<String, dynamic>>()
        .map(FamilyKidRosterEntry.fromJson)
        .where((k) => k.id.isNotEmpty)
        .toList();

    return FamilyInvitePayload(
      version: (map['v'] as num?)?.toInt() ?? 1,
      endpointUrl: endpoint,
      username: (map['n'] ?? '').toString(),
      password: (map['p'] ?? '').toString(),
      bearerToken: (map['t'] ?? '').toString(),
      familyName: (map['f'] ?? 'Our Family Folder').toString(),
      kids: kids,
    );
  }

  FamilyCloudConfig toCloudConfig({bool wifiOnly = true}) {
    return FamilyCloudConfig(
      enabled: true,
      endpointUrl: endpointUrl,
      username: username,
      password: password,
      bearerToken: bearerToken,
      familyName: familyName,
      wifiOnly: wifiOnly,
    );
  }
}

/// Metadata for a `.ytscard` bundle stored in the remote Family Cloud folder.
class RemoteCardEntry {
  const RemoteCardEntry({
    required this.cardId,
    required this.fileName,
    required this.etag,
    this.sizeBytes = 0,
    this.lastModified,
  });

  final String cardId;
  final String fileName;
  final String etag;
  final int sizeBytes;
  final DateTime? lastModified;
}

/// Persistent incremental sync record for a card.
class SyncedCardMeta {
  const SyncedCardMeta({
    required this.cardId,
    required this.etag,
    required this.syncedAt,
    this.uploadedByLocal = false,
    this.offloadedLocally = false,
    this.sizeBytes = 0,
  });

  final String cardId;
  final String etag;
  final DateTime syncedAt;
  final bool uploadedByLocal;
  final bool offloadedLocally;
  final int sizeBytes;

  SyncedCardMeta copyWith({
    String? etag,
    DateTime? syncedAt,
    bool? uploadedByLocal,
    bool? offloadedLocally,
    int? sizeBytes,
  }) {
    return SyncedCardMeta(
      cardId: cardId,
      etag: etag ?? this.etag,
      syncedAt: syncedAt ?? this.syncedAt,
      uploadedByLocal: uploadedByLocal ?? this.uploadedByLocal,
      offloadedLocally: offloadedLocally ?? this.offloadedLocally,
      sizeBytes: sizeBytes ?? this.sizeBytes,
    );
  }

  Map<String, dynamic> toJson() => {
        'cardId': cardId,
        'etag': etag,
        'syncedAt': syncedAt.toIso8601String(),
        'uploadedByLocal': uploadedByLocal,
        'offloadedLocally': offloadedLocally,
        'sizeBytes': sizeBytes,
      };

  factory SyncedCardMeta.fromJson(Map<String, dynamic> json) {
    return SyncedCardMeta(
      cardId: (json['cardId'] ?? '').toString(),
      etag: (json['etag'] ?? '').toString(),
      syncedAt:
          DateTime.tryParse((json['syncedAt'] ?? '').toString()) ?? DateTime.now(),
      uploadedByLocal: (json['uploadedByLocal'] as bool?) ?? false,
      offloadedLocally: (json['offloadedLocally'] as bool?) ?? false,
      sizeBytes: (json['sizeBytes'] as num?)?.toInt() ?? 0,
    );
  }
}

/// Summary of a single sync pass.
class FamilySyncResult {
  const FamilySyncResult({
    this.uploadedIds = const [],
    this.downloadedIds = const [],
    this.skippedIds = const [],
    this.offloadedIds = const [],
    this.failedIds = const {},
    this.skippedDueToOffline = false,
    required this.syncedAt,
  });

  final List<String> uploadedIds;
  final List<String> downloadedIds;
  final List<String> skippedIds;
  final List<String> offloadedIds;
  final Map<String, String> failedIds;
  final bool skippedDueToOffline;
  final DateTime syncedAt;

  bool get hasErrors => failedIds.isNotEmpty;
}
