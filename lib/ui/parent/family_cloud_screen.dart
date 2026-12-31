import 'dart:async';

import 'package:flutter/material.dart';

import '../../models/app_settings.dart';
import '../../models/kid_profile.dart';
import '../../services/family_cloud/cloud_drive_providers.dart';
import '../../services/family_cloud/family_cloud_models.dart';
import '../../services/family_cloud/family_cloud_provider.dart';
import '../../services/family_cloud/google_drive_oauth_service.dart';
import '../../services/family_cloud/webdav_family_cloud_provider.dart';
import '../theme/storybook_theme.dart';

enum _FamilyCloudRole {
  managingParent,
  contributor,
}

/// Unified Parent Zone screen for Family Cloud Sync and Contributors:
/// - Connects directly with Google Drive, iCloud Drive, OneDrive, or private WebDAV
/// - Shows Per-Child Profile Folders (`YourTinySyllabus - <Child>`) on both roles
/// - Managing parents can share individual child folders by email or tap
///   "Share All Folders" when 2+ children exist
/// - Contributors see shared Per-Child Profile Folders with no Share button
class FamilyCloudScreen extends StatefulWidget {
  const FamilyCloudScreen({
    super.key,
    required this.settings,
    required this.onSettingsChanged,
    this.onSyncNow,
    this.providerFactory,
    this.googleOAuthService,
    this.onOpenContributorJoin,
    this.isFamilyPro = true,
    this.isFamilyProResolver,
    this.onOpenPaywall,
  });

  final AppSettings settings;
  final void Function(AppSettings updated) onSettingsChanged;
  final Future<FamilySyncResult?> Function()? onSyncNow;
  final FamilyCloudProvider Function(FamilyCloudConfig config)? providerFactory;
  final GoogleDriveOAuthService? googleOAuthService;
  final VoidCallback? onOpenContributorJoin;
  final bool isFamilyPro;
  final bool Function()? isFamilyProResolver;
  final VoidCallback? onOpenPaywall;

  @override
  State<FamilyCloudScreen> createState() => _FamilyCloudScreenState();
}

class _FamilyCloudScreenState extends State<FamilyCloudScreen> {
  late final GoogleDriveOAuthService _oauthService;
  late final bool _ownsOAuthService;

  late TextEditingController _familyNameController;
  late TextEditingController _urlController;
  late TextEditingController _usernameController;
  late TextEditingController _passwordController;
  late TextEditingController _tokenController;

  late _FamilyCloudRole _role;
  late bool _enabled;
  late FamilyCloudProviderType _providerType;
  late bool _wifiOnly;
  late bool _autoOffload;
  late Map<String, ChildCloudFolderLink> _childFolders;
  late FamilyPlaybackSettings _playbackSettings;

  // Managed Google Drive session state (never exposed as raw token text box).
  String _googleEmail = '';
  String _googleAccessToken = '';
  String _googleRefreshToken = '';
  DateTime? _googleTokenExpiresAt;
  List<String> _googleScopes = const <String>[];
  String _rootFolderId = '';
  String _rootFolderName = '';
  String _rootFolderShareUrl = '';

  bool _signingIn = false;
  bool _discovering = false;
  bool _testing = false;
  bool _syncing = false;
  bool _sharingAll = false;
  String? _statusMessage;
  bool _statusIsError = false;

