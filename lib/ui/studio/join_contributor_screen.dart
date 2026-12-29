import 'package:flutter/material.dart';

import '../../services/family_cloud/cloud_drive_providers.dart';
import '../../services/family_cloud/family_cloud_models.dart';
import '../../services/family_cloud/family_cloud_provider.dart';
import '../../services/family_cloud/google_drive_oauth_service.dart';
import '../../services/family_cloud/webdav_family_cloud_provider.dart';
import '../theme/storybook_theme.dart';

/// Invited Member onboarding screen:
/// 1. Sign in with Google OAuth to auto-discover invite-only child folders
///    (`YourTinySyllabus - <Child>`) shared with the contributor's email.
/// 2. Or paste a fallback `yourtinysyllabus://invite?folder=...` deep link,
///    iCloud/OneDrive shared folder link, or legacy `ytsfamily://join` invite.
class JoinContributorScreen extends StatefulWidget {
  const JoinContributorScreen({
    super.key,
    required this.onJoined,
    this.onJoinedChildFolder,
    this.onJoinedChildFolders,
    this.initialInviteLink,
    this.providerFactory,
    this.googleOAuthService,
  });

  final void Function(FamilyInvitePayload invite) onJoined;
  final void Function(
    ChildCloudFolderLink folderLink, {
    required String bearerToken,
  })? onJoinedChildFolder;
  final void Function(
    List<ChildCloudFolderLink> folderLinks, {
    required String bearerToken,
    String refreshToken,
    DateTime? tokenExpiresAt,
    String accountEmail,
  })? onJoinedChildFolders;
  final String? initialInviteLink;
  final FamilyCloudProvider Function(FamilyCloudConfig config)? providerFactory;
  final GoogleDriveOAuthService? googleOAuthService;

  @override
  State<JoinContributorScreen> createState() => _JoinContributorScreenState();
}

class _JoinContributorScreenState extends State<JoinContributorScreen> {
  late final GoogleDriveOAuthService _oauthService;
  late final bool _ownsOAuthService;

  final TextEditingController _inviteController = TextEditingController();
  final TextEditingController _accountEmailController = TextEditingController();

  bool _connecting = false;
  bool _signingInGoogle = false;
  String? _errorText;
  String? _infoText;
  FamilyInvitePayload? _previewLegacyInvite;
  ChildFolderInviteLink? _previewFolderInvite;

  GoogleOAuthSession? _googleSession;
  List<ChildCloudFolderLink> _discoveredFolders = const <ChildCloudFolderLink>[];
  Set<String> _selectedDiscoveredIds = <String>{};

  @override
  void initState() {
    super.initState();
    _ownsOAuthService = widget.googleOAuthService == null;
    _oauthService = widget.googleOAuthService ?? GoogleDriveOAuthService();

    final initial = widget.initialInviteLink?.trim();
    if (initial != null && initial.isNotEmpty) {
      _inviteController.text = initial;
      _parsePreview(initial, notify: false);
    }
  }

  @override
  void dispose() {
    if (_ownsOAuthService) {
      _oauthService.dispose();
    }
    _inviteController.dispose();
    _accountEmailController.dispose();
    super.dispose();
  }

  void _disposeProvider(FamilyCloudProvider provider) {
    if (provider is WebDavFamilyCloudProvider) provider.dispose();
    if (provider is GoogleDriveFamilyCloudProvider) provider.dispose();
    if (provider is OneDriveFamilyCloudProvider) provider.dispose();
  }

  void _parsePreview(String raw, {bool notify = true}) {
    void update(VoidCallback fn) {
      if (notify && mounted) {
        setState(fn);
      } else {
        fn();
      }
    }

    final trimmed = raw.trim();
    if (trimmed.isEmpty) {
      update(() {
        _previewLegacyInvite = null;
        _previewFolderInvite = null;
        _errorText = null;
      });
      return;
    }

    if (trimmed.startsWith('ytsfamily://') ||
        (!trimmed.startsWith('http') &&
            !trimmed.startsWith('yourtinysyllabus://') &&
            !trimmed.startsWith('icloud://'))) {
      try {
        final parsed = FamilyInvitePayload.decode(trimmed);
        update(() {
          _previewLegacyInvite = parsed;
          _previewFolderInvite = null;
          _errorText = null;
        });
        return;
      } catch (_) {}
    }

    try {
      final parsedFolder = ChildFolderInviteLink.parse(trimmed);
      update(() {
        _previewFolderInvite = parsedFolder;
        _previewLegacyInvite = null;
        _errorText = null;
      });
    } catch (err) {
      update(() {
        _previewFolderInvite = null;
        _previewLegacyInvite = null;
        _errorText = err is FormatException ? err.message : err.toString();
      });
    }
  }

