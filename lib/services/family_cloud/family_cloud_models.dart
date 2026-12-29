import 'dart:convert';
import 'dart:io';

import '../../models/transition_timer_models.dart';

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

/// Supported private family cloud drive providers (zero company middleman).
enum FamilyCloudProviderType {
  googleDrive('Google Drive'),
  iCloudDrive('iCloud Drive'),
  oneDrive('OneDrive'),
  webDav('Private WebDAV');

  const FamilyCloudProviderType(this.displayName);
  final String displayName;
}

/// Access policy for child cloud folders: always invite-only collaborator
/// access (never unauthenticated public-write links).
enum CloudFolderAccessMode {
  inviteOnlyCollaborators,
}

/// Parent setting: how newly pulled family cards enter the child's feed.
enum FamilyCardDeliveryTiming {
  sameDayInterspersed,
  newFamilyBatch,
  manualParentStudioOnly,
}

/// Parent setting: what happens after a family card is played.
enum FamilyCardRepeatBehavior {
  playOnceThenArchive,
  keepInRotation,
}

/// Parent-configurable playback cadence and safety settings for family cards.
class FamilyPlaybackSettings {
  const FamilyPlaybackSettings({
    this.deliveryTiming = FamilyCardDeliveryTiming.sameDayInterspersed,
    this.repeatBehavior = FamilyCardRepeatBehavior.keepInRotation,
    this.autoApproveFamilyUploads = true,
  });

  final FamilyCardDeliveryTiming deliveryTiming;
  final FamilyCardRepeatBehavior repeatBehavior;
  final bool autoApproveFamilyUploads;

  FamilyPlaybackSettings copyWith({
    FamilyCardDeliveryTiming? deliveryTiming,
    FamilyCardRepeatBehavior? repeatBehavior,
    bool? autoApproveFamilyUploads,
  }) {
    return FamilyPlaybackSettings(
      deliveryTiming: deliveryTiming ?? this.deliveryTiming,
      repeatBehavior: repeatBehavior ?? this.repeatBehavior,
      autoApproveFamilyUploads:
          autoApproveFamilyUploads ?? this.autoApproveFamilyUploads,
    );
  }

  Map<String, dynamic> toJson() => {
        'deliveryTiming': deliveryTiming.name,
        'repeatBehavior': repeatBehavior.name,
        'autoApproveFamilyUploads': autoApproveFamilyUploads,
      };

  factory FamilyPlaybackSettings.fromJson(Map<String, dynamic> json) {
    final rawTiming = json['deliveryTiming']?.toString();
    final rawRepeat = json['repeatBehavior']?.toString();
    return FamilyPlaybackSettings(
      deliveryTiming: FamilyCardDeliveryTiming.values.firstWhere(
        (e) => e.name == rawTiming,
        orElse: () => FamilyCardDeliveryTiming.sameDayInterspersed,
      ),
      repeatBehavior: FamilyCardRepeatBehavior.values.firstWhere(
        (e) => e.name == rawRepeat,
        orElse: () => FamilyCardRepeatBehavior.keepInRotation,
      ),
      autoApproveFamilyUploads:
          (json['autoApproveFamilyUploads'] as bool?) ?? true,
    );
  }
}

/// Dedicated invite-only cloud folder linked to a single child profile
/// (e.g. `YourTinySyllabus - Leo`).
class ChildCloudFolderLink {
  const ChildCloudFolderLink({
    required this.profileId,
    required this.childName,
    required this.provider,
    required this.folderId,
    required this.folderName,
    required this.folderShareUrl,
    this.accessMode = CloudFolderAccessMode.inviteOnlyCollaborators,
    this.accountEmailHint = '',
    this.connectedAt,
    this.sharedWithEmails = const <String>[],
    this.isSharedWithMe = false,
  });

  final String profileId;
  final String childName;
  final FamilyCloudProviderType provider;
  final String folderId;
  final String folderName;
  final String folderShareUrl;
  final CloudFolderAccessMode accessMode;
  final String accountEmailHint;
  final DateTime? connectedAt;

  /// Explicitly invited collaborator emails granted access to this child folder.
  final List<String> sharedWithEmails;

  /// True when this folder was auto-discovered from another parent's share.
  final bool isSharedWithMe;

  static const String folderNamePrefix = 'YourTinySyllabus - ';

