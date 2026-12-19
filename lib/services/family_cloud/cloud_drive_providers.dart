import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

import 'family_cloud_models.dart';
import 'family_cloud_provider.dart';
import 'in_memory_family_cloud_provider.dart';
import 'webdav_family_cloud_provider.dart';

/// Extended capability for cloud drive providers that can auto-create a
/// dedicated, invite-only folder per child profile (`YourTinySyllabus - [ChildName]`).
abstract class ChildFolderCapableCloudProvider implements FamilyCloudProvider {
  Future<ChildCloudFolderLink> createOrLinkChildFolder({
    required String profileId,
    required String childName,
    String accountEmailHint = '',
  });
}

/// Google Drive REST v3 adapter using the user's own Drive account bearer token.
///
/// Zero company servers, zero third-party OAuth tracking SDKs: communicates
/// strictly between the family's device and `googleapis.com`.
class GoogleDriveFamilyCloudProvider
    implements ChildFolderCapableCloudProvider {
  GoogleDriveFamilyCloudProvider({
    required this.bearerToken,
    this.folderId = '',
    this.accountEmailHint = '',
    http.Client? client,
    this.timeout = const Duration(seconds: 20),
    Uri? apiBaseUri,
    Uri? uploadBaseUri,
  })  : _client = client ?? http.Client(),
        _ownsClient = client == null,
        _apiBaseUri = apiBaseUri ?? Uri.parse('https://www.googleapis.com/drive/v3/'),
        _uploadBaseUri =
            uploadBaseUri ?? Uri.parse('https://www.googleapis.com/upload/drive/v3/');

  final String bearerToken;
  final String folderId;
  final String accountEmailHint;
  final http.Client _client;
  final bool _ownsClient;
  final Duration timeout;
  final Uri _apiBaseUri;
  final Uri _uploadBaseUri;

  static const String _rosterFileName = 'family_roster.json';

  Map<String, String> _headers([Map<String, String>? extra]) => {
        'Authorization': 'Bearer ${bearerToken.trim()}',
        ...?extra,
      };

  @override
  Future<ChildCloudFolderLink> createOrLinkChildFolder({
    required String profileId,
    required String childName,
    String accountEmailHint = '',
  }) async {
    final folderName = ChildCloudFolderLink.defaultFolderNameForChild(childName);
    final res = await _client
        .post(
          _apiBaseUri.resolve('files?fields=id,name,webViewLink'),
          headers: _headers({'Content-Type': 'application/json; charset=utf-8'}),
          body: jsonEncode({
            'name': folderName,
            'mimeType': 'application/vnd.google-apps.folder',
            if (folderId.isNotEmpty) 'parents': [folderId],
          }),
        )
        .timeout(timeout);
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw HttpExceptionWithStatus(
        res.statusCode,
        'Google Drive folder creation failed (${res.statusCode})',
      );
    }
    final decoded = jsonDecode(res.body) as Map<String, dynamic>;
    final newId = (decoded['id'] ?? '').toString();
    final shareUrl = (decoded['webViewLink'] ??
            'https://drive.google.com/drive/folders/$newId')
        .toString();
    ChildCloudFolderLink.validateInviteOnlyFolderUrl(
      shareUrl,
      FamilyCloudProviderType.googleDrive,
    );
    return ChildCloudFolderLink(
      profileId: profileId,
      childName: childName,
      provider: FamilyCloudProviderType.googleDrive,
      folderId: newId,
      folderName: folderName,
      folderShareUrl: shareUrl,
      accountEmailHint:
          accountEmailHint.isNotEmpty ? accountEmailHint : this.accountEmailHint,
      connectedAt: DateTime.now().toUtc(),
    );
  }

  @override
  Future<bool> testConnection() async {
    if (bearerToken.trim().isEmpty || folderId.trim().isEmpty) return false;
    try {
      final res = await _client
          .get(
            _apiBaseUri.resolve('files/$folderId?fields=id,name'),
            headers: _headers(),
          )
          .timeout(timeout);
      return res.statusCode >= 200 && res.statusCode < 300;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<List<RemoteCardEntry>> listCards() async {
    final query = Uri.encodeQueryComponent(
      "'$folderId' in parents and trashed = false",
    );
    final uri = _apiBaseUri.resolve(
      'files?q=$query&fields=files(id,name,md5Checksum,size,modifiedTime)',
    );
    final res = await _client.get(uri, headers: _headers()).timeout(timeout);
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw HttpExceptionWithStatus(
        res.statusCode,
        'Google Drive list failed (${res.statusCode})',
      );
    }
    final decoded = jsonDecode(res.body) as Map<String, dynamic>;
    final files = (decoded['files'] as List?) ?? const [];
    final entries = <RemoteCardEntry>[];
    for (final raw in files.whereType<Map<String, dynamic>>()) {
      final name = (raw['name'] ?? '').toString();
      if (!name.toLowerCase().endsWith('.ytscard')) continue;
      final cardId = name.substring(0, name.length - '.ytscard'.length);
      if (!RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(cardId)) continue;
      entries.add(
        RemoteCardEntry(
          cardId: cardId,
          fileName: name,
          etag: (raw['md5Checksum'] ?? raw['id'] ?? 'gdrive_$cardId').toString(),
          sizeBytes: int.tryParse((raw['size'] ?? '0').toString()) ?? 0,
          lastModified: raw['modifiedTime'] != null
              ? DateTime.tryParse(raw['modifiedTime'].toString())
              : null,
        ),
      );
    }
    return entries;
  }

  Future<String?> _findFileId(String fileName) async {
    final query = Uri.encodeQueryComponent(
      "name = '$fileName' and '$folderId' in parents and trashed = false",
    );
    final uri = _apiBaseUri.resolve('files?q=$query&fields=files(id,md5Checksum)');
    final res = await _client.get(uri, headers: _headers()).timeout(timeout);
    if (res.statusCode < 200 || res.statusCode >= 300) return null;
    final decoded = jsonDecode(res.body) as Map<String, dynamic>;
    final files = (decoded['files'] as List?) ?? const [];
    if (files.isEmpty) return null;
    return (files.first as Map<String, dynamic>)['id']?.toString();
  }

  @override
  Future<String> uploadCard({
    required String cardId,
    required Uint8List zipBytes,
  }) async {
    final safeId = FamilyCloudProvider.validateCardId(cardId);
    final fileName = '$safeId.ytscard';
    return _uploadMultipartFile(
      fileName: fileName,
      mimeType: 'application/zip',
      bytes: zipBytes,
    );
  }

  Future<String> _uploadMultipartFile({
    required String fileName,
    required String mimeType,
    required List<int> bytes,
  }) async {
    final existingId = await _findFileId(fileName);
    const boundary = 'yts_gdrive_boundary_7f3a';
    final metaJson = jsonEncode({
      'name': fileName,
      if (existingId == null && folderId.isNotEmpty) 'parents': [folderId],
    });
    final prefix = utf8.encode(
      '--$boundary\r\nContent-Type: application/json; charset=UTF-8\r\n\r\n$metaJson\r\n'
      '--$boundary\r\nContent-Type: $mimeType\r\n\r\n',
    );
    final suffix = utf8.encode('\r\n--$boundary--');
    final body = Uint8List.fromList([...prefix, ...bytes, ...suffix]);

    final uri = existingId != null
        ? _uploadBaseUri.resolve('files/$existingId?uploadType=multipart&fields=id,md5Checksum')
        : _uploadBaseUri.resolve('files?uploadType=multipart&fields=id,md5Checksum');

    final res = existingId != null
        ? await _client
            .patch(
              uri,
              headers: _headers({
                'Content-Type': 'multipart/related; boundary=$boundary',
              }),
              body: body,
            )
            .timeout(timeout)
        : await _client
            .post(
              uri,
              headers: _headers({
                'Content-Type': 'multipart/related; boundary=$boundary',
              }),
              body: body,
            )
            .timeout(timeout);

    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw HttpExceptionWithStatus(
        res.statusCode,
        'Google Drive upload failed for $fileName (${res.statusCode})',
      );
    }
    final decoded = jsonDecode(res.body) as Map<String, dynamic>;
    return (decoded['md5Checksum'] ?? decoded['id'] ?? 'gdrive_${bytes.length}')
        .toString();
  }

  @override
  Future<Uint8List> downloadCard(String cardId) async {
    final safeId = FamilyCloudProvider.validateCardId(cardId);
    final fileId = await _findFileId('$safeId.ytscard');
    if (fileId == null) {
      throw HttpExceptionWithStatus(404, 'Google Drive card not found: $safeId');
    }
    final res = await _client
        .get(_apiBaseUri.resolve('files/$fileId?alt=media'), headers: _headers())
        .timeout(timeout);
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw HttpExceptionWithStatus(
        res.statusCode,
        'Google Drive download failed ($safeId: ${res.statusCode})',
      );
    }
    return res.bodyBytes;
  }

  @override
  Future<void> deleteCard(String cardId) async {
    final safeId = FamilyCloudProvider.validateCardId(cardId);
    final fileId = await _findFileId('$safeId.ytscard');
    if (fileId == null) return;
    final res = await _client
        .delete(_apiBaseUri.resolve('files/$fileId'), headers: _headers())
        .timeout(timeout);
    if (res.statusCode != 404 && (res.statusCode < 200 || res.statusCode >= 300)) {
      throw HttpExceptionWithStatus(
        res.statusCode,
        'Google Drive delete failed (${res.statusCode})',
      );
    }
  }

  @override
  Future<void> uploadRoster(List<FamilyKidRosterEntry> kids) async {
    final payload = utf8.encode(
      jsonEncode({
        'schemaVersion': 1,
        'updatedAt': DateTime.now().toIso8601String(),
        'kids': kids.map((k) => k.toJson()).toList(),
      }),
    );
    await _uploadMultipartFile(
      fileName: _rosterFileName,
      mimeType: 'application/json',
      bytes: payload,
    );
  }

  @override
  Future<List<FamilyKidRosterEntry>> downloadRoster() async {
    final fileId = await _findFileId(_rosterFileName);
    if (fileId == null) return const [];
    final res = await _client
        .get(_apiBaseUri.resolve('files/$fileId?alt=media'), headers: _headers())
        .timeout(timeout);
    if (res.statusCode < 200 || res.statusCode >= 300) return const [];
    try {
      final decoded = jsonDecode(res.body);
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

  void dispose() {
    if (_ownsClient) _client.close();
  }
}

/// Microsoft OneDrive Graph REST adapter using the user's own OneDrive token.
class OneDriveFamilyCloudProvider implements ChildFolderCapableCloudProvider {
  OneDriveFamilyCloudProvider({
    required this.bearerToken,
    this.folderId = '',
    this.accountEmailHint = '',
    http.Client? client,
    this.timeout = const Duration(seconds: 20),
    Uri? graphBaseUri,
  })  : _client = client ?? http.Client(),
        _ownsClient = client == null,
        _graphBaseUri =
            graphBaseUri ?? Uri.parse('https://graph.microsoft.com/v1.0/me/drive/');

  final String bearerToken;
  final String folderId;
  final String accountEmailHint;
  final http.Client _client;
  final bool _ownsClient;
  final Duration timeout;
  final Uri _graphBaseUri;

  static const String _rosterFileName = 'family_roster.json';

  Map<String, String> _headers([Map<String, String>? extra]) => {
        'Authorization': 'Bearer ${bearerToken.trim()}',
        ...?extra,
      };

  @override
  Future<ChildCloudFolderLink> createOrLinkChildFolder({
    required String profileId,
    required String childName,
    String accountEmailHint = '',
  }) async {
    final folderName = ChildCloudFolderLink.defaultFolderNameForChild(childName);
    final parentSeg = folderId.isNotEmpty ? 'items/$folderId/children' : 'root/children';
    final res = await _client
        .post(
          _graphBaseUri.resolve(parentSeg),
          headers: _headers({'Content-Type': 'application/json; charset=utf-8'}),
          body: jsonEncode({
            'name': folderName,
            'folder': <String, dynamic>{},
            '@microsoft.graph.conflictBehavior': 'replace',
          }),
        )
        .timeout(timeout);
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw HttpExceptionWithStatus(
        res.statusCode,
        'OneDrive folder creation failed (${res.statusCode})',
      );
    }
    final decoded = jsonDecode(res.body) as Map<String, dynamic>;
    final newId = (decoded['id'] ?? '').toString();
    final shareUrl = (decoded['webUrl'] ??
            'https://onedrive.live.com/?id=$newId')
        .toString();
    ChildCloudFolderLink.validateInviteOnlyFolderUrl(
      shareUrl,
      FamilyCloudProviderType.oneDrive,
    );
    return ChildCloudFolderLink(
      profileId: profileId,
      childName: childName,
      provider: FamilyCloudProviderType.oneDrive,
      folderId: newId,
      folderName: folderName,
      folderShareUrl: shareUrl,
      accountEmailHint:
          accountEmailHint.isNotEmpty ? accountEmailHint : this.accountEmailHint,
      connectedAt: DateTime.now().toUtc(),
    );
  }

  @override
  Future<bool> testConnection() async {
    if (bearerToken.trim().isEmpty || folderId.trim().isEmpty) return false;
    try {
      final res = await _client
          .get(_graphBaseUri.resolve('items/$folderId'), headers: _headers())
          .timeout(timeout);
      return res.statusCode >= 200 && res.statusCode < 300;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<List<RemoteCardEntry>> listCards() async {
    final res = await _client
        .get(_graphBaseUri.resolve('items/$folderId/children'), headers: _headers())
        .timeout(timeout);
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw HttpExceptionWithStatus(
        res.statusCode,
        'OneDrive list failed (${res.statusCode})',
      );
    }
    final decoded = jsonDecode(res.body) as Map<String, dynamic>;
    final items = (decoded['value'] as List?) ?? const [];
    final entries = <RemoteCardEntry>[];
    for (final raw in items.whereType<Map<String, dynamic>>()) {
      final name = (raw['name'] ?? '').toString();
      if (!name.toLowerCase().endsWith('.ytscard')) continue;
      final cardId = name.substring(0, name.length - '.ytscard'.length);
      if (!RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(cardId)) continue;
      entries.add(
        RemoteCardEntry(
          cardId: cardId,
          fileName: name,
          etag: (raw['eTag'] ?? raw['id'] ?? 'onedrive_$cardId').toString(),
          sizeBytes: (raw['size'] as num?)?.toInt() ?? 0,
          lastModified: raw['lastModifiedDateTime'] != null
              ? DateTime.tryParse(raw['lastModifiedDateTime'].toString())
              : null,
        ),
      );
    }
    return entries;
  }

  @override
  Future<String> uploadCard({
    required String cardId,
    required Uint8List zipBytes,
  }) async {
    final safeId = FamilyCloudProvider.validateCardId(cardId);
    final res = await _client
        .put(
          _graphBaseUri.resolve('items/$folderId:/$safeId.ytscard:/content'),
          headers: _headers({'Content-Type': 'application/zip'}),
          body: zipBytes,
        )
        .timeout(timeout);
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw HttpExceptionWithStatus(
        res.statusCode,
        'OneDrive upload failed ($safeId: ${res.statusCode})',
      );
    }
    final decoded = jsonDecode(res.body) as Map<String, dynamic>;
    return (decoded['eTag'] ?? decoded['id'] ?? 'onedrive_${zipBytes.length}')
        .toString();
  }

  @override
  Future<Uint8List> downloadCard(String cardId) async {
    final safeId = FamilyCloudProvider.validateCardId(cardId);
    final res = await _client
        .get(
          _graphBaseUri.resolve('items/$folderId:/$safeId.ytscard:/content'),
          headers: _headers(),
        )
        .timeout(timeout);
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw HttpExceptionWithStatus(
        res.statusCode,
        'OneDrive download failed ($safeId: ${res.statusCode})',
      );
    }
    return res.bodyBytes;
  }

  @override
  Future<void> deleteCard(String cardId) async {
    final safeId = FamilyCloudProvider.validateCardId(cardId);
    final res = await _client
        .delete(
          _graphBaseUri.resolve('items/$folderId:/$safeId.ytscard:'),
          headers: _headers(),
        )
        .timeout(timeout);
    if (res.statusCode != 404 && (res.statusCode < 200 || res.statusCode >= 300)) {
      throw HttpExceptionWithStatus(
        res.statusCode,
        'OneDrive delete failed (${res.statusCode})',
      );
    }
  }

  @override
  Future<void> uploadRoster(List<FamilyKidRosterEntry> kids) async {
    final payload = jsonEncode({
      'schemaVersion': 1,
      'updatedAt': DateTime.now().toIso8601String(),
      'kids': kids.map((k) => k.toJson()).toList(),
    });
    await _client
        .put(
          _graphBaseUri.resolve('items/$folderId:/$_rosterFileName:/content'),
          headers: _headers({'Content-Type': 'application/json; charset=utf-8'}),
          body: payload,
        )
        .timeout(timeout);
  }

  @override
  Future<List<FamilyKidRosterEntry>> downloadRoster() async {
    final res = await _client
        .get(
          _graphBaseUri.resolve('items/$folderId:/$_rosterFileName:/content'),
          headers: _headers(),
        )
        .timeout(timeout);
    if (res.statusCode == 404 || res.statusCode < 200 || res.statusCode >= 300) {
      return const [];
    }
    try {
      final decoded = jsonDecode(res.body);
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

  void dispose() {
    if (_ownsClient) _client.close();
  }
}

/// On-device Apple iCloud Drive / Ubiquity container directory adapter.
/// Writes `.ytscard` bundles directly into the synced iCloud Drive folder with
/// zero middleman servers.
class ICloudDriveFamilyCloudProvider
    implements ChildFolderCapableCloudProvider {
  ICloudDriveFamilyCloudProvider({
    required this.rootDirectory,
    this.accountEmailHint = '',
  });

  final Directory rootDirectory;
  final String accountEmailHint;

  static const String _rosterFileName = 'family_roster.json';

  @override
  Future<ChildCloudFolderLink> createOrLinkChildFolder({
    required String profileId,
    required String childName,
    String accountEmailHint = '',
  }) async {
    final folderName = ChildCloudFolderLink.defaultFolderNameForChild(childName);
    final childDir = Directory(p.join(rootDirectory.path, folderName));
    await childDir.create(recursive: true);
    return ChildCloudFolderLink(
      profileId: profileId,
      childName: childName,
      provider: FamilyCloudProviderType.iCloudDrive,
      folderId: folderName,
      folderName: folderName,
      folderShareUrl: 'https://www.icloud.com/iclouddrive/${Uri.encodeComponent(folderName)}',
      accountEmailHint:
          accountEmailHint.isNotEmpty ? accountEmailHint : this.accountEmailHint,
      connectedAt: DateTime.now().toUtc(),
    );
  }

  @override
  Future<bool> testConnection() async {
    try {
      await rootDirectory.create(recursive: true);
      return await rootDirectory.exists();
    } catch (_) {
      return false;
    }
  }

  @override
  Future<List<RemoteCardEntry>> listCards() async {
    if (!await rootDirectory.exists()) return const [];
    final entries = <RemoteCardEntry>[];
    await for (final entity in rootDirectory.list(followLinks: false)) {
      if (entity is! File) continue;
      final name = p.basename(entity.path);
      if (!name.toLowerCase().endsWith('.ytscard')) continue;
      final cardId = name.substring(0, name.length - '.ytscard'.length);
      if (!RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(cardId)) continue;
      final stat = await entity.stat();
      entries.add(
        RemoteCardEntry(
          cardId: cardId,
          fileName: name,
          etag: 'icloud_${stat.modified.microsecondsSinceEpoch}_${stat.size}',
          sizeBytes: stat.size,
          lastModified: stat.modified,
        ),
      );
    }
    return entries;
  }

  @override
  Future<String> uploadCard({
    required String cardId,
    required Uint8List zipBytes,
  }) async {
    final safeId = FamilyCloudProvider.validateCardId(cardId);
    await rootDirectory.create(recursive: true);
    final file = File(p.join(rootDirectory.path, '$safeId.ytscard'));
    await file.writeAsBytes(zipBytes, flush: true);
    final stat = await file.stat();
    return 'icloud_${stat.modified.microsecondsSinceEpoch}_${stat.size}';
  }

  @override
  Future<Uint8List> downloadCard(String cardId) async {
    final safeId = FamilyCloudProvider.validateCardId(cardId);
    final file = File(p.join(rootDirectory.path, '$safeId.ytscard'));
    if (!await file.exists()) {
      throw FileSystemException('iCloud card not found', file.path);
    }
    return await file.readAsBytes();
  }

  @override
  Future<void> deleteCard(String cardId) async {
    final safeId = FamilyCloudProvider.validateCardId(cardId);
    final file = File(p.join(rootDirectory.path, '$safeId.ytscard'));
    if (await file.exists()) {
      await file.delete();
    }
  }

  @override
  Future<void> uploadRoster(List<FamilyKidRosterEntry> kids) async {
    await rootDirectory.create(recursive: true);
    final file = File(p.join(rootDirectory.path, _rosterFileName));
    await file.writeAsString(
      jsonEncode({
        'schemaVersion': 1,
        'updatedAt': DateTime.now().toIso8601String(),
        'kids': kids.map((k) => k.toJson()).toList(),
      }),
      flush: true,
    );
  }

  @override
  Future<List<FamilyKidRosterEntry>> downloadRoster() async {
    final file = File(p.join(rootDirectory.path, _rosterFileName));
    if (!await file.exists()) return const [];
    try {
      final decoded = jsonDecode(await file.readAsString());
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
}

/// Multi-folder in-memory cloud provider for deterministic tests covering
/// per-child folders (`YourTinySyllabus - [ChildName]`) across Google Drive,
/// iCloud Drive, and OneDrive without any server middleman.
class InMemoryMultiFolderCloudProvider
    implements ChildFolderCapableCloudProvider {
  InMemoryMultiFolderCloudProvider({
    this.providerType = FamilyCloudProviderType.googleDrive,
    String? activeFolderId,
    Map<String, InMemoryFamilyCloudProvider>? sharedRegistry,
  })  : _folders = sharedRegistry ?? <String, InMemoryFamilyCloudProvider>{},
        _activeFolderId = activeFolderId ?? 'root';

  final FamilyCloudProviderType providerType;
  final Map<String, InMemoryFamilyCloudProvider> _folders;
  final String _activeFolderId;

  InMemoryFamilyCloudProvider folderStore(String folderId) =>
      _folders.putIfAbsent(folderId, () => InMemoryFamilyCloudProvider());

  InMemoryMultiFolderCloudProvider scopedToFolder(String folderId) =>
      InMemoryMultiFolderCloudProvider(
        providerType: providerType,
        activeFolderId: folderId,
        sharedRegistry: _folders,
      );

  @override
  Future<ChildCloudFolderLink> createOrLinkChildFolder({
    required String profileId,
    required String childName,
    String accountEmailHint = '',
  }) async {
    final folderName = ChildCloudFolderLink.defaultFolderNameForChild(childName);
    final folderId = 'folder_${profileId}_${providerType.name}';
    folderStore(folderId);
    final shareUrl = switch (providerType) {
      FamilyCloudProviderType.googleDrive =>
        'https://drive.google.com/drive/folders/$folderId',
      FamilyCloudProviderType.iCloudDrive =>
        'https://www.icloud.com/iclouddrive/$folderId',
      FamilyCloudProviderType.oneDrive =>
        'https://onedrive.live.com/?id=$folderId',
      FamilyCloudProviderType.webDav =>
        'https://cloud.example.com/dav/$folderId/',
    };
    return ChildCloudFolderLink(
      profileId: profileId,
      childName: childName,
      provider: providerType,
      folderId: folderId,
      folderName: folderName,
      folderShareUrl: shareUrl,
      accountEmailHint: accountEmailHint,
      connectedAt: DateTime.now().toUtc(),
    );
  }

  @override
  Future<bool> testConnection() => folderStore(_activeFolderId).testConnection();

  @override
  Future<List<RemoteCardEntry>> listCards() =>
      folderStore(_activeFolderId).listCards();

  @override
  Future<String> uploadCard({
    required String cardId,
    required Uint8List zipBytes,
  }) =>
      folderStore(_activeFolderId).uploadCard(cardId: cardId, zipBytes: zipBytes);

  @override
  Future<Uint8List> downloadCard(String cardId) =>
      folderStore(_activeFolderId).downloadCard(cardId);

  @override
  Future<void> deleteCard(String cardId) =>
      folderStore(_activeFolderId).deleteCard(cardId);

  @override
  Future<void> uploadRoster(List<FamilyKidRosterEntry> kids) =>
      folderStore(_activeFolderId).uploadRoster(kids);

  @override
  Future<List<FamilyKidRosterEntry>> downloadRoster() =>
      folderStore(_activeFolderId).downloadRoster();
}

/// Instantiates the matching [FamilyCloudProvider] from [FamilyCloudConfig]
/// and an optional per-child [ChildCloudFolderLink].
class FamilyCloudProviderFactory {
  static FamilyCloudProvider create(
    FamilyCloudConfig config, {
    ChildCloudFolderLink? childFolder,
    Directory? iCloudFallbackDir,
  }) {
    final providerType = childFolder?.provider ?? config.providerType;
    switch (providerType) {
      case FamilyCloudProviderType.googleDrive:
        if (config.endpointUrl.trim().isNotEmpty &&
            !config.endpointUrl.contains('drive.google.com') &&
            childFolder == null) {
          return WebDavFamilyCloudProvider(config: config);
        }
        return GoogleDriveFamilyCloudProvider(
          bearerToken: config.bearerToken,
          folderId: childFolder?.folderId ?? '',
          accountEmailHint: config.accountEmailHint,
        );
      case FamilyCloudProviderType.oneDrive:
        return OneDriveFamilyCloudProvider(
          bearerToken: config.bearerToken,
          folderId: childFolder?.folderId ?? '',
          accountEmailHint: config.accountEmailHint,
        );
      case FamilyCloudProviderType.iCloudDrive:
        final folderPath = childFolder?.folderId.isNotEmpty == true
            ? childFolder!.folderId
            : config.endpointUrl;
        final dir = folderPath.isNotEmpty &&
                !folderPath.startsWith('http://') &&
                !folderPath.startsWith('https://')
            ? Directory(folderPath)
            : (iCloudFallbackDir ??
                Directory(p.join(Directory.systemTemp.path, 'yts_icloud_drive')));
        return ICloudDriveFamilyCloudProvider(
          rootDirectory: dir,
          accountEmailHint: config.accountEmailHint,
        );
      case FamilyCloudProviderType.webDav:
        return WebDavFamilyCloudProvider(
          config: childFolder != null && childFolder.folderShareUrl.isNotEmpty
              ? config.copyWith(endpointUrl: childFolder.folderShareUrl)
              : config,
        );
    }
  }
}
