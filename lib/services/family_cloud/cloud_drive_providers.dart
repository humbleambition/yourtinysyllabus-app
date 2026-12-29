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

/// Extended capability for OAuth-connected cloud drive providers that support
/// auto-provisioning a family root + child subfolders, email-based invite-only
/// sharing, and auto-discovery of child folders shared with an invited account.
abstract class FamilyDriveProvisioningAndSharingProvider
    implements ChildFolderCapableCloudProvider {
  Future<ProvisionedFamilyFolders> provisionFamilyFolders({
    required String familyName,
    required List<FamilyKidRosterEntry> kids,
    String accountEmailHint = '',
    String? existingRootFolderId,
  });

  Future<FolderEmailShareResult> shareChildFolderWithEmail({
    required ChildCloudFolderLink folder,
    required String email,
    bool sendNotificationEmail = true,
  });

  Future<List<ChildCloudFolderLink>> discoverSharedChildFolders({
    String accountEmailHint = '',
  });
}

/// Google Drive REST v3 adapter using the user's own OAuth bearer token.
///
/// Zero company servers, zero third-party OAuth tracking SDKs: communicates
/// strictly between the family's device and `googleapis.com`.
class GoogleDriveFamilyCloudProvider
    implements
        FamilyDriveProvisioningAndSharingProvider,
        TransitionTimerCloudProvider {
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

  static String _escapeDriveQueryValue(String value) =>
      value.replaceAll('\\', '\\\\').replaceAll("'", "\\'");

  static String _slugProfileId(String childName, String folderId) {
    final slug = childName
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9]+'), '_')
        .replaceAll(RegExp(r'^_+|_+$'), '');
    if (slug.isNotEmpty) return 'shared_$slug';
    final cleanId = folderId.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '');
    return cleanId.isNotEmpty ? 'shared_$cleanId' : 'shared_child';
  }

  Future<({String id, String name, String webViewLink})?> _findFolderByName(
    String name, {
    String? parentId,
  }) async {
    final escaped = _escapeDriveQueryValue(name);
    final parentClause = parentId != null && parentId.isNotEmpty
        ? " and '${_escapeDriveQueryValue(parentId)}' in parents"
        : '';
    final query = Uri.encodeQueryComponent(
      "name = '$escaped' and mimeType = 'application/vnd.google-apps.folder'$parentClause and trashed = false",
    );
    final res = await _client
        .get(
          _apiBaseUri.resolve('files?q=$query&fields=files(id,name,webViewLink)'),
          headers: _headers(),
        )
        .timeout(timeout);
    if (res.statusCode < 200 || res.statusCode >= 300) return null;
    final decoded = jsonDecode(res.body) as Map<String, dynamic>;
    final files = (decoded['files'] as List?) ?? const [];
    if (files.isEmpty) return null;
    final first = files.first as Map<String, dynamic>;
    final id = (first['id'] ?? '').toString();
    if (id.isEmpty) return null;
    final foundName = (first['name'] ?? name).toString();
    final webViewLink = (first['webViewLink'] ??
            'https://drive.google.com/drive/folders/$id')
        .toString();
    return (id: id, name: foundName, webViewLink: webViewLink);
  }

  Future<({String id, String name, String webViewLink})> _ensureFolder(
    String folderName, {
    String? parentId,
  }) async {
    final existing = await _findFolderByName(folderName, parentId: parentId);
    if (existing != null) return existing;

    final res = await _client
        .post(
          _apiBaseUri.resolve('files?fields=id,name,webViewLink'),
          headers: _headers({'Content-Type': 'application/json; charset=utf-8'}),
          body: jsonEncode({
            'name': folderName,
            'mimeType': 'application/vnd.google-apps.folder',
            if (parentId != null && parentId.isNotEmpty) 'parents': [parentId],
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
    return (
      id: newId,
      name: (decoded['name'] ?? folderName).toString(),
      webViewLink: shareUrl,
    );
  }

  @override
  Future<ChildCloudFolderLink> createOrLinkChildFolder({
    required String profileId,
    required String childName,
    String accountEmailHint = '',
  }) async {
    final folderName = ChildCloudFolderLink.defaultFolderNameForChild(childName);
    final created = await _ensureFolder(
      folderName,
      parentId: folderId.isNotEmpty ? folderId : null,
    );
    return ChildCloudFolderLink(
      profileId: profileId,
      childName: childName,
      provider: FamilyCloudProviderType.googleDrive,
      folderId: created.id,
      folderName: created.name,
      folderShareUrl: created.webViewLink,
      accountEmailHint:
          accountEmailHint.isNotEmpty ? accountEmailHint : this.accountEmailHint,
      connectedAt: DateTime.now().toUtc(),
    );
  }

  @override
  Future<ProvisionedFamilyFolders> provisionFamilyFolders({
    required String familyName,
    required List<FamilyKidRosterEntry> kids,
    String accountEmailHint = '',
    String? existingRootFolderId,
  }) async {
    final rootName = ChildCloudFolderLink.defaultRootFolderName(familyName);
    ({String id, String name, String webViewLink}) root;
    if (existingRootFolderId != null && existingRootFolderId.trim().isNotEmpty) {
      final checkRes = await _client
          .get(
            _apiBaseUri.resolve(
              'files/${existingRootFolderId.trim()}?fields=id,name,webViewLink,trashed',
            ),
            headers: _headers(),
          )
          .timeout(timeout);
      if (checkRes.statusCode >= 200 && checkRes.statusCode < 300) {
        final decoded = jsonDecode(checkRes.body) as Map<String, dynamic>;
        if (decoded['trashed'] != true &&
            (decoded['id'] ?? '').toString().isNotEmpty) {
          final id = decoded['id'].toString();
          root = (
            id: id,
            name: (decoded['name'] ?? rootName).toString(),
            webViewLink: (decoded['webViewLink'] ??
                    'https://drive.google.com/drive/folders/$id')
                .toString(),
          );
        } else {
          root = await _ensureFolder(rootName);
        }
      } else {
        root = await _ensureFolder(rootName);
      }
    } else {
      root = await _ensureFolder(rootName);
    }

    final childFolders = <String, ChildCloudFolderLink>{};
    for (final kid in kids) {
      final childFolderName =
          ChildCloudFolderLink.defaultFolderNameForChild(kid.name);
      final sub = await _ensureFolder(childFolderName, parentId: root.id);
      childFolders[kid.id] = ChildCloudFolderLink(
        profileId: kid.id,
        childName: kid.name,
        provider: FamilyCloudProviderType.googleDrive,
        folderId: sub.id,
        folderName: sub.name,
        folderShareUrl: sub.webViewLink,
        accountEmailHint: accountEmailHint.isNotEmpty
            ? accountEmailHint
            : this.accountEmailHint,
        connectedAt: DateTime.now().toUtc(),
      );
    }

    return ProvisionedFamilyFolders(
      rootFolderId: root.id,
      rootFolderName: root.name,
      rootFolderShareUrl: root.webViewLink,
      childFolders: childFolders,
    );
  }

  @override
  Future<FolderEmailShareResult> shareChildFolderWithEmail({
    required ChildCloudFolderLink folder,
    required String email,
    bool sendNotificationEmail = true,
  }) async {
    final normalizedEmail =
        ChildCloudFolderLink.validateCollaboratorEmail(email);
    if (folder.folderId.trim().isEmpty) {
      throw const FormatException('Child folder is missing a Google Drive ID.');
    }
    final uri = _apiBaseUri.resolve(
      'files/${folder.folderId}/permissions?sendNotificationEmail=$sendNotificationEmail&fields=id,emailAddress,role,type',
    );
    final res = await _client
        .post(
          uri,
          headers: _headers({'Content-Type': 'application/json; charset=utf-8'}),
          body: jsonEncode({
            // Strictly invite-only collaborator access — never type: "anyone".
            'type': 'user',
            'role': 'writer',
            'emailAddress': normalizedEmail,
          }),
        )
        .timeout(timeout);
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw HttpExceptionWithStatus(
        res.statusCode,
        'Could not share "${folder.folderName}" with $normalizedEmail (${res.statusCode}). You can still copy or send the fallback invite link.',
      );
    }
    final decoded = jsonDecode(res.body) as Map<String, dynamic>;
    final updatedFolder = folder.withSharedEmail(normalizedEmail);
    return FolderEmailShareResult(
      email: normalizedEmail,
      updatedFolder: updatedFolder,
      sharedViaApi: true,
      permissionId: (decoded['id'] ?? '').toString(),
      fallbackShareMessage: updatedFolder.buildShareMessage(),
      note:
          'Invited $normalizedEmail as an invite-only collaborator on "${folder.folderName}".',
    );
  }

  @override
  Future<List<ChildCloudFolderLink>> discoverSharedChildFolders({
    String accountEmailHint = '',
  }) async {
    final query = Uri.encodeQueryComponent(
      "sharedWithMe = true and mimeType = 'application/vnd.google-apps.folder' and trashed = false",
    );
    final uri = _apiBaseUri.resolve(
      'files?q=$query&fields=files(id,name,webViewLink)',
    );
    final res = await _client.get(uri, headers: _headers()).timeout(timeout);
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw HttpExceptionWithStatus(
        res.statusCode,
        'Could not search shared Google Drive folders (${res.statusCode}).',
      );
    }
    final decoded = jsonDecode(res.body) as Map<String, dynamic>;
    final files = (decoded['files'] as List?) ?? const [];
    final discovered = <ChildCloudFolderLink>[];
    for (final raw in files.whereType<Map<String, dynamic>>()) {
      final id = (raw['id'] ?? '').toString().trim();
      final name = (raw['name'] ?? '').toString().trim();
      if (id.isEmpty || name.isEmpty) continue;
      final childName = ChildCloudFolderLink.parseChildNameFromFolderName(name);
      if (childName == null) continue;
      final shareUrl = (raw['webViewLink'] ??
              'https://drive.google.com/drive/folders/$id')
          .toString();
      try {
        ChildCloudFolderLink.validateInviteOnlyFolderUrl(
          shareUrl,
          FamilyCloudProviderType.googleDrive,
        );
      } catch (_) {
        continue;
      }
      discovered.add(
        ChildCloudFolderLink(
          profileId: _slugProfileId(childName, id),
          childName: childName,
          provider: FamilyCloudProviderType.googleDrive,
          folderId: id,
          folderName: name,
          folderShareUrl: shareUrl,
          accountEmailHint: accountEmailHint.isNotEmpty
              ? accountEmailHint
              : this.accountEmailHint,
          connectedAt: DateTime.now().toUtc(),
          isSharedWithMe: true,
        ),
      );
    }
    return discovered;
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
    if (folderId.isEmpty) return null;
    final safeName = fileName.replaceAll("'", r"\'");
    final query = Uri.encodeQueryComponent(
      "name = '$safeName' and '$folderId' in parents and mimeType != 'application/vnd.google-apps.folder' and trashed = false",
    );
    final uri = _apiBaseUri.resolve(
      'files?q=$query&orderBy=modifiedTime%20desc&fields=files(id,md5Checksum,modifiedTime)',
    );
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

  @override
  Future<void> uploadTimerState(RemoteTransitionTimerPayload payload) async {
    if (folderId.isEmpty) return;
    final bytes = utf8.encode(jsonEncode(payload.toJson()));
    await _uploadMultipartFile(
      fileName: RemoteTransitionTimerPayload.fileName,
      mimeType: 'application/json',
      bytes: bytes,
    );
  }

  @override
  Future<RemoteTransitionTimerPayload?> downloadTimerState() async {
    if (folderId.isEmpty) return null;
    final fileId = await _findFileId(RemoteTransitionTimerPayload.fileName);
    if (fileId == null) return null;
    final res = await _client
        .get(_apiBaseUri.resolve('files/$fileId?alt=media'), headers: _headers())
        .timeout(timeout);
    if (res.statusCode < 200 || res.statusCode >= 300) return null;
    try {
      return RemoteTransitionTimerPayload.tryFromJson(jsonDecode(res.body));
    } catch (_) {
      return null;
    }
  }

  void dispose() {
    if (_ownsClient) _client.close();
  }
}

/// Microsoft OneDrive Graph REST adapter using the user's own OneDrive token.
class OneDriveFamilyCloudProvider
    implements ChildFolderCapableCloudProvider, TransitionTimerCloudProvider {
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

  @override
  Future<void> uploadTimerState(RemoteTransitionTimerPayload payload) async {
    final res = await _client
        .put(
          _graphBaseUri.resolve(
            'items/$folderId:/${RemoteTransitionTimerPayload.fileName}:/content',
          ),
          headers: _headers({'Content-Type': 'application/json; charset=utf-8'}),
          body: jsonEncode(payload.toJson()),
        )
        .timeout(timeout);
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw HttpExceptionWithStatus(
        res.statusCode,
        'OneDrive timer state upload failed (${res.statusCode})',
      );
    }
  }

  @override
  Future<RemoteTransitionTimerPayload?> downloadTimerState() async {
    final res = await _client
        .get(
          _graphBaseUri.resolve(
            'items/$folderId:/${RemoteTransitionTimerPayload.fileName}:/content',
          ),
          headers: _headers(),
        )
        .timeout(timeout);
    if (res.statusCode == 404 || res.statusCode < 200 || res.statusCode >= 300) {
      return null;
    }
    try {
      return RemoteTransitionTimerPayload.tryFromJson(jsonDecode(res.body));
    } catch (_) {
      return null;
    }
  }

  void dispose() {
    if (_ownsClient) _client.close();
  }
}