  static String defaultFolderNameForChild(String childName) {
    final clean = childName.trim();
    return '$folderNamePrefix${clean.isEmpty ? 'Child' : clean}';
  }

  static String defaultRootFolderName(String familyName) {
    final clean = familyName.trim();
    if (clean.isEmpty || clean.toLowerCase() == 'our family folder') {
      return 'YourTinySyllabus Family Sync';
    }
    if (clean.toLowerCase().startsWith('yourtinysyllabus')) {
      return clean;
    }
    return 'YourTinySyllabus - $clean';
  }

  /// Extracts `<Child>` from `YourTinySyllabus - <Child>`, or null if the
  /// folder name does not match the per-child naming pattern.
  static String? parseChildNameFromFolderName(String folderName) {
    final trimmed = folderName.trim();
    final lower = trimmed.toLowerCase();
    const prefixLower = 'yourtinysyllabus - ';
    if (!lower.startsWith(prefixLower)) return null;
    final child = trimmed.substring(prefixLower.length).trim();
    return child.isEmpty ? null : child;
  }

  /// Validates and normalizes an invited collaborator email address.
  static String validateCollaboratorEmail(String raw) {
    final normalized = raw.trim().toLowerCase();
    final valid = RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(normalized);
    if (!valid) {
      throw const FormatException(
        'Enter a valid collaborator email address (e.g. grandma@gmail.com).',
      );
    }
    return normalized;
  }

  static bool _hostMatchesDomain(String host, String domain) {
    final cleanHost = host.toLowerCase();
    final cleanDomain = domain.toLowerCase();
    return cleanHost == cleanDomain || cleanHost.endsWith('.$cleanDomain');
  }

  /// Validates that [url] uses HTTPS (or loopback/iCloud container for local
  /// tests) and does NOT contain unauthenticated public-write parameters.
  static Uri validateInviteOnlyFolderUrl(
    String url,
    FamilyCloudProviderType provider,
  ) {
    final trimmed = url.trim();
    final uri = Uri.tryParse(trimmed);
    if (uri == null || !uri.hasScheme) {
      throw const FormatException('Cloud folder link must be a valid URL');
    }

    final isLoopback = uri.scheme == 'http' &&
        (uri.host == '127.0.0.1' || uri.host == 'localhost');
    final isLocalICloudContainer =
        provider == FamilyCloudProviderType.iCloudDrive &&
            (uri.scheme == 'icloud' || uri.scheme == 'file');
    if (uri.scheme != 'https' && !isLoopback && !isLocalICloudContainer) {
      throw const FormatException(
        'Cloud folder link must use HTTPS for privacy and security',
      );
    }

    final lower = trimmed.toLowerCase();
    const forbiddenPublicWriteMarkers = [
      'public_write=1',
      'public_write=true',
      'anonymous=true',
      'anyone_can_edit=true',
      'anyone_can_edit=1',
      'edit=anyone',
      'usp=public_write',
    ];
    for (final marker in forbiddenPublicWriteMarkers) {
      if (lower.contains(marker)) {
        throw const FormatException(
          'Public-write links are blocked. Use invite-only collaborator permissions for family members.',
        );
      }
    }
    if (lower.contains('type=anyone') && lower.contains('role=writer')) {
      throw const FormatException(
        'Public-write links are blocked. Use invite-only collaborator permissions for family members.',
      );
    }

    if (!isLoopback && !isLocalICloudContainer) {
      final host = uri.host.toLowerCase();
      switch (provider) {
        case FamilyCloudProviderType.googleDrive:
          if (!_hostMatchesDomain(host, 'drive.google.com') &&
              !_hostMatchesDomain(host, 'docs.google.com')) {
            throw const FormatException(
              'Expected a Google Drive folder link (drive.google.com)',
            );
          }
          break;
        case FamilyCloudProviderType.iCloudDrive:
          if (!_hostMatchesDomain(host, 'icloud.com')) {
            throw const FormatException(
              'Expected an iCloud Drive shared folder link (icloud.com)',
            );
          }
          break;
        case FamilyCloudProviderType.oneDrive:
          if (!_hostMatchesDomain(host, 'onedrive.live.com') &&
              !_hostMatchesDomain(host, '1drv.ms') &&
              !_hostMatchesDomain(host, 'sharepoint.com')) {
            throw const FormatException(
              'Expected a OneDrive shared folder link (onedrive.live.com / 1drv.ms)',
            );
          }
          break;
        case FamilyCloudProviderType.webDav:
          break;
      }
    }

    return uri;
  }