  @override
  void initState() {
    super.initState();
    _ownsOAuthService = widget.googleOAuthService == null;
    _oauthService = widget.googleOAuthService ?? GoogleDriveOAuthService();

    final cfg = widget.settings.familyCloudConfig;
    _role = widget.settings.contributorMode
        ? _FamilyCloudRole.contributor
        : _FamilyCloudRole.managingParent;
    _familyNameController = TextEditingController(text: cfg.familyName);
    _urlController = TextEditingController(text: cfg.endpointUrl);
    _usernameController = TextEditingController(text: cfg.username);
    _passwordController = TextEditingController(text: cfg.password);
    _tokenController = TextEditingController(
      text: cfg.providerType == FamilyCloudProviderType.googleDrive
          ? ''
          : cfg.bearerToken,
    );
    _enabled = cfg.enabled;
    _providerType = cfg.providerType;
    _wifiOnly = cfg.wifiOnly;
    _autoOffload = widget.settings.autoOffloadBucket2;
    _childFolders = Map<String, ChildCloudFolderLink>.from(cfg.childFolders);
    _playbackSettings = widget.settings.familyPlaybackSettings;

    if (cfg.providerType == FamilyCloudProviderType.googleDrive) {
      _googleEmail = cfg.accountEmailHint;
      _googleAccessToken = cfg.bearerToken;
      _googleRefreshToken = cfg.oauthRefreshToken;
      _googleTokenExpiresAt = cfg.oauthTokenExpiresAt;
      _googleScopes = List<String>.from(cfg.oauthScopes);
      _rootFolderId = cfg.rootFolderId;
      _rootFolderName = cfg.rootFolderName;
      _rootFolderShareUrl = cfg.rootFolderShareUrl;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    TickerMode.valuesOf(context);
  }

  @override
  void dispose() {
    if (_ownsOAuthService) {
      _oauthService.dispose();
    }
    _familyNameController.dispose();
    _urlController.dispose();
    _usernameController.dispose();
    _passwordController.dispose();
    _tokenController.dispose();
    super.dispose();
  }

  bool get _isGoogleConnected =>
      _googleAccessToken.trim().isNotEmpty ||
      _googleRefreshToken.trim().isNotEmpty;

  bool get _isManagingParent => _role == _FamilyCloudRole.managingParent;

  FamilyCloudConfig _currentConfig() {
    final isGoogle = _providerType == FamilyCloudProviderType.googleDrive;
    return FamilyCloudConfig(
      enabled: _enabled,
      providerType: _providerType,
      accountEmailHint: isGoogle ? _googleEmail.trim() : '',
      endpointUrl: isGoogle ? _rootFolderShareUrl : _urlController.text.trim(),
      username: _usernameController.text.trim(),
      password: _passwordController.text,
      bearerToken: isGoogle
          ? _googleAccessToken.trim()
          : _tokenController.text.trim(),
      oauthRefreshToken: isGoogle ? _googleRefreshToken.trim() : '',
      oauthTokenExpiresAt: isGoogle ? _googleTokenExpiresAt : null,
      oauthScopes: isGoogle ? _googleScopes : const <String>[],
      rootFolderId: isGoogle ? _rootFolderId.trim() : '',
      rootFolderName: isGoogle ? _rootFolderName.trim() : '',
      rootFolderShareUrl: isGoogle ? _rootFolderShareUrl.trim() : '',
      familyName: _familyNameController.text.trim().isEmpty
          ? 'Our Family Folder'
          : _familyNameController.text.trim(),
      wifiOnly: _wifiOnly,
      childFolders: _childFolders,
    );
  }

  void _disposeProvider(FamilyCloudProvider provider) {
    if (provider is WebDavFamilyCloudProvider) provider.dispose();
    if (provider is GoogleDriveFamilyCloudProvider) provider.dispose();
    if (provider is OneDriveFamilyCloudProvider) provider.dispose();
  }

  FamilyCloudProvider _createProvider(
    FamilyCloudConfig cfg, {
    ChildCloudFolderLink? childFolder,
  }) {
    if (widget.providerFactory != null) {
      return widget.providerFactory!(cfg);
    }
    return FamilyCloudProviderFactory.create(cfg, childFolder: childFolder);
  }

  void _commitSettings({String? message, bool isError = false}) {
    final cfg = _currentConfig();
    widget.onSettingsChanged(
      widget.settings.copyWith(
        familyCloudConfig: cfg,
        familyPlaybackSettings: _playbackSettings,
        autoOffloadBucket2: _autoOffload,
      ),
    );
    if (message != null && mounted) {
      setState(() {
        _statusMessage = message;
        _statusIsError = isError;
      });
    }
  }

  bool _saveConfig() {
    final cfg = _currentConfig();
    if (_providerType == FamilyCloudProviderType.webDav &&
        cfg.enabled &&
        cfg.endpointUrl.isNotEmpty) {
      try {
        FamilyInvitePayload.validateEndpointUri(cfg.endpointUrl);
      } catch (err) {
        setState(() {
          _statusMessage = err.toString();
          _statusIsError = true;
        });
        return false;
      }
    }
    _commitSettings(message: 'Family Cloud settings saved.');
    return true;
  }

  Future<void> _connectWithGoogle() async {
    if (_signingIn) return;
    setState(() {
      _signingIn = true;
      _statusMessage = null;
      _statusIsError = false;
    });

    try {
      final session = await _oauthService.signIn(
        loginHint: _googleEmail.isNotEmpty ? _googleEmail : null,
      );
      if (!mounted) return;
      setState(() {
        _enabled = true;
        _providerType = FamilyCloudProviderType.googleDrive;
        _googleEmail = session.email;
        _googleAccessToken = session.accessToken;
        if (session.refreshToken.isNotEmpty) {
          _googleRefreshToken = session.refreshToken;
        }
        _googleTokenExpiresAt = session.expiresAt;
        _googleScopes = session.scopes;
      });
      if (_isManagingParent) {
        await _provisionGoogleFamilyFolders(
          statusPrefix: session.email.isNotEmpty
              ? 'Connected as ${session.email}. '
              : 'Connected with Google. ',
        );
      } else {
        _commitSettings(
          message: session.email.isNotEmpty
              ? 'Connected as ${session.email}. Searching for shared child folders...'
              : 'Connected with Google. Searching for shared child folders...',
        );
        await _discoverSharedChildFolders();
      }
    } on GoogleOAuthException catch (err) {
      if (!mounted) return;
      setState(() {
        _statusMessage = err.message;
        _statusIsError = !err.cancelled;
      });
    } catch (err) {
      if (!mounted) return;
      setState(() {
        _statusMessage = 'Could not connect with Google: $err';
        _statusIsError = true;
      });
    } finally {
      if (mounted) {
        setState(() => _signingIn = false);
      }
    }
  }

  void _connectWithICloud() {
    setState(() {
      _enabled = true;
      _providerType = FamilyCloudProviderType.iCloudDrive;
      if (_urlController.text.trim().isEmpty) {
        _urlController.text = '/iCloudDrive/YourTinySyllabus';
      }
    });
    _commitSettings(message: 'Connected with iCloud Drive.');
  }

  void _connectWithOneDrive() {
    setState(() {
      _enabled = true;
      _providerType = FamilyCloudProviderType.oneDrive;
    });
    _commitSettings(
      message: 'OneDrive selected. Tap Test Connection or Save when ready.',
    );
  }

  Future<void> _provisionGoogleFamilyFolders({String statusPrefix = ''}) async {
    final cfg = _currentConfig();
    final provider = _createProvider(cfg);
    try {
      if (provider is FamilyDriveProvisioningAndSharingProvider) {
        final kids = widget.settings.profiles
            .map(
              (p) => FamilyKidRosterEntry(
                id: p.id,
                name: p.name,
                avatar: p.avatar,
              ),
            )
            .toList();
        final provisioned = await provider.provisionFamilyFolders(
          familyName: cfg.familyName,
          kids: kids,
          accountEmailHint: _googleEmail,
          existingRootFolderId:
              _rootFolderId.isNotEmpty ? _rootFolderId : null,
        );
        if (!mounted) return;
        setState(() {
          _rootFolderId = provisioned.rootFolderId;
          _rootFolderName = provisioned.rootFolderName;
          _rootFolderShareUrl = provisioned.rootFolderShareUrl;
          for (final entry in provisioned.childFolders.entries) {
            final existing = _childFolders[entry.key];
            _childFolders[entry.key] = existing != null &&
                    existing.sharedWithEmails.isNotEmpty
                ? entry.value.copyWith(
                    sharedWithEmails: existing.sharedWithEmails,
                  )
                : entry.value;
          }
        });
        final childCount = provisioned.childFolders.length;
        _commitSettings(
          message:
              '${statusPrefix}Ready: "${provisioned.rootFolderName}" with $childCount per-child folder(s).',
        );
        return;
      }
      _commitSettings(
        message: '${statusPrefix}Connected to Google Drive.',
      );
    } catch (err) {
      if (!mounted) return;
      _commitSettings(
        message:
            '${statusPrefix}Connected, but could not set up folders yet ($err). Tap Sync Folders to retry.',
        isError: true,
      );
    } finally {
      _disposeProvider(provider);
    }
  }

  Future<void> _signOutGoogle() async {
    final tokenToRevoke =
        _googleRefreshToken.isNotEmpty ? _googleRefreshToken : _googleAccessToken;
    if (tokenToRevoke.isNotEmpty) {
      await _oauthService.revokeToken(tokenToRevoke);
    }
    if (!mounted) return;
    setState(() {
      _googleEmail = '';
      _googleAccessToken = '';
      _googleRefreshToken = '';
      _googleTokenExpiresAt = null;
      _googleScopes = const <String>[];
      _rootFolderId = '';
      _rootFolderName = '';
      _rootFolderShareUrl = '';
    });
    _commitSettings(message: 'Disconnected from Google Drive.');
  }

  Future<void> _discoverSharedChildFolders() async {
    if (_discovering) return;
    if (_providerType == FamilyCloudProviderType.googleDrive &&
        !_isGoogleConnected &&
        widget.providerFactory == null) {
      setState(() {
        _statusMessage =
            'Connect with Google first to load shared child folders.';
        _statusIsError = true;
      });
      return;
    }

    setState(() {
      _discovering = true;
      _statusMessage = null;
      _statusIsError = false;
    });

    final cfg = _currentConfig();
    final provider = _createProvider(cfg);
    try {
      if (provider is! FamilyDriveProvisioningAndSharingProvider) {
        if (!mounted) return;
        setState(() {
          _statusMessage =
              'Shared folder discovery is available when connected with Google.';
          _statusIsError = false;
        });
        return;
      }

      final discovered = await provider.discoverSharedChildFolders(
        accountEmailHint: _googleEmail,
      );
      if (!mounted) return;
      if (discovered.isEmpty) {
        setState(() {
          _statusMessage =
              'No shared "YourTinySyllabus - <Child>" folders were found for this account yet.';
          _statusIsError = false;
        });
        return;
      }

      var matchedCount = 0;
      setState(() {
        _enabled = true;
        for (final shared in discovered) {
          final matchingProfile = widget.settings.profiles.where(
            (p) =>
                p.id == shared.profileId ||
                p.name.trim().toLowerCase() ==
                    shared.childName.trim().toLowerCase(),
          );
          final targetProfileId = matchingProfile.isNotEmpty
              ? matchingProfile.first.id
              : shared.profileId;
          final targetChildName = matchingProfile.isNotEmpty
              ? matchingProfile.first.name
              : shared.childName;
          _childFolders[targetProfileId] = shared.copyWith(
            profileId: targetProfileId,
            childName: targetChildName,
            isSharedWithMe: true,
          );
          matchedCount++;
        }
      });
      _commitSettings(
        message: 'Found and linked $matchedCount shared child folder(s).',
      );
    } catch (err) {
      if (!mounted) return;
      setState(() {
        _statusMessage = 'Could not load shared folders: $err';
        _statusIsError = true;
      });
    } finally {
      _disposeProvider(provider);
      if (mounted) {
        setState(() => _discovering = false);
      }
    }
  }

  Future<void> _testConnection() async {
    final cfg = _currentConfig();
    if (_providerType == FamilyCloudProviderType.webDav) {
      try {
        FamilyInvitePayload.validateEndpointUri(cfg.endpointUrl);
      } catch (err) {
        setState(() {
          _statusMessage = err.toString();
          _statusIsError = true;
        });
        return;
      }
    }

    setState(() {
      _testing = true;
      _statusMessage = null;
    });

    final firstChild =
        _childFolders.isNotEmpty ? _childFolders.values.first : null;
    final provider = _createProvider(cfg, childFolder: firstChild);

    final ok = await provider.testConnection();
    _disposeProvider(provider);

    if (!mounted) return;
    setState(() {
      _testing = false;
      _statusMessage = ok
          ? 'Connected to ${_providerType.displayName}! Ready to sync directly.'
          : 'Could not reach ${_providerType.displayName}. Connect your account or check your folder settings.';
      _statusIsError = !ok;
    });
  }

  Future<void> _runSyncNow() async {
    if (widget.onSyncNow == null) return;
    if (!_saveConfig()) return;
    setState(() {
      _syncing = true;
      _statusMessage = null;
    });
    final result = await widget.onSyncNow!();
    if (!mounted) return;
    setState(() {
      _syncing = false;
      if (result == null) {
        _statusMessage =
            'Enable Family Cloud and connect your cloud drive first.';
        _statusIsError = true;
      } else if (result.skippedDueToOffline) {
        _statusMessage = _wifiOnly
            ? 'Waiting for Wi-Fi connection to sync. Saved cards keep playing.'
            : 'No internet connection. Saved cards keep playing.';
        _statusIsError = false;
      } else if (result.hasErrors) {
        _statusMessage =
            'Synced ↑${result.uploadedIds.length} ↓${result.downloadedIds.length} (${result.failedIds.length} failed — will retry).';
        _statusIsError = true;
      } else {
        _statusMessage =
            'Synced ↑${result.uploadedIds.length} uploaded · ↓${result.downloadedIds.length} downloaded · ${result.offloadedIds.length} offloaded.';
        _statusIsError = false;
      }
    });
  }

  Future<ChildCloudFolderLink?> _ensureChildFolderReady(
    KidProfile profile, {
    ChildCloudFolderLink? existing,
  }) async {
    if (existing != null) return existing;

    final cfg = _currentConfig();
    if (_providerType == FamilyCloudProviderType.googleDrive &&
        !_isGoogleConnected &&
        widget.providerFactory == null) {
      setState(() {
        _statusMessage =
            'Connect with Google above first to share ${profile.name}\'s folder.';
        _statusIsError = true;
      });
      return null;
    }

    final provider = _createProvider(cfg);
    try {
      if (provider is FamilyDriveProvisioningAndSharingProvider) {
        final kids = widget.settings.profiles
            .map(
              (p) => FamilyKidRosterEntry(
                id: p.id,
                name: p.name,
                avatar: p.avatar,
              ),
            )
            .toList();
        final provisioned = await provider.provisionFamilyFolders(
          familyName: cfg.familyName,
          kids: kids,
          accountEmailHint: _googleEmail,
          existingRootFolderId:
              _rootFolderId.isNotEmpty ? _rootFolderId : null,
        );
        if (!mounted) return null;
        setState(() {
          _enabled = true;
          _rootFolderId = provisioned.rootFolderId;
          _rootFolderName = provisioned.rootFolderName;
          _rootFolderShareUrl = provisioned.rootFolderShareUrl;
          for (final entry in provisioned.childFolders.entries) {
            final prev = _childFolders[entry.key];
            _childFolders[entry.key] =
                prev != null && prev.sharedWithEmails.isNotEmpty
                    ? entry.value.copyWith(
                        sharedWithEmails: prev.sharedWithEmails,
                      )
                    : entry.value;
          }
        });
        return _childFolders[profile.id];
      }
      if (provider is ChildFolderCapableCloudProvider) {
        final created = await provider.createOrLinkChildFolder(
          profileId: profile.id,
          childName: profile.name,
          accountEmailHint: cfg.accountEmailHint,
        );
        if (!mounted) return null;
        setState(() {
          _enabled = true;
          _childFolders[profile.id] = created;
        });
        return created;
      }

      final endpoint = cfg.endpointUrl.trim();
      if (endpoint.isEmpty) {
        if (!mounted) return null;
        setState(() {
          _statusMessage =
              'Connect your cloud drive above first to share ${profile.name}\'s folder.';
          _statusIsError = true;
        });
        return null;
      }
      final fallback = ChildCloudFolderLink(
        profileId: profile.id,
        childName: profile.name,
        provider: _providerType,
        folderId: profile.id,
        folderName:
            ChildCloudFolderLink.defaultFolderNameForChild(profile.name),
        folderShareUrl: endpoint,
        accountEmailHint: cfg.accountEmailHint,
        connectedAt: DateTime.now().toUtc(),
      );
      if (!mounted) return null;
      setState(() {
        _enabled = true;
        _childFolders[profile.id] = fallback;
      });
      return fallback;
    } catch (err) {
      if (!mounted) return null;
      setState(() {
        _statusMessage = 'Could not prepare folder for ${profile.name}: $err';
        _statusIsError = true;
      });
      return null;
    } finally {
      _disposeProvider(provider);
    }
  }

  Future<void> _showEmailShareDialog(
    KidProfile profile,
    ChildCloudFolderLink? linked,
  ) async {
    final folderName = linked?.folderName ??
        ChildCloudFolderLink.defaultFolderNameForChild(profile.name);
    final providerLabel = (linked?.provider ?? _providerType).displayName;
    final email = await showDialog<String>(
      context: context,
      builder: (_) => _ShareChildByEmailDialog(
        title: 'Share ${profile.name}\'s Folder',
        description:
            'Adds an invite-only collaborator on "$folderName" ($providerLabel). Never creates public-write links.',
      ),
    );
    if (email == null || !mounted) return;

    final targetFolder =
        await _ensureChildFolderReady(profile, existing: linked);
    if (targetFolder == null || !mounted) return;

    final cfg = _currentConfig();
    final provider = _createProvider(cfg, childFolder: targetFolder);
    try {
      if (provider is FamilyDriveProvisioningAndSharingProvider) {
        final shareResult = await provider.shareChildFolderWithEmail(
          folder: targetFolder,
          email: email,
        );
        if (!mounted) return;
        setState(() {
          _childFolders[profile.id] = shareResult.updatedFolder;
        });
        _commitSettings(message: shareResult.note);
        return;
      }

      final updated = targetFolder.withSharedEmail(email);
      setState(() {
        _childFolders[profile.id] = updated;
      });
      _commitSettings(
        message: 'Added $email as a collaborator for ${profile.name}.',
      );
    } catch (err) {
      if (!mounted) return;
      setState(() {
        _statusMessage = 'Could not share ${profile.name}\'s folder: $err';
        _statusIsError = true;
      });
    } finally {
      _disposeProvider(provider);
    }
  }

  Future<void> _showShareAllFoldersDialog(List<KidProfile> profiles) async {
    if (profiles.isEmpty) return;

    final email = await showDialog<String>(
      context: context,
      builder: (_) => _ShareChildByEmailDialog(
        title: 'Share All Folders',
        description:
            'Adds an invite-only collaborator to all ${profiles.length} child folders at once. Never creates public-write links.',
      ),
    );
    if (email == null || !mounted) return;

    if (_providerType == FamilyCloudProviderType.googleDrive &&
        !_isGoogleConnected &&
        widget.providerFactory == null) {
      setState(() {
        _statusMessage =
            'Connect with Google above first to share all child folders.';
        _statusIsError = true;
      });
      return;
    }

    setState(() {
      _sharingAll = true;
      _statusMessage = null;
      _statusIsError = false;
    });

    final hasMissing = profiles.any((p) => _childFolders[p.id] == null);
    if (hasMissing) {
      final probe = _createProvider(_currentConfig());
      final canBulkProvision =
          probe is FamilyDriveProvisioningAndSharingProvider;
      _disposeProvider(probe);
      if (canBulkProvision) {
        await _provisionGoogleFamilyFolders();
        if (!mounted) return;
      }
    }

    var sharedCount = 0;
    final errors = <String>[];

    for (final profile in profiles) {
      final targetFolder = await _ensureChildFolderReady(
        profile,
        existing: _childFolders[profile.id],
      );
      if (targetFolder == null) {
        errors.add('${profile.name}: folder unavailable');
        continue;
      }
      final cfg = _currentConfig();
      final provider = _createProvider(cfg, childFolder: targetFolder);
      try {
        if (provider is FamilyDriveProvisioningAndSharingProvider) {
          final res = await provider.shareChildFolderWithEmail(
            folder: targetFolder,
            email: email,
          );
          _childFolders[profile.id] = res.updatedFolder;
        } else {
          _childFolders[profile.id] = targetFolder.withSharedEmail(email);
        }
        sharedCount++;
      } catch (err) {
        errors.add('${profile.name}: $err');
      } finally {
        _disposeProvider(provider);
      }
    }

    if (!mounted) return;
    setState(() => _sharingAll = false);
    _commitSettings(
      message: errors.isEmpty
          ? 'Shared all $sharedCount child folders with $email.'
          : 'Shared $sharedCount folder(s) with $email (${errors.length} failed).',
      isError: errors.isNotEmpty,
    );
  }

  void _unlinkChildFolder(KidProfile profile, ChildCloudFolderLink linked) {
    setState(() {
      _childFolders.remove(profile.id);
    });
    _commitSettings(
      message: 'Unlinked "${linked.folderName}" for ${profile.name}.',
    );
  }

  /// Displays Per-Child Profile Folders for both Managing Parents and
  /// Contributors (combining known profiles, contributor roster, and any
  /// linked folders).
  List<({KidProfile profile, ChildCloudFolderLink? folder})>
      _buildChildFolderRows() {
    final rows = <({KidProfile profile, ChildCloudFolderLink? folder})>[];
    final seenIds = <String>{};

    for (final p in widget.settings.profiles) {
      seenIds.add(p.id);
      rows.add((profile: p, folder: _childFolders[p.id]));
    }
    for (final r in widget.settings.contributorKidRoster) {
      if (!seenIds.add(r.id)) continue;
      rows.add((
        profile: KidProfile(
          id: r.id,
          name: r.name,
          avatar: r.avatar,
          birthday: DateTime(2022, 6, 15),
        ),
        folder: _childFolders[r.id],
      ));
    }
    for (final entry in _childFolders.entries) {
      if (!seenIds.add(entry.key)) continue;
      rows.add((
        profile: KidProfile(
          id: entry.key,
          name: entry.value.childName,
          avatar: '📁',
          birthday: DateTime(2022, 6, 15),
        ),
        folder: entry.value,
      ));
    }
    return rows;
  }

  @override
  Widget build(BuildContext context) {
    final profiles = widget.settings.profiles;
    final folderRows = _buildChildFolderRows();
    final hasMultipleChildren = profiles.length >= 2;
    final hasFamilyPro =
        widget.isFamilyProResolver?.call() ?? widget.isFamilyPro;

    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'Family Cloud Sync',
          style: TextStyle(fontWeight: FontWeight.w800),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (!hasFamilyPro && _isManagingParent)
            Card(
              color: StorybookColors.paperSageTint,
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Row(
                  children: [
                    const Icon(
                      Icons.workspace_premium_rounded,
                      color: StorybookColors.accentSage,
                      size: 32,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'Family Pro Feature',
                            style: TextStyle(fontWeight: FontWeight.w800),
                          ),
                          const SizedBox(height: 2),
                          const Text(
                            'Sync across iOS & Android and invite remote relatives (free for them!).',
                            style: TextStyle(fontSize: 13),
                          ),
                          if (widget.onOpenPaywall != null) ...[
                            const SizedBox(height: 8),
                            FilledButton(
                              onPressed: widget.onOpenPaywall,
                              child: const Text('Explore Family Pro'),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),

          // Direct cloud privacy note
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: const Color(0xFFECFDF5),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: const Color(0xFFA7F3D0)),
            ),
            child: const Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.verified_user_rounded, color: Color(0xFF047857)),
                SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Family photos, videos, and voice greetings go strictly between your chosen cloud drive and your devices — never through our servers.',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: Color(0xFF065F46),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),

          // Role switcher on the single unified screen
          SegmentedButton<_FamilyCloudRole>(
            key: const ValueKey('cloud-role-selector'),
            segments: const [
              ButtonSegment(
                value: _FamilyCloudRole.managingParent,
                icon: Icon(Icons.admin_panel_settings_outlined, size: 18),
                label: Text('Managing Parent'),
              ),
              ButtonSegment(
                value: _FamilyCloudRole.contributor,
                icon: Icon(Icons.volunteer_activism_outlined, size: 18),
                label: Text('Contributor'),
              ),
            ],
            selected: {_role},
            onSelectionChanged: (selection) {
              setState(() => _role = selection.first);
              if (_role == _FamilyCloudRole.contributor &&
                  _providerType == FamilyCloudProviderType.googleDrive &&
                  (_isGoogleConnected || widget.providerFactory != null)) {
                unawaited(_discoverSharedChildFolders());
              }
            },
          ),
          const SizedBox(height: 18),

          const Text(
            '1. Connect Your Cloud Drive',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 8),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Enable Family Cloud Sync'),
                    subtitle: const Text(
                      'Pulls new family clips on Wi-Fi into Your Family Offline Cards',
                    ),
                    value: _enabled,
                    onChanged: (v) {
                      setState(() => _enabled = v);
                      _saveConfig();
                    },
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: FamilyCloudProviderType.values.map((p) {
                      return ChoiceChip(
                        key: ValueKey('cloud-provider-${p.name}'),
                        label: Text(p.displayName),
                        selected: _providerType == p,
                        onSelected: (_) => setState(() => _providerType = p),
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    key: const ValueKey('cloud-family-name'),
                    controller: _familyNameController,
                    decoration: const InputDecoration(
                      labelText: 'Family Folder Name',
                      hintText: 'e.g. Our Family Folder',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 12),

                  if (_providerType == FamilyCloudProviderType.googleDrive) ...[
                    _buildGoogleConnectCard(),
                    const SizedBox(height: 12),
                  ] else if (_providerType ==
                      FamilyCloudProviderType.iCloudDrive) ...[
                    _buildICloudConnectCard(),
                    const SizedBox(height: 12),
                  ] else if (_providerType ==
                      FamilyCloudProviderType.oneDrive) ...[
                    _buildOneDriveConnectCard(),
                    const SizedBox(height: 12),
                  ] else ...[
                    TextField(
                      key: const ValueKey('cloud-endpoint-url'),
                      controller: _urlController,
                      keyboardType: TextInputType.url,
                      decoration: const InputDecoration(
                        labelText: 'WebDAV / Private HTTPS Folder URL',
                        hintText: 'https://cloud.example.com/dav/yts_family/',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _usernameController,
                            decoration: const InputDecoration(
                              labelText: 'Username (optional)',
                              border: OutlineInputBorder(),
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: TextField(
                            controller: _passwordController,
                            obscureText: true,
                            decoration: const InputDecoration(
                              labelText: 'App Password',
                              border: OutlineInputBorder(),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: _tokenController,
                      obscureText: true,
                      decoration: const InputDecoration(
                        labelText: 'Access Token (optional)',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 8),
                  ],

                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Sync on Wi-Fi Only'),
                    subtitle: const Text('Saves mobile data for video bundles'),
                    value: _wifiOnly,
                    onChanged: (v) {
                      setState(() => _wifiOnly = v);
                      _commitSettings();
                    },
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text(
                      'Auto-Offload Your Family Offline Cards When Near Cap',
                    ),
                    subtitle: const Text(
                      'Safely removes oldest cloud-backed local cards so new family cards always fit',
                    ),
                    value: _autoOffload,
                    onChanged: (v) {
                      setState(() => _autoOffload = v);
                      _commitSettings();
                    },
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 10,
                    runSpacing: 8,
                    children: [
                      FilledButton.icon(
                        key: const ValueKey('cloud-save-btn'),
                        onPressed: _saveConfig,
                        icon: const Icon(Icons.save_rounded),
                        label: const Text('Save'),
                      ),
                      OutlinedButton.icon(
                        key: const ValueKey('cloud-test-btn'),
                        onPressed: _testing ? null : _testConnection,
                        icon: const Icon(Icons.wifi_tethering_rounded),
                        label: Text(_testing ? 'Testing...' : 'Test Connection'),
                      ),
                      if (widget.onSyncNow != null)
                        FilledButton.tonalIcon(
                          key: const ValueKey('cloud-sync-now-btn'),
                          onPressed: _syncing ? null : _runSyncNow,
                          icon: const Icon(Icons.sync_rounded),
                          label: Text(_syncing ? 'Syncing...' : 'Sync Now'),
                        ),
                    ],
                  ),
                  if (_statusMessage != null) ...[
                    const SizedBox(height: 12),
                    Text(
                      _statusMessage!,
                      key: const ValueKey('cloud-status-text'),
                      style: TextStyle(
                        fontWeight: FontWeight.w600,
                        color: _statusIsError
                            ? const Color(0xFFDC2626)
                            : const Color(0xFF15803D),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),

          const SizedBox(height: 20),
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            runSpacing: 8,
            children: [
              const Text(
                '2. Per-Child Profile Folders',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
              ),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  if (_isManagingParent && hasMultipleChildren)
                    FilledButton.tonalIcon(
                      key: const ValueKey('share-all-folders-btn'),
                      onPressed: _sharingAll
                          ? null
                          : () => _showShareAllFoldersDialog(profiles),
                      icon: const Icon(Icons.groups_rounded, size: 18),
                      label: Text(
                        _sharingAll ? 'Sharing...' : 'Share All Folders',
                      ),
                    ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            _isManagingParent
                ? 'Each child gets a dedicated invite-only folder (e.g. YourTinySyllabus - Leo). Share by collaborator email — never public-write links.'
                : 'These are the child folders shared with your account. Contact the managing parent to change sharing access.',
            style: const TextStyle(
              fontSize: 13,
              color: StorybookColors.inkSecondary,
            ),
          ),
          const SizedBox(height: 8),
          if (folderRows.isEmpty)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Text(
                  _isManagingParent
                      ? 'Add a child profile first in the Profiles tab.'
                      : 'Connect with Google above to view child folders shared with your account.',
                ),
              ),
            )
          else
            ...folderRows.map((row) {
              final profile = row.profile;
              final linked = row.folder;
              final defaultFolderName =
                  ChildCloudFolderLink.defaultFolderNameForChild(profile.name);
              return Card(
                key: ValueKey('child-folder-card-${profile.id}'),
                margin: const EdgeInsets.only(bottom: 10),
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Text(
                            profile.avatar,
                            style: const TextStyle(fontSize: 24),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  profile.name,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w800,
                                    fontSize: 16,
                                  ),
                                ),
                                Text(
                                  linked != null
                                      ? '${linked.folderName} · ${linked.provider.displayName} · ${linked.isSharedWithMe ? 'Shared With You' : 'Invite-Only'}'
                                      : 'Suggested folder: $defaultFolderName',
                                  style: const TextStyle(
                                    fontSize: 12,
                                    color: StorybookColors.inkSecondary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Icon(
                            linked != null
                                ? Icons.lock_rounded
                                : Icons.folder_open_rounded,
                            color: linked != null
                                ? const Color(0xFF15803D)
                                : const Color(0xFF64748B),
                          ),
                        ],
                      ),
                      if (linked != null &&
                          linked.sharedWithEmails.isNotEmpty) ...[
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: linked.sharedWithEmails
                              .map(
                                (email) => Chip(
                                  avatar: const Icon(
                                    Icons.mail_outline_rounded,
                                    size: 16,
                                  ),
                                  label: Text(
                                    email,
                                    style: const TextStyle(fontSize: 12),
                                  ),
                                ),
                              )
                              .toList(),
                        ),
                      ],
                      if (_isManagingParent) ...[
                        const SizedBox(height: 10),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            FilledButton.icon(
                              key: ValueKey('email-share-child-${profile.id}'),
                              onPressed: () =>
                                  _showEmailShareDialog(profile, linked),
                              icon: const Icon(
                                Icons.share_rounded,
                                size: 18,
                              ),
                              label: const Text('Share'),
                            ),
                            if (linked != null)
                              IconButton(
                                key:
                                    ValueKey('unlink-child-folder-${profile.id}'),
                                tooltip: 'Unlink Folder',
                                onPressed: () =>
                                    _unlinkChildFolder(profile, linked),
                                icon: const Icon(
                                  Icons.link_off_rounded,
                                  color: Color(0xFFDC2626),
                                ),
                              ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
              );
            }),

          if (_isManagingParent) ...[
            const SizedBox(height: 20),
            const Text(
              '3. Family Card Playback & Safety',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 8),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Delivery timing',
                      style: TextStyle(fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: 6),
                    RadioGroup<FamilyCardDeliveryTiming>(
                      groupValue: _playbackSettings.deliveryTiming,
                      onChanged: (v) {
                        if (v == null) return;
                        setState(() {
                          _playbackSettings =
                              _playbackSettings.copyWith(deliveryTiming: v);
                        });
                        _commitSettings();
                      },
                      child: Column(
                        children: FamilyCardDeliveryTiming.values.map((timing) {
                          final label = switch (timing) {
                            FamilyCardDeliveryTiming.sameDayInterspersed =>
                              'Play on the same day received (interspersed among library cards)',
                            FamilyCardDeliveryTiming.newFamilyBatch =>
                              'Play all new family cards together as a batch',
                            FamilyCardDeliveryTiming.manualParentStudioOnly =>
                              'Manual / Parent Studio only',
                          };
                          return RadioListTile<FamilyCardDeliveryTiming>(
                            key: ValueKey('delivery-${timing.name}'),
                            contentPadding: EdgeInsets.zero,
                            dense: true,
                            title: Text(
                              label,
                              style: const TextStyle(fontSize: 13),
                            ),
                            value: timing,
                          );
                        }).toList(),
                      ),
                    ),
                    const Divider(height: 20),
                    const Text(
                      'Repeat behavior',
                      style: TextStyle(fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: 6),
                    RadioGroup<FamilyCardRepeatBehavior>(
                      groupValue: _playbackSettings.repeatBehavior,
                      onChanged: (v) {
                        if (v == null) return;
                        setState(() {
                          _playbackSettings =
                              _playbackSettings.copyWith(repeatBehavior: v);
                        });
                        _commitSettings();
                      },
                      child: Column(
                        children: FamilyCardRepeatBehavior.values.map((repeat) {
                          final label = switch (repeat) {
                            FamilyCardRepeatBehavior.playOnceThenArchive =>
                              'Play once then archive to Parent Studio',
                            FamilyCardRepeatBehavior.keepInRotation =>
                              'Keep in rotation interspersed with library cards',
                          };
                          return RadioListTile<FamilyCardRepeatBehavior>(
                            key: ValueKey('repeat-${repeat.name}'),
                            contentPadding: EdgeInsets.zero,
                            dense: true,
                            title: Text(
                              label,
                              style: const TextStyle(fontSize: 13),
                            ),
                            value: repeat,
                          );
                        }).toList(),
                      ),
                    ),
                    const Divider(height: 20),
                    SwitchListTile(
                      key: const ValueKey('family-auto-approve-switch'),
                      contentPadding: EdgeInsets.zero,
                      title: const Text(
                        'Auto-approve uploads from invited family',
                        style: TextStyle(fontWeight: FontWeight.w700),
                      ),
                      subtitle: const Text(
                        'ON: invited clips play right away. OFF: review new uploads in Parent Studio before showing.',
                      ),
                      value: _playbackSettings.autoApproveFamilyUploads,
                      onChanged: (v) {
                        setState(() {
                          _playbackSettings = _playbackSettings.copyWith(
                            autoApproveFamilyUploads: v,
                          );
                        });
                        _commitSettings();
                      },
                    ),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildGoogleConnectCard() {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: StorybookColors.paperLinen,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFCBD5E1)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(
                _isGoogleConnected
                    ? Icons.verified_rounded
                    : Icons.account_circle_outlined,
                color: _isGoogleConnected
                    ? const Color(0xFF15803D)
                    : StorybookColors.accentCoralBtn,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _isGoogleConnected
                          ? (_googleEmail.isNotEmpty
                              ? 'Connected: $_googleEmail'
                              : 'Connected with Google')
                          : 'Google Drive',
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 15,
                      ),
                    ),
                    if (_rootFolderName.isNotEmpty)
                      Text(
                        'Root folder: $_rootFolderName',
                        key: const ValueKey('google-root-folder-text'),
                        style: const TextStyle(
                          fontSize: 12,
                          color: StorybookColors.inkSecondary,
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Container(
            key: const ValueKey('google-oauth-scope-notes'),
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: StorybookColors.paperSageTint,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Permissions Requested',
                  style: TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 12,
                    color: Color(0xFF312E81),
                  ),
                ),
                const SizedBox(height: 6),
                ...GoogleDriveOAuthConfig.scopeNotes.map(
                  (note) => Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: Text(
                      '• ${note.title}: ${note.description}',
                      style: const TextStyle(
                        fontSize: 12,
                        color: Color(0xFF334155),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          if (!_isGoogleConnected)
            FilledButton.icon(
              key: const ValueKey('google-oauth-signin-btn'),
              onPressed: _signingIn ? null : _connectWithGoogle,
              icon: _signingIn
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    )
                  : const Icon(Icons.login_rounded),
              label: Text(
                _signingIn ? 'Connecting...' : 'Connect with Google',
              ),
            )
          else
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (_isManagingParent)
                  FilledButton.tonalIcon(
                    key: const ValueKey('google-oauth-provision-btn'),
                    onPressed: _signingIn
                        ? null
                        : () => _provisionGoogleFamilyFolders(),
                    icon: const Icon(Icons.create_new_folder_rounded, size: 18),
                    label: const Text('Sync Folders'),
                  )
                else
                  FilledButton.tonalIcon(
                    key: const ValueKey('google-oauth-refresh-shared-btn'),
                    onPressed:
                        _discovering ? null : _discoverSharedChildFolders,
                    icon: const Icon(Icons.refresh_rounded, size: 18),
                    label: Text(
                      _discovering ? 'Refreshing...' : 'Refresh Folders',
                    ),
                  ),
                OutlinedButton.icon(
                  key: const ValueKey('google-oauth-signout-btn'),
                  onPressed: _signOutGoogle,
                  icon: const Icon(Icons.logout_rounded, size: 18),
                  label: const Text('Disconnect'),
                ),
              ],
            ),
        ],
      ),
    );
  }

  Widget _buildICloudConnectCard() {
    final savedCfg = widget.settings.familyCloudConfig;
    final isConnected = savedCfg.enabled &&
        savedCfg.providerType == FamilyCloudProviderType.iCloudDrive &&
        savedCfg.endpointUrl.trim().isNotEmpty;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: StorybookColors.paperLinen,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFCBD5E1)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(
                isConnected ? Icons.cloud_done_rounded : Icons.cloud_outlined,
                color: isConnected
                    ? const Color(0xFF15803D)
                    : StorybookColors.accentCoralBtn,
              ),
              const SizedBox(width: 10),
              const Expanded(
                child: Text(
                  'iCloud Drive',
                  style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          const Text(
            'Stores your family folder privately inside your iCloud Drive.',
            style: TextStyle(fontSize: 12, color: StorybookColors.inkSecondary),
          ),
          const SizedBox(height: 10),
          TextField(
            key: const ValueKey('cloud-endpoint-url'),
            controller: _urlController,
            keyboardType: TextInputType.url,
            decoration: const InputDecoration(
              labelText: 'iCloud Drive Folder Path',
              hintText: '/iCloudDrive/YourTinySyllabus',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          FilledButton.icon(
            key: const ValueKey('cloud-connect-icloud-btn'),
            onPressed: _connectWithICloud,
            icon: Icon(
              isConnected ? Icons.check_circle_rounded : Icons.cloud_rounded,
            ),
            label: Text(
              isConnected ? 'Connected with iCloud' : 'Connect with iCloud',
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildOneDriveConnectCard() {
    final savedCfg = widget.settings.familyCloudConfig;
    final isConnected = savedCfg.enabled &&
        savedCfg.providerType == FamilyCloudProviderType.oneDrive &&
        savedCfg.bearerToken.trim().isNotEmpty;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: StorybookColors.paperLinen,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFCBD5E1)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(
                isConnected ? Icons.cloud_done_rounded : Icons.cloud_outlined,
                color: isConnected
                    ? const Color(0xFF15803D)
                    : StorybookColors.accentCoralBtn,
              ),
              const SizedBox(width: 10),
              const Expanded(
                child: Text(
                  'OneDrive',
                  style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          const Text(
            'Syncs your family folders directly through your OneDrive.',
            style: TextStyle(fontSize: 12, color: StorybookColors.inkSecondary),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _tokenController,
            obscureText: true,
            decoration: const InputDecoration(
              labelText: 'OneDrive Access Token',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          FilledButton.icon(
            key: const ValueKey('cloud-connect-onedrive-btn'),
            onPressed: _connectWithOneDrive,
            icon: Icon(
              isConnected ? Icons.check_circle_rounded : Icons.cloud_rounded,
            ),
            label: Text(
              isConnected ? 'Connected with OneDrive' : 'Connect with OneDrive',
            ),
          ),
        ],
      ),
    );
  }
}

/// Modal dialog for inviting a collaborator to one or all child folders by email.
class _ShareChildByEmailDialog extends StatefulWidget {
  const _ShareChildByEmailDialog({
    required this.title,
    required this.description,
  });

  final String title;
  final String description;

  @override
  State<_ShareChildByEmailDialog> createState() =>
      _ShareChildByEmailDialogState();
}

class _ShareChildByEmailDialogState extends State<_ShareChildByEmailDialog> {
  final TextEditingController _emailCtrl = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _emailCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              widget.description,
              style: const TextStyle(
                fontSize: 12,
                color: StorybookColors.inkSecondary,
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              key: const ValueKey('email-share-input'),
              controller: _emailCtrl,
              keyboardType: TextInputType.emailAddress,
              autofocus: true,
              decoration: const InputDecoration(
                labelText: 'Family member email',
                hintText: 'grandma@gmail.com',
                border: OutlineInputBorder(),
              ),
            ),
            if (_error != null) ...[
              const SizedBox(height: 8),
              Text(
                _error!,
                style: const TextStyle(
                  color: Color(0xFFDC2626),
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const ValueKey('email-share-submit-btn'),
          onPressed: () {
            try {
              final normalized = ChildCloudFolderLink.validateCollaboratorEmail(
                _emailCtrl.text,
              );
              Navigator.of(context).pop(normalized);
            } on FormatException catch (err) {
              setState(() => _error = err.message);
            }
          },
          child: const Text('Share'),
        ),
      ],
    );
  }
}
