import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';

import '../../models/app_settings.dart';
import '../../models/kid_profile.dart';
import '../../services/family_cloud/cloud_drive_providers.dart';
import '../../services/family_cloud/family_cloud_models.dart';
import '../../services/family_cloud/family_cloud_provider.dart';
import '../../services/family_cloud/google_drive_oauth_service.dart';
import '../../services/family_cloud/webdav_family_cloud_provider.dart';
import '../theme/storybook_theme.dart';

/// Parent Zone screen for linking a private family cloud drive (Google Drive
/// via standard OAuth 2.0 PKCE, iCloud Drive, OneDrive, or private WebDAV),
/// auto-provisioning the family root folder and per-child subfolders
/// (`YourTinySyllabus - <Child>`), sharing child folders by email or fallback
/// invite/deep link, auto-discovering shared child folders, and configuring
/// family card playback cadence.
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
  late TextEditingController _accountEmailController;
  late TextEditingController _urlController;
  late TextEditingController _usernameController;
  late TextEditingController _passwordController;
  late TextEditingController _tokenController;

  late bool _enabled;
  late FamilyCloudProviderType _providerType;
  late bool _wifiOnly;
  late bool _autoOffload;
  late Map<String, ChildCloudFolderLink> _childFolders;
  late FamilyPlaybackSettings _playbackSettings;

  // Managed OAuth state for Google Drive (never exposed as raw manual token text box).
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
  String? _statusMessage;
  bool _statusIsError = false;
  String? _generatedInvite;

  @override
  void initState() {
    super.initState();
    _ownsOAuthService = widget.googleOAuthService == null;
    _oauthService = widget.googleOAuthService ?? GoogleDriveOAuthService();

    final cfg = widget.settings.familyCloudConfig;
    _familyNameController = TextEditingController(text: cfg.familyName);
    _accountEmailController = TextEditingController(text: cfg.accountEmailHint);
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
    _accountEmailController.dispose();
    _urlController.dispose();
    _usernameController.dispose();
    _passwordController.dispose();
    _tokenController.dispose();
    super.dispose();
  }

  bool get _isGoogleConnected =>
      _googleAccessToken.trim().isNotEmpty ||
      _googleRefreshToken.trim().isNotEmpty;

  FamilyCloudConfig _currentConfig() {
    final isGoogle = _providerType == FamilyCloudProviderType.googleDrive;
    return FamilyCloudConfig(
      enabled: _enabled,
      providerType: _providerType,
      accountEmailHint:
          isGoogle ? _googleEmail.trim() : _accountEmailController.text.trim(),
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

  Future<void> _signInWithGoogleAndProvision() async {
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
      await _provisionGoogleFamilyFolders(
        statusPrefix: session.email.isNotEmpty
            ? 'Signed in as ${session.email}. '
            : 'Signed in with Google. ',
      );
    } on GoogleOAuthException catch (err) {
      if (!mounted) return;
      setState(() {
        _statusMessage = err.message;
        _statusIsError = !err.cancelled;
      });
    } catch (err) {
      if (!mounted) return;
      setState(() {
        _statusMessage = 'Google sign-in failed: $err';
        _statusIsError = true;
      });
    } finally {
      if (mounted) {
        setState(() => _signingIn = false);
      }
    }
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
            '${statusPrefix}Signed in, but could not auto-create folders yet ($err). Tap Provision Folders to retry.',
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
    _commitSettings(message: 'Signed out of Google Drive.');
  }

  Future<void> _discoverSharedChildFolders() async {
    if (_discovering) return;
    if (_providerType == FamilyCloudProviderType.googleDrive &&
        !_isGoogleConnected &&
        widget.providerFactory == null) {
      setState(() {
        _statusMessage =
            'Sign in with Google first to discover shared child folders.';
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
              'Shared folder auto-discovery is available with Google Drive sign-in.';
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
        message:
            'Discovered and linked $matchedCount shared child folder(s).',
      );
    } catch (err) {
      if (!mounted) return;
      setState(() {
        _statusMessage = 'Could not discover shared folders: $err';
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
          : 'Could not reach ${_providerType.displayName}. Sign in or check your folder connection.';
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
            'Enable Family Cloud and sign in or link a folder first.';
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

  Future<void> _autoCreateOrLinkChildFolder(KidProfile profile) async {
    final cfg = _currentConfig();
    final canAutoCreate = widget.providerFactory != null ||
        cfg.providerType == FamilyCloudProviderType.iCloudDrive ||
        cfg.bearerToken.trim().isNotEmpty;

    if (canAutoCreate) {
      final provider = _createProvider(cfg);
      if (provider is ChildFolderCapableCloudProvider) {
        try {
          final created = await provider.createOrLinkChildFolder(
            profileId: profile.id,
            childName: profile.name,
            accountEmailHint: cfg.accountEmailHint,
          );
          if (!mounted) return;
          setState(() {
            _enabled = true;
            _childFolders[profile.id] = created;
          });
          _commitSettings(
            message:
                'Created invite-only folder "${created.folderName}" on ${_providerType.displayName}.',
          );
          return;
        } catch (_) {
          // Fall through to manual link dialog if API call fails.
        } finally {
          _disposeProvider(provider);
        }
      } else {
        _disposeProvider(provider);
      }
    }

    if (!mounted) return;
    await _showLinkChildFolderDialog(profile);
  }

  Future<void> _showEmailShareDialog(
    KidProfile profile,
    ChildCloudFolderLink linked,
  ) async {
    final email = await showDialog<String>(
      context: context,
      builder: (_) => _ShareChildByEmailDialog(
        childName: profile.name,
        folderName: linked.folderName,
        providerName: linked.provider.displayName,
      ),
    );
    if (email == null || !mounted) return;

    final cfg = _currentConfig();
    final provider = _createProvider(cfg, childFolder: linked);
    try {
      if (provider is FamilyDriveProvisioningAndSharingProvider) {
        final shareResult = await provider.shareChildFolderWithEmail(
          folder: linked,
          email: email,
        );
        if (!mounted) return;
        setState(() {
          _childFolders[profile.id] = shareResult.updatedFolder;
        });
        _commitSettings(message: shareResult.note);
        return;
      }

      // Non-API provider fallback: record collaborator email & copy fallback link.
      final updated = linked.withSharedEmail(email);
      setState(() {
        _childFolders[profile.id] = updated;
      });
      Clipboard.setData(ClipboardData(text: updated.buildShareMessage()));
      _commitSettings(
        message:
            'Saved $email and copied fallback invite/deep link for ${profile.name}. Send it so they can join.',
      );
    } catch (err) {
      if (!mounted) return;
      final updated = linked.withSharedEmail(email);
      Clipboard.setData(ClipboardData(text: updated.buildShareMessage()));
      setState(() {
        _statusMessage =
            'Direct email share failed ($err). Copied fallback invite/deep link for ${profile.name} to clipboard.';
        _statusIsError = true;
      });
    } finally {
      _disposeProvider(provider);
    }
  }

  Future<void> _showLinkChildFolderDialog(KidProfile profile) async {
    final existing = _childFolders[profile.id];
    final defaultName = ChildCloudFolderLink.defaultFolderNameForChild(
      profile.name,
    );

    final saved = await showDialog<ChildCloudFolderLink>(
      context: context,
      builder: (_) => _LinkChildFolderDialog(
        profile: profile,
        providerType: _providerType,
        existing: existing,
        defaultName: defaultName,
        accountEmailHint: _currentConfig().accountEmailHint,
      ),
    );

    if (saved != null && mounted) {
      setState(() {
        _enabled = true;
        _childFolders[profile.id] = saved;
      });
      _commitSettings(
        message: 'Linked "${saved.folderName}" for ${profile.name}.',
      );
    }
  }

  void _unlinkChildFolder(KidProfile profile, ChildCloudFolderLink linked) {
    setState(() {
      _childFolders.remove(profile.id);
    });
    _commitSettings(
      message: 'Unlinked "${linked.folderName}" for ${profile.name}.',
    );
  }

  void _copyChildInvite(ChildCloudFolderLink link) {
    final message = link.buildShareMessage();
    Clipboard.setData(ClipboardData(text: message));
    setState(() {
      _statusMessage =
          'Copied fallback invite link & deep link for ${link.childName}!';
      _statusIsError = false;
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          'Copied ${link.childName}\'s folder + yourtinysyllabus://invite link!',
        ),
      ),
    );
  }

  void _shareChildInvite(ChildCloudFolderLink link) {
    SharePlus.instance.share(
      ShareParams(
        text: link.buildShareMessage(),
        subject: 'Share Family Moments for ${link.childName}',
      ),
    );
  }

  void _generateInvite() {
    final cfg = _currentConfig();
    try {
      final kids = widget.settings.profiles
          .map(
            (p) => FamilyKidRosterEntry(
              id: p.id,
              name: p.name,
              avatar: p.avatar,
            ),
          )
          .toList();
      final payload = FamilyInvitePayload(
        endpointUrl: cfg.endpointUrl,
        username: cfg.username,
        password: cfg.password,
        bearerToken: cfg.bearerToken,
        familyName: cfg.familyName,
        kids: kids,
      );
      setState(() {
        _generatedInvite = payload.encode();
        _statusMessage = 'Family Invite created! Share it privately with family.';
        _statusIsError = false;
      });
    } catch (err) {
      setState(() {
        _statusMessage = 'Enter a valid HTTPS folder URL first ($err).';
        _statusIsError = true;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final profiles = widget.settings.profiles;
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
          if (!hasFamilyPro)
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

          // Zero server middleman guarantee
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
                    'Zero Server Middleman: Family photos, videos, and voice greetings go strictly between your chosen cloud drive and your devices — never through our servers.',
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

          const Text(
            '1. Choose Your Family Cloud Drive',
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
                    _buildGoogleOAuthCard(),
                    const SizedBox(height: 12),
                  ] else ...[
                    if (_providerType != FamilyCloudProviderType.webDav) ...[
                      TextField(
                        key: const ValueKey('cloud-account-email'),
                        controller: _accountEmailController,
                        keyboardType: TextInputType.emailAddress,
                        decoration: InputDecoration(
                          labelText:
                              'Managing Parent ${_providerType.displayName} Account',
                          hintText: switch (_providerType) {
                            FamilyCloudProviderType.iCloudDrive =>
                              'parent@icloud.com',
                            FamilyCloudProviderType.oneDrive =>
                              'parent@outlook.com',
                            FamilyCloudProviderType.googleDrive ||
                            FamilyCloudProviderType.webDav =>
                              '',
                          },
                          border: const OutlineInputBorder(),
                        ),
                      ),
                      const SizedBox(height: 12),
                    ],
                    if (_providerType == FamilyCloudProviderType.webDav ||
                        _providerType ==
                            FamilyCloudProviderType.iCloudDrive) ...[
                      TextField(
                        key: const ValueKey('cloud-endpoint-url'),
                        controller: _urlController,
                        keyboardType: TextInputType.url,
                        decoration: InputDecoration(
                          labelText: _providerType ==
                                  FamilyCloudProviderType.iCloudDrive
                              ? 'iCloud Drive Container / Folder Path'
                              : 'WebDAV / Private HTTPS Folder URL',
                          hintText: _providerType ==
                                  FamilyCloudProviderType.iCloudDrive
                              ? '/iCloudDrive/YourTinySyllabus'
                              : 'https://cloud.example.com/dav/yts_family/',
                          border: const OutlineInputBorder(),
                        ),
                      ),
                      const SizedBox(height: 12),
                    ],
                    if (_providerType == FamilyCloudProviderType.webDav) ...[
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
                    ],
                    if (_providerType == FamilyCloudProviderType.webDav ||
                        _providerType == FamilyCloudProviderType.oneDrive) ...[
                      TextField(
                        controller: _tokenController,
                        obscureText: true,
                        decoration: InputDecoration(
                          labelText:
                              _providerType == FamilyCloudProviderType.webDav
                                  ? 'Bearer Token (optional, instead of user/pass)'
                                  : 'OneDrive Access Token (for direct API sync)',
                          border: const OutlineInputBorder(),
                        ),
                      ),
                      const SizedBox(height: 8),
                    ],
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
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Expanded(
                child: Text(
                  '2. Per-Child Profile Folders (Invite-Only)',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
                ),
              ),
              if (_providerType == FamilyCloudProviderType.googleDrive)
                TextButton.icon(
                  key: const ValueKey('cloud-discover-shared-btn'),
                  onPressed: _discovering ? null : _discoverSharedChildFolders,
                  icon: const Icon(Icons.folder_shared_rounded, size: 18),
                  label: Text(
                    _discovering ? 'Searching...' : 'Find Shared',
                  ),
                ),
            ],
          ),
          const SizedBox(height: 4),
          const Text(
            'Each child gets a dedicated invite-only folder (e.g. YourTinySyllabus - Leo). Share by collaborator email or send a fallback invite link — never public-write links.',
            style: TextStyle(fontSize: 13, color: StorybookColors.inkSecondary),
          ),
          const SizedBox(height: 8),
          if (profiles.isEmpty)
            const Card(
              child: Padding(
                padding: EdgeInsets.all(16),
                child: Text('Add a child profile first in the Profiles tab.'),
              ),
            )
          else
            ...profiles.map((profile) {
              final linked = _childFolders[profile.id];
              final defaultFolderName =
                  ChildCloudFolderLink.defaultFolderNameForChild(profile.name);
              return Card(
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
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          OutlinedButton.icon(
                            key: ValueKey('link-child-folder-${profile.id}'),
                            onPressed: () =>
                                _autoCreateOrLinkChildFolder(profile),
                            icon: const Icon(
                              Icons.create_new_folder_rounded,
                              size: 18,
                            ),
                            label: Text(
                              linked != null
                                  ? 'Change Folder'
                                  : 'Create / Link Folder',
                            ),
                          ),
                          if (linked != null) ...[
                            FilledButton.icon(
                              key: ValueKey('email-share-child-${profile.id}'),
                              onPressed: () =>
                                  _showEmailShareDialog(profile, linked),
                              icon: const Icon(
                                Icons.mail_outline_rounded,
                                size: 18,
                              ),
                              label: const Text('Invite by Email'),
                            ),
                            FilledButton.tonalIcon(
                              key: ValueKey('invite-contributor-${profile.id}'),
                              onPressed: () => _copyChildInvite(linked),
                              icon: const Icon(Icons.link_rounded, size: 18),
                              label: const Text('Copy Fallback Link'),
                            ),
                            IconButton(
                              tooltip: 'Share via WhatsApp / Messages / Email',
                              onPressed: () => _shareChildInvite(linked),
                              icon: const Icon(Icons.share_rounded),
                            ),
                            IconButton(
                              key: ValueKey('unlink-child-folder-${profile.id}'),
                              tooltip: 'Unlink Folder',
                              onPressed: () =>
                                  _unlinkChildFolder(profile, linked),
                              icon: const Icon(
                                Icons.link_off_rounded,
                                color: Color(0xFFDC2626),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ],
                  ),
                ),
              );
            }),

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
                          title: Text(label, style: const TextStyle(fontSize: 13)),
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
                          title: Text(label, style: const TextStyle(fontSize: 13)),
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

          if (_providerType == FamilyCloudProviderType.webDav ||
              widget.onOpenContributorJoin != null) ...[
            const SizedBox(height: 20),
            const Text(
              'WebDAV Invite & Contributor Mode',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 8),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (_providerType == FamilyCloudProviderType.webDav) ...[
                      FilledButton.tonalIcon(
                        key: const ValueKey('cloud-generate-invite-btn'),
                        onPressed: _generateInvite,
                        icon: const Icon(Icons.qr_code_2_rounded),
                        label: const Text('Generate WebDAV Family Invite Link'),
                      ),
                      if (_generatedInvite != null) ...[
                        const SizedBox(height: 12),
                        Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: const Color(0xFFF1F5F9),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: SelectableText(
                            _generatedInvite!,
                            style: const TextStyle(
                              fontFamily: 'monospace',
                              fontSize: 12,
                            ),
                          ),
                        ),
                        const SizedBox(height: 10),
                        Row(
                          children: [
                            Expanded(
                              child: OutlinedButton.icon(
                                onPressed: () {
                                  Clipboard.setData(
                                    ClipboardData(text: _generatedInvite!),
                                  );
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    const SnackBar(
                                      content: Text('Family Invite copied!'),
                                    ),
                                  );
                                },
                                icon: const Icon(Icons.copy_rounded),
                                label: const Text('Copy Invite'),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: FilledButton.icon(
                                onPressed: () {
                                  SharePlus.instance.share(
                                    ShareParams(
                                      text:
                                          'Join our Your Tiny Syllabus family folder (free for contributors):\n$_generatedInvite',
                                      subject:
                                          'Your Tiny Syllabus Family Invite',
                                    ),
                                  );
                                },
                                icon: const Icon(Icons.share_rounded),
                                label: const Text('Share'),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ],
                    if (widget.onOpenContributorJoin != null) ...[
                      if (_providerType == FamilyCloudProviderType.webDav)
                        const Divider(height: 28),
                      OutlinedButton.icon(
                        key: const ValueKey('cloud-join-contributor-btn'),
                        onPressed: widget.onOpenContributorJoin,
                        icon: const Icon(Icons.group_add_rounded),
                        label: const Text('Switch to Invited Member Mode'),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildGoogleOAuthCard() {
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
                              : 'Connected to Google Drive')
                          : 'Connect with Google OAuth',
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
          // Clear Permission & Scope Notes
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
                  'Permissions & Scopes Requested',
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
              onPressed: _signingIn ? null : _signInWithGoogleAndProvision,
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
                _signingIn
                    ? 'Signing in & setting up folders...'
                    : 'Sign in with Google',
              ),
            )
          else
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton.tonalIcon(
                  key: const ValueKey('google-oauth-provision-btn'),
                  onPressed: _signingIn
                      ? null
                      : () => _provisionGoogleFamilyFolders(),
                  icon: const Icon(Icons.create_new_folder_rounded, size: 18),
                  label: const Text('Sync / Provision Folders'),
                ),
                OutlinedButton.icon(
                  key: const ValueKey('google-oauth-signout-btn'),
                  onPressed: _signOutGoogle,
                  icon: const Icon(Icons.logout_rounded, size: 18),
                  label: const Text('Sign Out'),
                ),
              ],
            ),
        ],
      ),
    );
  }
}

/// Modal dialog for inviting a collaborator to a child's folder by email.
class _ShareChildByEmailDialog extends StatefulWidget {
  const _ShareChildByEmailDialog({
    required this.childName,
    required this.folderName,
    required this.providerName,
  });

  final String childName;
  final String folderName;
  final String providerName;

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
      title: Text('Invite Collaborator for ${widget.childName}'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Grants invite-only collaborator access on "${widget.folderName}" (${widget.providerName}). Never creates public-write links.',
              style: const TextStyle(fontSize: 12, color: StorybookColors.inkSecondary),
            ),
            const SizedBox(height: 12),
            TextField(
              key: const ValueKey('email-share-input'),
              controller: _emailCtrl,
              keyboardType: TextInputType.emailAddress,
              autofocus: true,
              decoration: const InputDecoration(
                labelText: 'Family member Google email',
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
          child: const Text('Send Invite'),
        ),
      ],
    );
  }
}

/// Modal dialog for linking a child's invite-only Family Cloud folder.
class _LinkChildFolderDialog extends StatefulWidget {
  const _LinkChildFolderDialog({
    required this.profile,
    required this.providerType,
    required this.existing,
    required this.defaultName,
    required this.accountEmailHint,
  });

  final KidProfile profile;
  final FamilyCloudProviderType providerType;
  final ChildCloudFolderLink? existing;
  final String defaultName;
  final String accountEmailHint;

  @override
  State<_LinkChildFolderDialog> createState() => _LinkChildFolderDialogState();
}

class _LinkChildFolderDialogState extends State<_LinkChildFolderDialog> {
  late final TextEditingController _urlCtrl;
  late final TextEditingController _folderNameCtrl;
  String? _dialogError;

  @override
  void initState() {
    super.initState();
    _urlCtrl = TextEditingController(
      text: widget.existing?.folderShareUrl ?? '',
    );
    _folderNameCtrl = TextEditingController(
      text: widget.existing?.folderName ?? widget.defaultName,
    );
  }

  @override
  void dispose() {
    _urlCtrl.dispose();
    _folderNameCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final providerType = widget.providerType;
    final profile = widget.profile;
    return AlertDialog(
      title: Text('Link ${providerType.displayName} Folder for ${profile.name}'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Create or select a dedicated folder named "${widget.defaultName}" shared ONLY with invited family collaborators (never public-write).',
              style: const TextStyle(fontSize: 12, color: StorybookColors.inkSecondary),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _folderNameCtrl,
              decoration: const InputDecoration(
                labelText: 'Folder Name',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              key: ValueKey('child-folder-url-${profile.id}'),
              controller: _urlCtrl,
              keyboardType: TextInputType.url,
              decoration: InputDecoration(
                labelText: '${providerType.displayName} Invite-Only Folder URL',
                hintText: switch (providerType) {
                  FamilyCloudProviderType.googleDrive =>
                    'https://drive.google.com/drive/folders/abc123',
                  FamilyCloudProviderType.iCloudDrive =>
                    'https://www.icloud.com/iclouddrive/folder123',
                  FamilyCloudProviderType.oneDrive =>
                    'https://onedrive.live.com/?id=folder123',
                  FamilyCloudProviderType.webDav =>
                    'https://cloud.example.com/dav/child/',
                },
                border: const OutlineInputBorder(),
              ),
            ),
            if (_dialogError != null) ...[
              const SizedBox(height: 8),
              Text(
                _dialogError!,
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
          key: ValueKey('save-child-folder-${profile.id}'),
          onPressed: () {
            final rawUrl = _urlCtrl.text.trim();
            try {
              ChildCloudFolderLink.validateInviteOnlyFolderUrl(
                rawUrl,
                providerType,
              );
            } catch (err) {
              setState(() {
                _dialogError =
                    err is FormatException ? err.message : err.toString();
              });
              return;
            }
            final folderId = ChildFolderInviteLink.extractFolderIdFromUrl(
              rawUrl,
              providerType,
            );
            Navigator.of(context).pop(
              ChildCloudFolderLink(
                profileId: profile.id,
                childName: profile.name,
                provider: providerType,
                folderId: folderId,
                folderName: _folderNameCtrl.text.trim().isEmpty
                    ? widget.defaultName
                    : _folderNameCtrl.text.trim(),
                folderShareUrl: rawUrl,
                accountEmailHint: widget.accountEmailHint,
                connectedAt: DateTime.now().toUtc(),
              ),
            );
          },
          child: const Text('Link Folder'),
        ),
      ],
    );
  }
}