  /// Generates the `yourtinysyllabus://invite?folder=...` deep link for this child.
  String buildDeepLink() {
    final params = <String, String>{
      'folder': folderShareUrl.trim(),
      'provider': provider.name,
      'child': childName,
      'childId': profileId,
      'folderId': folderId,
      'folderName': folderName,
    };
    return Uri(
      scheme: 'yourtinysyllabus',
      host: 'invite',
      queryParameters: params,
    ).toString();
  }

  /// Generates a ready-to-send WhatsApp/iMessage/email invite message containing
  /// both the child-specific cloud folder link and the app deep link.
  String buildShareMessage() {
    final deepLink = buildDeepLink();
    return 'Share photos & videos for $childName in Your Tiny Syllabus (${provider.displayName}, invite-only collaborator folder "$folderName"):\n'
        'Folder link: $folderShareUrl\n'
        'Open in app: $deepLink\n'
        'Note: Sign in with your invited ${provider.displayName} account when uploading.';
  }

  ChildCloudFolderLink copyWith({
    String? profileId,
    String? childName,
    FamilyCloudProviderType? provider,
    String? folderId,
    String? folderName,
    String? folderShareUrl,
    CloudFolderAccessMode? accessMode,
    String? accountEmailHint,
    DateTime? connectedAt,
    List<String>? sharedWithEmails,
    bool? isSharedWithMe,
  }) {
    return ChildCloudFolderLink(
      profileId: profileId ?? this.profileId,
      childName: childName ?? this.childName,
      provider: provider ?? this.provider,
      folderId: folderId ?? this.folderId,
      folderName: folderName ?? this.folderName,
      folderShareUrl: folderShareUrl ?? this.folderShareUrl,
      accessMode: accessMode ?? this.accessMode,
      accountEmailHint: accountEmailHint ?? this.accountEmailHint,
      connectedAt: connectedAt ?? this.connectedAt,
      sharedWithEmails: sharedWithEmails ?? this.sharedWithEmails,
      isSharedWithMe: isSharedWithMe ?? this.isSharedWithMe,
    );
  }

  ChildCloudFolderLink withSharedEmail(String email) {
    final clean = validateCollaboratorEmail(email);
    if (sharedWithEmails.contains(clean)) return this;
    return copyWith(sharedWithEmails: [...sharedWithEmails, clean]);
  }

  Map<String, dynamic> toJson() => {
        'profileId': profileId,
        'childName': childName,
        'provider': provider.name,
        'folderId': folderId,
        'folderName': folderName,
        'folderShareUrl': folderShareUrl,
        'accessMode': accessMode.name,
        'accountEmailHint': accountEmailHint,
        if (connectedAt != null) 'connectedAt': connectedAt!.toIso8601String(),
        if (sharedWithEmails.isNotEmpty) 'sharedWithEmails': sharedWithEmails,
        if (isSharedWithMe) 'isSharedWithMe': isSharedWithMe,
      };

  factory ChildCloudFolderLink.fromJson(Map<String, dynamic> json) {
    final rawProvider = json['provider']?.toString();
    final provider = FamilyCloudProviderType.values.firstWhere(
      (e) => e.name == rawProvider,
      orElse: () => FamilyCloudProviderType.googleDrive,
    );
    final childName = (json['childName'] ?? 'Child').toString();
    final rawEmails = (json['sharedWithEmails'] as List?) ?? const [];
    return ChildCloudFolderLink(
      profileId: (json['profileId'] ?? '').toString(),
      childName: childName,
      provider: provider,
      folderId: (json['folderId'] ?? '').toString(),
      folderName: (json['folderName'] ?? defaultFolderNameForChild(childName))
          .toString(),
      folderShareUrl: (json['folderShareUrl'] ?? '').toString(),
      accessMode: CloudFolderAccessMode.inviteOnlyCollaborators,
      accountEmailHint: (json['accountEmailHint'] ?? '').toString(),
      connectedAt: json['connectedAt'] != null
          ? DateTime.tryParse(json['connectedAt'].toString())
          : null,
      sharedWithEmails: rawEmails
          .map((e) => e.toString().trim().toLowerCase())
          .where((e) => e.isNotEmpty)
          .toSet()
          .toList(),
      isSharedWithMe: (json['isSharedWithMe'] as bool?) ?? false,
    );
  }
}