  Future<void> _signInWithGoogleAndDiscover() async {
    if (_signingInGoogle) return;
    setState(() {
      _signingInGoogle = true;
      _errorText = null;
      _infoText = null;
    });

    try {
      final session = await _oauthService.signIn();
      if (!mounted) return;
      final cfg = FamilyCloudConfig(
        enabled: true,
        providerType: FamilyCloudProviderType.googleDrive,
        accountEmailHint: session.email,
        bearerToken: session.accessToken,
        oauthRefreshToken: session.refreshToken,
        oauthTokenExpiresAt: session.expiresAt,
        oauthScopes: session.scopes,
      );
      final provider = widget.providerFactory != null
          ? widget.providerFactory!(cfg)
          : FamilyCloudProviderFactory.create(cfg);

      List<ChildCloudFolderLink> discovered = const [];
      try {
        if (provider is FamilyDriveProvisioningAndSharingProvider) {
          discovered = await provider.discoverSharedChildFolders(
            accountEmailHint: session.email,
          );
        }
      } finally {
        _disposeProvider(provider);
      }

      if (!mounted) return;
      setState(() {
        _googleSession = session;
        _discoveredFolders = discovered;
        _selectedDiscoveredIds =
            discovered.map((f) => f.folderId).toSet();
        _infoText = discovered.isNotEmpty
            ? 'Signed in as ${session.email}. Found ${discovered.length} shared child folder(s)!'
            : 'Signed in as ${session.email}. No shared "YourTinySyllabus - <Child>" folders found yet — paste a fallback invite link below if needed.';
      });
    } on GoogleOAuthException catch (err) {
      if (!mounted) return;
      setState(() {
        _errorText = err.message;
      });
    } catch (err) {
      if (!mounted) return;
      setState(() {
        _errorText = 'Could not sign in with Google: $err';
      });
    } finally {
      if (mounted) {
        setState(() => _signingInGoogle = false);
      }
    }
  }

  void _openWithDiscoveredFolders() {
    final session = _googleSession;
    if (session == null) return;
    final selected = _discoveredFolders
        .where((f) => _selectedDiscoveredIds.contains(f.folderId))
        .toList();
    if (selected.isEmpty) {
      setState(() => _errorText = 'Select at least one shared child folder.');
      return;
    }

    if (widget.onJoinedChildFolders != null) {
      widget.onJoinedChildFolders!(
        selected,
        bearerToken: session.accessToken,
        refreshToken: session.refreshToken,
        tokenExpiresAt: session.expiresAt,
        accountEmail: session.email,
      );
      return;
    }
    if (widget.onJoinedChildFolder != null) {
      widget.onJoinedChildFolder!(
        selected.first,
        bearerToken: session.accessToken,
      );
      return;
    }
    widget.onJoined(
      FamilyInvitePayload(
        endpointUrl: selected.first.folderShareUrl,
        bearerToken: session.accessToken,
        familyName: selected.first.folderName,
        kids: selected
            .map((f) => FamilyKidRosterEntry(id: f.profileId, name: f.childName))
            .toList(),
      ),
    );
  }

