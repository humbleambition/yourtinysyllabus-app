import 'package:flutter/material.dart';

import '../../services/family_cloud/family_cloud_models.dart';
import '../../services/family_cloud/family_cloud_provider.dart';
import '../../services/family_cloud/webdav_family_cloud_provider.dart';

/// Free Contributor Mode join screen: remote parents or grandparents paste a
/// Family Invite Link (`ytsfamily://join?v=1&d=...`) to connect directly to
/// the family's private cloud folder with zero accounts or logins.
class JoinContributorScreen extends StatefulWidget {
  const JoinContributorScreen({
    super.key,
    required this.onJoined,
    this.providerFactory,
  });

  final void Function(FamilyInvitePayload invite) onJoined;
  final FamilyCloudProvider Function(FamilyCloudConfig config)? providerFactory;

  @override
  State<JoinContributorScreen> createState() => _JoinContributorScreenState();
}

class _JoinContributorScreenState extends State<JoinContributorScreen> {
  final TextEditingController _inviteController = TextEditingController();
  bool _connecting = false;
  String? _errorText;
  FamilyInvitePayload? _previewInvite;

  @override
  void dispose() {
    _inviteController.dispose();
    super.dispose();
  }

  void _parsePreview(String raw) {
    if (raw.trim().isEmpty) {
      setState(() {
        _previewInvite = null;
        _errorText = null;
      });
      return;
    }
    try {
      final parsed = FamilyInvitePayload.decode(raw);
      setState(() {
        _previewInvite = parsed;
        _errorText = null;
      });
    } catch (_) {
      setState(() {
        _previewInvite = null;
      });
    }
  }

  Future<void> _joinNow() async {
    FamilyInvitePayload invite;
    try {
      invite = FamilyInvitePayload.decode(_inviteController.text);
    } catch (err) {
      setState(() => _errorText = 'Invalid Family Invite link: $err');
      return;
    }

    setState(() {
      _connecting = true;
      _errorText = null;
    });

    // Try refreshing the latest kid roster from the shared folder if online;
    // gracefully fall back to the kid roster embedded in the invite link.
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
    } catch (_) {
      // Offline or roster not published yet — keep invite roster.
    }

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
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'Join as Family Contributor',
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
                    '100% Free for Remote Family! No account, no login, and no subscription needed to send photo & video cards.',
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
            'Paste your Family Invite Link',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 6),
          const Text(
            'Ask a parent to open Parent Zone → Studio → Family Cloud Sync and tap "Generate Family Invite Link".',
            style: TextStyle(fontSize: 13, color: Color(0xFF475569)),
          ),
          const SizedBox(height: 12),
          TextField(
            key: const ValueKey('contributor-invite-input'),
            controller: _inviteController,
            maxLines: 3,
            onChanged: _parsePreview,
            decoration: const InputDecoration(
              hintText: 'ytsfamily://join?v=1&d=...',
              border: OutlineInputBorder(),
            ),
          ),
          if (_previewInvite != null) ...[
            const SizedBox(height: 12),
            Card(
              color: const Color(0xFFEEF2FF),
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Ready to join: ${_previewInvite!.familyName}',
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        color: Color(0xFF312E81),
                      ),
                    ),
                    if (_previewInvite!.kids.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        children: _previewInvite!.kids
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
          if (_errorText != null) ...[
            const SizedBox(height: 10),
            Text(
              _errorText!,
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
              _connecting ? 'Connecting...' : 'Join Family Studio (Free)',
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