/// Parsed invite from `yourtinysyllabus://invite?folder=...` or a direct
/// invite-only Google Drive / iCloud Drive / OneDrive folder URL.
class ChildFolderInviteLink {
  const ChildFolderInviteLink({
    required this.folderUrl,
    required this.provider,
    this.childName = '',
    this.childId = '',
    this.folderId = '',
    this.folderName = '',
  });

  final String folderUrl;
  final FamilyCloudProviderType provider;
  final String childName;
  final String childId;
  final String folderId;
  final String folderName;

  static FamilyCloudProviderType inferProviderFromUrl(String url) {
    final uri = Uri.tryParse(url.trim());
    if (uri == null) return FamilyCloudProviderType.googleDrive;
    final host = uri.host.toLowerCase();
    if (ChildCloudFolderLink._hostMatchesDomain(host, 'drive.google.com') ||
        ChildCloudFolderLink._hostMatchesDomain(host, 'docs.google.com')) {
      return FamilyCloudProviderType.googleDrive;
    }
    if (ChildCloudFolderLink._hostMatchesDomain(host, 'icloud.com') ||
        uri.scheme == 'icloud') {
      return FamilyCloudProviderType.iCloudDrive;
    }
    if (ChildCloudFolderLink._hostMatchesDomain(host, 'onedrive.live.com') ||
        ChildCloudFolderLink._hostMatchesDomain(host, '1drv.ms') ||
        ChildCloudFolderLink._hostMatchesDomain(host, 'sharepoint.com')) {
      return FamilyCloudProviderType.oneDrive;
    }
    return FamilyCloudProviderType.webDav;
  }

  static String extractFolderIdFromUrl(
    String url,
    FamilyCloudProviderType provider,
  ) {
    final uri = Uri.tryParse(url.trim());
    if (uri == null) return '';
    if (provider == FamilyCloudProviderType.googleDrive) {
      final idx = uri.pathSegments.indexOf('folders');
      if (idx >= 0 && idx + 1 < uri.pathSegments.length) {
        return uri.pathSegments[idx + 1];
      }
      final idParam = uri.queryParameters['id'];
      if (idParam != null && idParam.isNotEmpty) return idParam;
    }
    if (uri.queryParameters['id'] != null &&
        uri.queryParameters['id']!.isNotEmpty) {
      return uri.queryParameters['id']!;
    }
    final nonEmpty = uri.pathSegments.where((s) => s.isNotEmpty).toList();
    return nonEmpty.isNotEmpty ? nonEmpty.last : uri.host;
  }

  static ChildFolderInviteLink parse(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) {
      throw const FormatException('Invite link is empty');
    }

    if (trimmed.startsWith('yourtinysyllabus://')) {
      final uri = Uri.tryParse(trimmed);
      if (uri == null || uri.scheme != 'yourtinysyllabus') {
        throw const FormatException('Invalid Your Tiny Syllabus invite link');
      }
      final folderUrl = (uri.queryParameters['folder'] ?? '').trim();
      if (folderUrl.isEmpty) {
        throw const FormatException('Invite link is missing folder parameter');
      }
      final rawProvider = uri.queryParameters['provider'];
      final provider = rawProvider != null
          ? FamilyCloudProviderType.values.firstWhere(
              (e) => e.name == rawProvider,
              orElse: () => inferProviderFromUrl(folderUrl),
            )
          : inferProviderFromUrl(folderUrl);

      ChildCloudFolderLink.validateInviteOnlyFolderUrl(folderUrl, provider);
      final childName = (uri.queryParameters['child'] ?? '').trim();
      final childId = (uri.queryParameters['childId'] ?? '').trim();
      final folderId = (uri.queryParameters['folderId'] ?? '').trim();
      final folderName = (uri.queryParameters['folderName'] ?? '').trim();

      return ChildFolderInviteLink(
        folderUrl: folderUrl,
        provider: provider,
        childName: childName,
        childId: childId.isNotEmpty ? childId : 'shared_child',
        folderId: folderId.isNotEmpty
            ? folderId
            : extractFolderIdFromUrl(folderUrl, provider),
        folderName: folderName.isNotEmpty
            ? folderName
            : (childName.isNotEmpty
                ? ChildCloudFolderLink.defaultFolderNameForChild(childName)
                : 'Shared Family Folder'),
      );
    }