  Future<void> _joinFromFallbackLink() async {
    final raw = _inviteController.text.trim();
    if (raw.isEmpty) {
      setState(() => _errorText = 'Sign in with Google above or paste a fallback invite link.');
      return;
    }

    // 1. Legacy WebDAV / embedded invite payload (`ytsfamily://join?v=1&d=...`)
    if (raw.startsWith('ytsfamily://') ||
        (!raw.startsWith('http') &&
            !raw.startsWith('yourtinysyllabus://') &&
            !raw.startsWith('icloud://'))) {
      FamilyInvitePayload invite;
      try {
        invite = FamilyInvitePayload.decode(raw);
      } catch (err) {
        setState(() => _errorText = 'Invalid Family Invite link: $err');
        return;
      }

      setState(() {
        _connecting = true;
        _errorText = null;
      });

      var mergedKids = invite.kids;
      try {
        final cfg = invite.toCloudConfig();
        final provider = widget.providerFactory != null
            ? widget.providerFactory!(cfg)
            : WebDavFamilyCloudProvider(config: cfg);
        final remoteRoster = await provider.downloadRoster();
        _disposeProvider(provider);
        if (remoteRoster.isNotEmpty) {
          mergedKids = remoteRoster;
        }
      } catch (_) {}

      if (!mounted) return;
      setState(() => _connecting = false);

      widget.onJoined(
        FamilyInvitePayload(
          endpointUrl: invite.endpointUrl,
          username: invite.username,
          password: invite.password,
          bearerToken: invite.bearerToken,
          familyName: invite.familyName,
          kids: mergedKids,
          version: invite.version,
        ),
      );
      return;
    }

    // 2. Per-child Cloud Drive folder link or `yourtinysyllabus://invite?folder=...`
    ChildFolderInviteLink folderInvite;
    try {
      folderInvite = ChildFolderInviteLink.parse(raw);
    } catch (err) {
      setState(() {
        _errorText = err is FormatException ? err.message : err.toString();
      });
      return;
    }

    final googleSession = _googleSession;
    final email = googleSession?.email.isNotEmpty == true
        ? googleSession!.email
        : _accountEmailController.text.trim();
    final token = googleSession?.accessToken ?? '';

    if (folderInvite.provider == FamilyCloudProviderType.googleDrive &&
        googleSession == null) {
      setState(() {
        _errorText =
            'Sign in with Google above using your invited Google account to connect this Google Drive folder.';
      });
      return;
    }

    if (folderInvite.provider == FamilyCloudProviderType.oneDrive &&
        email.isEmpty) {
      setState(() {
        _errorText =
            'Enter your invited OneDrive email address to connect this folder.';
      });
      return;
    }

    final folderLink = folderInvite.toFolderLink(accountEmailHint: email);
    if (widget.onJoinedChildFolders != null && googleSession != null) {
      widget.onJoinedChildFolders!(
        [folderLink],
        bearerToken: googleSession.accessToken,
        refreshToken: googleSession.refreshToken,
        tokenExpiresAt: googleSession.expiresAt,
        accountEmail: googleSession.email,
      );
      return;
    }
    if (widget.onJoinedChildFolder != null) {
      widget.onJoinedChildFolder!(folderLink, bearerToken: token);
      return;
    }

    widget.onJoined(
      FamilyInvitePayload(
        endpointUrl: folderLink.folderShareUrl,
        bearerToken: token,
        familyName: folderLink.folderName,
        kids: [
          FamilyKidRosterEntry(
            id: folderLink.profileId,
            name: folderLink.childName,
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final showNonGoogleEmailField = _previewFolderInvite != null &&
        _previewFolderInvite!.provider != FamilyCloudProviderType.googleDrive;

    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'Invited Member Setup',
          style: TextStyle(fontWeight: FontWeight.w800),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: const Color(0xFFDCFCE7),
              borderRadius: BorderRadius.circular(16),
            ),
            child: const Row(
              children: [
                Icon(
                  Icons.volunteer_activism_rounded,
                  color: Color(0xFF15803D),
                  size: 30,
                ),
                SizedBox(width: 12),
                Expanded(
                  child: Text(
                    '100% Free for Invited Family! Photos and videos upload straight into the child\'s private cloud folder — never through our servers.',
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: Color(0xFF14532D),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),

          // 1. Recommended Google OAuth + Auto-Discovery
          const Text(
            'Sign in with Google (Auto-Discover Shared Folders)',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 6),
          const Text(
            'If a parent invited your Google email, sign in to find every shared "YourTinySyllabus - <Child>" folder automatically.',
            style: TextStyle(fontSize: 13, color: StorybookColors.inkSecondary),
          ),
          const SizedBox(height: 10),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: StorybookColors.paperSageTint,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Permissions & Scopes',
                          style: TextStyle(
                            fontWeight: FontWeight.w800,
                            fontSize: 12,
                            color: Color(0xFF312E81),
                          ),
                        ),
                        const SizedBox(height: 4),
                        ...GoogleDriveOAuthConfig.scopeNotes.map(
                          (n) => Padding(
                            padding: const EdgeInsets.only(bottom: 3),
                            child: Text(
                              '• ${n.title}',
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
                  FilledButton.icon(
                    key: const ValueKey('contributor-google-signin-btn'),
                    onPressed:
                        _signingInGoogle ? null : _signInWithGoogleAndDiscover,
                    icon: _signingInGoogle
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
                      _signingInGoogle
                          ? 'Signing in & finding shared folders...'
                          : _googleSession != null
                              ? 'Refresh Shared Folders (${_googleSession!.email})'
                              : 'Sign in with Google & Find Shared Folders',
                    ),
                  ),
                  if (_discoveredFolders.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    const Text(
                      'Shared Child Folders Found:',
                      style: TextStyle(fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: 6),
                    ..._discoveredFolders.map((folder) {
                      final checked =
                          _selectedDiscoveredIds.contains(folder.folderId);
                      return CheckboxListTile(
                        key: ValueKey('discovered-folder-${folder.folderId}'),
                        contentPadding: EdgeInsets.zero,
                        dense: true,
                        value: checked,
                        title: Text(
                          folder.folderName,
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                        subtitle: Text('Child: ${folder.childName}'),
                        onChanged: (v) {
                          setState(() {
                            if (v == true) {
                              _selectedDiscoveredIds.add(folder.folderId);
                            } else {
                              _selectedDiscoveredIds.remove(folder.folderId);
                            }
                          });
                        },
                      );
                    }),
                    const SizedBox(height: 8),
                    FilledButton.tonalIcon(
                      key: const ValueKey('contributor-open-discovered-btn'),
                      onPressed: _openWithDiscoveredFolders,
                      icon: const Icon(Icons.check_circle_rounded),
                      label: const Text('Open Contributor Studio (Free)'),
                    ),
                  ],
                ],
              ),
            ),
          ),

          if (_infoText != null) ...[
            const SizedBox(height: 10),
            Text(
              _infoText!,
              key: const ValueKey('contributor-info-text'),
              style: const TextStyle(
                color: Color(0xFF15803D),
                fontWeight: FontWeight.w600,
              ),
            ),
          ],

          const SizedBox(height: 24),
          const Text(
            'Or Paste a Fallback Invite / Deep Link',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 6),
          const Text(
            'Supports yourtinysyllabus://invite?folder=... links, invite-only iCloud Drive / OneDrive / Google Drive folder links, or WebDAV ytsfamily:// invites.',
            style: TextStyle(fontSize: 13, color: StorybookColors.inkSecondary),
          ),
          const SizedBox(height: 12),
          TextField(
            key: const ValueKey('contributor-invite-input'),
            controller: _inviteController,
            maxLines: 3,
            onChanged: _parsePreview,
            decoration: const InputDecoration(
              hintText:
                  'yourtinysyllabus://invite?folder=https://drive.google.com/drive/folders/...',
              border: OutlineInputBorder(),
            ),
          ),
          if (_previewFolderInvite != null) ...[
            const SizedBox(height: 12),
            Card(
              color: StorybookColors.paperSageTint,
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Icon(
                          Icons.lock_rounded,
                          size: 18,
                          color: Color(0xFF312E81),
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            '${_previewFolderInvite!.provider.displayName} · Invite-Only Collaborator Folder',
                            style: const TextStyle(
                              fontWeight: FontWeight.w800,
                              color: Color(0xFF312E81),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      _previewFolderInvite!.folderName.isNotEmpty
                          ? _previewFolderInvite!.folderName
                          : 'Shared Family Folder',
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                    if (_previewFolderInvite!.childName.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Chip(
                        label: Text('For ${_previewFolderInvite!.childName}'),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ],
          if (_previewLegacyInvite != null) ...[
            const SizedBox(height: 12),
            Card(
              color: StorybookColors.paperSageTint,
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Ready to join: ${_previewLegacyInvite!.familyName}',
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        color: Color(0xFF312E81),
                      ),
                    ),
                    if (_previewLegacyInvite!.kids.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        children: _previewLegacyInvite!.kids
                            .map(
                              (k) => Chip(
                                label: Text('${k.avatar} ${k.name}'),
                              ),
                            )
                            .toList(),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ],
          if (showNonGoogleEmailField) ...[
            const SizedBox(height: 12),
            TextField(
              key: const ValueKey('contributor-cloud-account-email'),
              controller: _accountEmailController,
              keyboardType: TextInputType.emailAddress,
              decoration: InputDecoration(
                labelText:
                    'Invited ${_previewFolderInvite!.provider.displayName} Email',
                hintText: 'grandma@example.com',
                border: const OutlineInputBorder(),
              ),
            ),
          ],
          if (_errorText != null) ...[
            const SizedBox(height: 10),
            Text(
              _errorText!,
              key: const ValueKey('contributor-join-error'),
              style: const TextStyle(
                color: Color(0xFFDC2626),
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
          const SizedBox(height: 16),
          FilledButton.icon(
            key: const ValueKey('contributor-join-submit-btn'),
            onPressed: _connecting ? null : _joinFromFallbackLink,
            icon: const Icon(Icons.group_add_rounded),
            label: Text(
              _connecting
                  ? 'Connecting...'
                  : 'Connect Using Invite Link (Free)',
            ),
            style: FilledButton.styleFrom(
              padding: const EdgeInsets.symmetric(vertical: 16),
              textStyle: const TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
