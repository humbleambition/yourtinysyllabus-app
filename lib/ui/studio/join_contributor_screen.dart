import 'package:flutter/material.dart';

import '../../services/family_cloud/family_cloud_models.dart';
import '../../services/family_cloud/family_cloud_provider.dart';
import '../../services/family_cloud/webdav_family_cloud_provider.dart';

/// Invited Member onboarding screen: remote parents or relatives paste a
/// child-specific cloud folder link, a `yourtinysyllabus://invite?folder=...`
/// deep link, or a legacy `ytsfamily://join?v=1&d=...` invite to enter
/// Contributor Studio with zero middleman servers.
class JoinContributorScreen extends StatefulWidget {
  const JoinContributorScreen({
    super.key,
    required this.onJoined,
    this.onJoinedChildFolder,
    this.initialInviteLink,
    this.providerFactory,
  });

  final void Function(FamilyInvitePayload invite) onJoined;
  final void Function(
    ChildCloudFolderLink folderLink, {
    required String bearerToken,
  })? onJoinedChildFolder;
  final String? initialInviteLink;
  final FamilyCloudProvider Function(FamilyCloudConfig config)? providerFactory;

  @override
  State<JoinContributorScreen> createState() => _JoinContributorScreenState();
}

class _JoinContributorScreenState extends State<JoinContributorScreen> {
  final TextEditingController _inviteController = TextEditingController();
  final TextEditingController _accountEmailController = TextEditingController();
  final TextEditingController _tokenController = TextEditingController();

  bool _connecting = false;
  String? _errorText;
  FamilyInvitePayload? _previewLegacyInvite;
  ChildFolderInviteLink? _previewFolderInvite;

  @override
  void initState() {
    super.initState();
    final initial = widget.initialInviteLink?.trim();
    if (initial != null && initial.isNotEmpty) {
      _inviteController.text = initial;
      _parsePreview(initial, notify: false);
    }
  }

  @override
  void dispose() {
    _inviteController.dispose();
    _accountEmailController.dispose();
    _tokenController.dispose();
    super.dispose();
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

  Future<void> _joinNow() async {
    final raw = _inviteController.text.trim();
    if (raw.isEmpty) {
      setState(() => _errorText = 'Paste your family invite or folder link.');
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
        if (provider is WebDavFamilyCloudProvider) {
          provider.dispose();
        }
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

    final requiresCloudAuth =
        folderInvite.provider == FamilyCloudProviderType.googleDrive ||
            folderInvite.provider == FamilyCloudProviderType.oneDrive;
    final token = _tokenController.text.trim();
    final email = _accountEmailController.text.trim();
    if (requiresCloudAuth && email.isEmpty && token.isEmpty) {
      setState(() {
        _errorText =
            'Sign in with your invited ${folderInvite.provider.displayName} account (enter your invited email or access token).';
      });
      return;
    }

    final folderLink = folderInvite.toFolderLink(accountEmailHint: email);
    if (widget.onJoinedChildFolder != null) {
      widget.onJoinedChildFolder!(folderLink, bearerToken: token);
      return;
    }

    // Fallback bridge if caller only supplied legacy onJoined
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
    final showCloudAccountFields = _previewFolderInvite != null;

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
                Icon(Icons.volunteer_activism_rounded,
                    color: Color(0xFF15803D), size: 30),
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
          const Text(
            'Paste Your Invite or Cloud Folder Link',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 6),
          const Text(
            'Supports yourtinysyllabus://invite?folder=... links, invite-only Google Drive / iCloud Drive / OneDrive folder links, or legacy ytsfamily:// invites.',
            style: TextStyle(fontSize: 13, color: Color(0xFF475569)),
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
              color: const Color(0xFFEEF2FF),
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Icon(Icons.lock_rounded,
                            size: 18, color: Color(0xFF312E81)),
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
              color: const Color(0xFFEEF2FF),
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
          if (showCloudAccountFields) ...[
            const SizedBox(height: 16),
            Text(
              'Authenticate with Your Invited ${_previewFolderInvite!.provider.displayName} Account',
              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 6),
            const Text(
              'Only explicitly invited collaborators can upload clips (no public-write links).',
              style: TextStyle(fontSize: 12, color: Color(0xFF475569)),
            ),
            const SizedBox(height: 10),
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
            const SizedBox(height: 10),
            TextField(
              key: const ValueKey('contributor-cloud-token'),
              controller: _tokenController,
              obscureText: true,
              decoration: const InputDecoration(
                labelText: 'Cloud Access Token (if connecting directly)',
                border: OutlineInputBorder(),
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
          const SizedBox(height: 20),
          FilledButton.icon(
            key: const ValueKey('contributor-join-submit-btn'),
            onPressed: _connecting ? null : _joinNow,
            icon: const Icon(Icons.group_add_rounded),
            label: Text(
              _connecting ? 'Connecting...' : 'Open Contributor Studio (Free)',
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