    final provider = inferProviderFromUrl(trimmed);
    ChildCloudFolderLink.validateInviteOnlyFolderUrl(trimmed, provider);
    return ChildFolderInviteLink(
      folderUrl: trimmed,
      provider: provider,
      childId: 'shared_child',
      folderId: extractFolderIdFromUrl(trimmed, provider),
      folderName: 'Shared Family Folder',
    );
  }

  ChildCloudFolderLink toFolderLink({String accountEmailHint = ''}) {
    return ChildCloudFolderLink(
      profileId: childId.isNotEmpty ? childId : 'shared_child',
      childName: childName.isNotEmpty ? childName : 'Family Child',
      provider: provider,
      folderId: folderId,
      folderName: folderName.isNotEmpty ? folderName : 'Shared Family Folder',
      folderShareUrl: folderUrl,
      accountEmailHint: accountEmailHint,
      connectedAt: DateTime.now().toUtc(),
    );
  }
}

/// Result of auto-provisioning the family root folder and per-child subfolders.
class ProvisionedFamilyFolders {
  const ProvisionedFamilyFolders({
    required this.rootFolderId,
    required this.rootFolderName,
    required this.rootFolderShareUrl,
    required this.childFolders,
  });

  final String rootFolderId;
  final String rootFolderName;
  final String rootFolderShareUrl;
  final Map<String, ChildCloudFolderLink> childFolders;
}

/// Result of inviting a family collaborator by email to a child's cloud folder.
class FolderEmailShareResult {
  const FolderEmailShareResult({
    required this.email,
    required this.updatedFolder,
    required this.sharedViaApi,
    required this.fallbackShareMessage,
    this.permissionId = '',
    this.note = '',
  });

  final String email;
  final ChildCloudFolderLink updatedFolder;
  final bool sharedViaApi;
  final String fallbackShareMessage;
  final String permissionId;
  final String note;
}

/// Configuration for "Bring Your Own Family Cloud" (zero server middleman).
/// Supports Google Drive, iCloud Drive, OneDrive, and private WebDAV folders.
class FamilyCloudConfig {
  const FamilyCloudConfig({
    this.enabled = false,
    this.providerType = FamilyCloudProviderType.googleDrive,
    this.accountEmailHint = '',
    this.endpointUrl = '',
    this.username = '',
    this.password = '',
    this.bearerToken = '',
    this.oauthRefreshToken = '',
    this.oauthTokenExpiresAt,
    this.oauthScopes = const <String>[],
    this.rootFolderId = '',
    this.rootFolderName = '',
    this.rootFolderShareUrl = '',
    this.familyName = 'Our Family Folder',
    this.wifiOnly = true,
    this.childFolders = const <String, ChildCloudFolderLink>{},
  });

  final bool enabled;
  final FamilyCloudProviderType providerType;
  final String accountEmailHint;
  final String endpointUrl;
  final String username;
  final String password;
  final String bearerToken;
  final String oauthRefreshToken;
  final DateTime? oauthTokenExpiresAt;
  final List<String> oauthScopes;
  final String rootFolderId;
  final String rootFolderName;
  final String rootFolderShareUrl;
  final String familyName;
  final bool wifiOnly;

  /// Per-child linked cloud folders keyed by `KidProfile.id`.
  final Map<String, ChildCloudFolderLink> childFolders;

  bool get isGoogleOAuthConnected =>
      providerType == FamilyCloudProviderType.googleDrive &&
      (bearerToken.trim().isNotEmpty || oauthRefreshToken.trim().isNotEmpty);

  bool get isConfigured =>
      enabled &&
      (endpointUrl.trim().isNotEmpty ||
          childFolders.isNotEmpty ||
          rootFolderId.trim().isNotEmpty);

  FamilyCloudConfig withChildFolder(ChildCloudFolderLink link) {
    final next = Map<String, ChildCloudFolderLink>.from(childFolders);
    next[link.profileId] = link;
    return copyWith(childFolders: next);
  }