/// On-device Apple iCloud Drive / Ubiquity container directory adapter.
/// Writes `.ytscard` bundles directly into the synced iCloud Drive folder with
/// zero middleman servers.
class ICloudDriveFamilyCloudProvider
    implements ChildFolderCapableCloudProvider, TransitionTimerCloudProvider {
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

  @override
  Future<void> uploadTimerState(RemoteTransitionTimerPayload payload) async {
    await rootDirectory.create(recursive: true);
    final file = File(
      p.join(rootDirectory.path, RemoteTransitionTimerPayload.fileName),
    );
    await file.writeAsString(jsonEncode(payload.toJson()), flush: true);
  }

  @override
  Future<RemoteTransitionTimerPayload?> downloadTimerState() async {
    final file = File(
      p.join(rootDirectory.path, RemoteTransitionTimerPayload.fileName),
    );
    if (!await file.exists()) return null;
    try {
      return RemoteTransitionTimerPayload.tryFromJson(
        jsonDecode(await file.readAsString()),
      );
    } catch (_) {
      return null;
    }
  }
}

/// Multi-folder in-memory cloud provider for deterministic tests covering
/// per-child folders (`YourTinySyllabus - [ChildName]`), auto-provisioning,
/// email collaborator sharing, and shared-folder discovery across Google Drive,
/// iCloud Drive, and OneDrive without any server middleman.
class InMemoryMultiFolderCloudProvider
    implements
        FamilyDriveProvisioningAndSharingProvider,
        TransitionTimerCloudProvider {
  InMemoryMultiFolderCloudProvider({
    this.providerType = FamilyCloudProviderType.googleDrive,
    String? activeFolderId,
    Map<String, InMemoryFamilyCloudProvider>? sharedRegistry,
    Map<String, ChildCloudFolderLink>? folderMetadataRegistry,
    Map<String, Set<String>>? sharedPermissionsByEmail,
  })  : _folders = sharedRegistry ?? <String, InMemoryFamilyCloudProvider>{},
        _folderMeta =
            folderMetadataRegistry ?? <String, ChildCloudFolderLink>{},
        _sharedByEmail = sharedPermissionsByEmail ?? <String, Set<String>>{},
        _activeFolderId = activeFolderId ?? 'root';

  final FamilyCloudProviderType providerType;
  final Map<String, InMemoryFamilyCloudProvider> _folders;
  final Map<String, ChildCloudFolderLink> _folderMeta;
  final Map<String, Set<String>> _sharedByEmail;
  final String _activeFolderId;

  InMemoryFamilyCloudProvider folderStore(String folderId) =>
      _folders.putIfAbsent(folderId, () => InMemoryFamilyCloudProvider());

  InMemoryMultiFolderCloudProvider scopedToFolder(String folderId) =>
      InMemoryMultiFolderCloudProvider(
        providerType: providerType,
        activeFolderId: folderId,
        sharedRegistry: _folders,
        folderMetadataRegistry: _folderMeta,
        sharedPermissionsByEmail: _sharedByEmail,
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
    final link = ChildCloudFolderLink(
      profileId: profileId,
      childName: childName,
      provider: providerType,
      folderId: folderId,
      folderName: folderName,
      folderShareUrl: shareUrl,
      accountEmailHint: accountEmailHint,
      connectedAt: DateTime.now().toUtc(),
    );
    _folderMeta[folderId] = link;
    return link;
  }

  @override
  Future<ProvisionedFamilyFolders> provisionFamilyFolders({
    required String familyName,
    required List<FamilyKidRosterEntry> kids,
    String accountEmailHint = '',
    String? existingRootFolderId,
  }) async {
    final rootName = ChildCloudFolderLink.defaultRootFolderName(familyName);
    final rootId = (existingRootFolderId != null &&
            existingRootFolderId.trim().isNotEmpty)
        ? existingRootFolderId.trim()
        : 'root_${providerType.name}';
    folderStore(rootId);
    final rootShareUrl = switch (providerType) {
      FamilyCloudProviderType.googleDrive =>
        'https://drive.google.com/drive/folders/$rootId',
      FamilyCloudProviderType.iCloudDrive =>
        'https://www.icloud.com/iclouddrive/$rootId',
      FamilyCloudProviderType.oneDrive =>
        'https://onedrive.live.com/?id=$rootId',
      FamilyCloudProviderType.webDav =>
        'https://cloud.example.com/dav/$rootId/',
    };

    final childFolders = <String, ChildCloudFolderLink>{};
    for (final kid in kids) {
      childFolders[kid.id] = await createOrLinkChildFolder(
        profileId: kid.id,
        childName: kid.name,
        accountEmailHint: accountEmailHint,
      );
    }

    return ProvisionedFamilyFolders(
      rootFolderId: rootId,
      rootFolderName: rootName,
      rootFolderShareUrl: rootShareUrl,
      childFolders: childFolders,
    );
  }

  @override
  Future<FolderEmailShareResult> shareChildFolderWithEmail({
    required ChildCloudFolderLink folder,
    required String email,
    bool sendNotificationEmail = true,
  }) async {
    final normalizedEmail =
        ChildCloudFolderLink.validateCollaboratorEmail(email);
    final updated = folder.withSharedEmail(normalizedEmail);
    _folderMeta[folder.folderId] = updated;
    _sharedByEmail
        .putIfAbsent(normalizedEmail, () => <String>{})
        .add(folder.folderId);
    return FolderEmailShareResult(
      email: normalizedEmail,
      updatedFolder: updated,
      sharedViaApi: true,
      permissionId: 'perm_${folder.folderId}_$normalizedEmail',
      fallbackShareMessage: updated.buildShareMessage(),
      note:
          'Invited $normalizedEmail as an invite-only collaborator on "${folder.folderName}".',
    );
  }

  @override
  Future<List<ChildCloudFolderLink>> discoverSharedChildFolders({
    String accountEmailHint = '',
  }) async {
    final normalized = accountEmailHint.trim().toLowerCase();
    final ids = normalized.isNotEmpty
        ? (_sharedByEmail[normalized] ?? const <String>{})
        : _sharedByEmail.values.expand((s) => s).toSet();
    return [
      for (final id in ids)
        if (_folderMeta[id] != null)
          _folderMeta[id]!.copyWith(
            accountEmailHint: normalized,
            isSharedWithMe: true,
          ),
    ];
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

  @override
  Future<void> uploadTimerState(RemoteTransitionTimerPayload payload) =>
      folderStore(_activeFolderId).uploadTimerState(payload);

  @override
  Future<RemoteTransitionTimerPayload?> downloadTimerState() =>
      folderStore(_activeFolderId).downloadTimerState();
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
          folderId: childFolder?.folderId ?? config.rootFolderId,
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