  FamilyCloudConfig copyWith({
    bool? enabled,
    FamilyCloudProviderType? providerType,
    String? accountEmailHint,
    String? endpointUrl,
    String? username,
    String? password,
    String? bearerToken,
    String? oauthRefreshToken,
    DateTime? oauthTokenExpiresAt,
    bool clearOAuthTokenExpiresAt = false,
    List<String>? oauthScopes,
    String? rootFolderId,
    String? rootFolderName,
    String? rootFolderShareUrl,
    String? familyName,
    bool? wifiOnly,
    Map<String, ChildCloudFolderLink>? childFolders,
  }) {
    return FamilyCloudConfig(
      enabled: enabled ?? this.enabled,
      providerType: providerType ?? this.providerType,
      accountEmailHint: accountEmailHint ?? this.accountEmailHint,
      endpointUrl: endpointUrl ?? this.endpointUrl,
      username: username ?? this.username,
      password: password ?? this.password,
      bearerToken: bearerToken ?? this.bearerToken,
      oauthRefreshToken: oauthRefreshToken ?? this.oauthRefreshToken,
      oauthTokenExpiresAt: clearOAuthTokenExpiresAt
          ? null
          : (oauthTokenExpiresAt ?? this.oauthTokenExpiresAt),
      oauthScopes: oauthScopes ?? this.oauthScopes,
      rootFolderId: rootFolderId ?? this.rootFolderId,
      rootFolderName: rootFolderName ?? this.rootFolderName,
      rootFolderShareUrl: rootFolderShareUrl ?? this.rootFolderShareUrl,
      familyName: familyName ?? this.familyName,
      wifiOnly: wifiOnly ?? this.wifiOnly,
      childFolders: childFolders ?? this.childFolders,
    );
  }

  Map<String, dynamic> toJson() => {
        'enabled': enabled,
        'providerType': providerType.name,
        'accountEmailHint': accountEmailHint,
        'endpointUrl': endpointUrl,
        'username': username,
        'password': password,
        'bearerToken': bearerToken,
        if (oauthRefreshToken.isNotEmpty)
          'oauthRefreshToken': oauthRefreshToken,
        if (oauthTokenExpiresAt != null)
          'oauthTokenExpiresAt': oauthTokenExpiresAt!.toUtc().toIso8601String(),
        if (oauthScopes.isNotEmpty) 'oauthScopes': oauthScopes,
        if (rootFolderId.isNotEmpty) 'rootFolderId': rootFolderId,
        if (rootFolderName.isNotEmpty) 'rootFolderName': rootFolderName,
        if (rootFolderShareUrl.isNotEmpty)
          'rootFolderShareUrl': rootFolderShareUrl,
        'familyName': familyName,
        'wifiOnly': wifiOnly,
        'childFolders': {
          for (final e in childFolders.entries) e.key: e.value.toJson(),
        },
      };

  factory FamilyCloudConfig.fromJson(Map<String, dynamic> json) {
    final rawProvider = json['providerType']?.toString();
    final endpoint = (json['endpointUrl'] ?? '').toString();
    final defaultProvider = endpoint.trim().isNotEmpty
        ? FamilyCloudProviderType.webDav
        : FamilyCloudProviderType.googleDrive;
    final providerType = FamilyCloudProviderType.values.firstWhere(
      (e) => e.name == rawProvider,
      orElse: () => defaultProvider,
    );

    final rawFolders = (json['childFolders'] as Map?) ?? const {};
    final childFolders = <String, ChildCloudFolderLink>{};
    for (final entry in rawFolders.entries) {
      if (entry.value is Map<String, dynamic>) {
        childFolders[entry.key.toString()] =
            ChildCloudFolderLink.fromJson(entry.value as Map<String, dynamic>);
      }
    }

    final rawScopes = (json['oauthScopes'] as List?) ?? const [];

    return FamilyCloudConfig(
      enabled: (json['enabled'] as bool?) ?? false,
      providerType: providerType,
      accountEmailHint: (json['accountEmailHint'] ?? '').toString(),
      endpointUrl: endpoint,
      username: (json['username'] ?? '').toString(),
      password: (json['password'] ?? '').toString(),
      bearerToken: (json['bearerToken'] ?? '').toString(),
      oauthRefreshToken: (json['oauthRefreshToken'] ?? '').toString(),
      oauthTokenExpiresAt: json['oauthTokenExpiresAt'] != null
          ? DateTime.tryParse(json['oauthTokenExpiresAt'].toString())
          : null,
      oauthScopes: rawScopes.map((e) => e.toString()).toList(),
      rootFolderId: (json['rootFolderId'] ?? '').toString(),
      rootFolderName: (json['rootFolderName'] ?? '').toString(),
      rootFolderShareUrl: (json['rootFolderShareUrl'] ?? '').toString(),
      familyName: (json['familyName'] ?? 'Our Family Folder').toString(),
      wifiOnly: (json['wifiOnly'] as bool?) ?? true,
      childFolders: childFolders,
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

/// Lightweight timer-state payload synced in the child's Family Cloud folder
/// (`transition_timer_state.json`) so a grown-up on another phone can trigger
/// recurring schedules or one-off hand-back timers remotely.
class RemoteTransitionTimerPayload {
  const RemoteTransitionTimerPayload({
    this.schemaVersion = 1,
    required this.updatedAt,
    this.profileId,
    this.profileIds = const <String>[],
    required this.timerConfig,
  });

  static const String fileName = 'transition_timer_state.json';
  static const String payloadType = 'yts_transition_timer_state';

  static const Set<String> _manifestCollisionKeys = {
    'kids',
    'cards',
    'packs',
    'syncedCards',
    'recalls',
    'manifest_version',
  };

  final int schemaVersion;
  final DateTime updatedAt;
  final String? profileId;
  final List<String> profileIds;
  final TransitionTimerConfig timerConfig;

  List<String> get effectiveProfileIds {
    if (profileIds.isNotEmpty) return profileIds;
    final single = profileId?.trim();
    if (single != null && single.isNotEmpty) return <String>[single];
    return const <String>[];
  }

  bool appliesToProfile(String? activeProfileId) {
    final ids = effectiveProfileIds;
    if (ids.isEmpty || activeProfileId == null || activeProfileId.isEmpty) {
      return true;
    }
    return ids.contains(activeProfileId);
  }

  Map<String, dynamic> toJson() {
    final ids = effectiveProfileIds;
    return {
      'schemaVersion': schemaVersion,
      'type': payloadType,
      'updatedAt': updatedAt.toUtc().toIso8601String(),
      if (ids.length == 1)
        'profileId': ids.first
      else if (profileId != null && profileId!.isNotEmpty)
        'profileId': profileId,
      if (ids.isNotEmpty) 'profileIds': ids,
      'timerConfig': timerConfig.toJson(),
    };
  }

  static RemoteTransitionTimerPayload? tryFromJson(Object? raw) {
    if (raw is! Map) return null;
    for (final key in _manifestCollisionKeys) {
      if (raw.containsKey(key)) return null;
    }
    final rawType = raw['type'];
    if (rawType != null && rawType.toString().trim() != payloadType) {
      return null;
    }
    final rawVersion = raw['schemaVersion'];
    final int version;
    if (rawVersion == null) {
      version = 1;
    } else if (rawVersion is num &&
        rawVersion.isFinite &&
        rawVersion.toInt() == rawVersion &&
        rawVersion.toInt() == 1) {
      version = 1;
    } else {
      return null;
    }
    final rawTimerConfig = raw['timerConfig'];
    if (rawTimerConfig is! Map) return null;
    final updatedAt = DateTime.tryParse((raw['updatedAt'] ?? '').toString());
    if (updatedAt == null) return null;
    final rawProfileIds = (raw['profileIds'] as List?) ?? const [];
    var parsedIds = rawProfileIds
        .map((e) => e.toString().trim())
        .where((e) => e.isNotEmpty)
        .toSet()
        .toList();
    final rawProfile = raw['profileId']?.toString().trim();
    if (parsedIds.isEmpty && rawProfile != null && rawProfile.isNotEmpty) {
      parsedIds = [rawProfile];
    }
    return RemoteTransitionTimerPayload(
      schemaVersion: version,
      updatedAt: updatedAt.toUtc(),
      profileId: parsedIds.length == 1
          ? parsedIds.first
          : ((rawProfile == null || rawProfile.isEmpty) ? null : rawProfile),
      profileIds: parsedIds,
      timerConfig: TransitionTimerConfig.fromJson(rawTimerConfig),
    );
  }
}
