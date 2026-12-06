import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';

import '../../models/app_settings.dart';
import '../../services/family_cloud/family_cloud_models.dart';
import '../../services/family_cloud/family_cloud_provider.dart';
import '../../services/family_cloud/webdav_family_cloud_provider.dart';

/// Locked Parent Gate screen for configuring "Bring Your Own Family Cloud"
/// (private HTTPS/WebDAV folder) and sharing a compact Family Invite Link with
/// remote parents or grandparents.
class FamilyCloudScreen extends StatefulWidget {
  const FamilyCloudScreen({
    super.key,
    required this.settings,
    required this.onSettingsChanged,
    this.onSyncNow,
    this.providerFactory,
    this.onOpenContributorJoin,
    this.isFamilyPro = true,
    this.onOpenPaywall,
  });

  final AppSettings settings;
  final void Function(AppSettings updated) onSettingsChanged;
  final Future<FamilySyncResult?> Function()? onSyncNow;
  final FamilyCloudProvider Function(FamilyCloudConfig config)? providerFactory;
  final VoidCallback? onOpenContributorJoin;
  final bool isFamilyPro;
  final VoidCallback? onOpenPaywall;

  @override
  State<FamilyCloudScreen> createState() => _FamilyCloudScreenState();
}

class _FamilyCloudScreenState extends State<FamilyCloudScreen> {
  late TextEditingController _familyNameController;
  late TextEditingController _urlController;
  late TextEditingController _usernameController;
  late TextEditingController _passwordController;
  late TextEditingController _tokenController;
  late bool _enabled;
  late bool _wifiOnly;
  late bool _autoOffload;

  bool _testing = false;
  bool _syncing = false;
  String? _statusMessage;
  bool _statusIsError = false;
  String? _generatedInvite;

  @override
  void initState() {
    super.initState();
    final cfg = widget.settings.familyCloudConfig;
    _familyNameController = TextEditingController(text: cfg.familyName);
    _urlController = TextEditingController(text: cfg.endpointUrl);
    _usernameController = TextEditingController(text: cfg.username);
    _passwordController = TextEditingController(text: cfg.password);
    _tokenController = TextEditingController(text: cfg.bearerToken);
    _enabled = cfg.enabled;
    _wifiOnly = cfg.wifiOnly;
    _autoOffload = widget.settings.autoOffloadBucket2;
  }

  @override
  void dispose() {
    _familyNameController.dispose();
    _urlController.dispose();
    _usernameController.dispose();
    _passwordController.dispose();
    _tokenController.dispose();
    super.dispose();
  }

  FamilyCloudConfig _currentConfig() {
    return FamilyCloudConfig(
      enabled: _enabled,
      endpointUrl: _urlController.text.trim(),
      username: _usernameController.text.trim(),
      password: _passwordController.text,
      bearerToken: _tokenController.text.trim(),
      familyName: _familyNameController.text.trim().isEmpty
          ? 'Our Family Folder'
          : _familyNameController.text.trim(),
      wifiOnly: _wifiOnly,
    );
  }

  void _saveConfig() {
    final cfg = _currentConfig();
    if (cfg.enabled && cfg.endpointUrl.isNotEmpty) {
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
    widget.onSettingsChanged(
      widget.settings.copyWith(
        familyCloudConfig: cfg,
        autoOffloadBucket2: _autoOffload,
      ),
    );
    setState(() {
      _statusMessage = 'Family Cloud settings saved.';
      _statusIsError = false;
    });
  }

  Future<void> _testConnection() async {
    final cfg = _currentConfig();
    try {
      FamilyInvitePayload.validateEndpointUri(cfg.endpointUrl);
    } catch (err) {
      setState(() {
        _statusMessage = err.toString();
        _statusIsError = true;
      });
      return;
    }

    setState(() {
      _testing = true;
      _statusMessage = null;
    });

    final provider = widget.providerFactory != null
        ? widget.providerFactory!(cfg)
        : WebDavFamilyCloudProvider(config: cfg);

    final ok = await provider.testConnection();
    if (provider is WebDavFamilyCloudProvider) {
      provider.dispose();
    }
    if (!mounted) return;
    setState(() {
      _testing = false;
      _statusMessage = ok
          ? 'Connected! Ready to sync .ytscard bundles.'
          : 'Could not reach that WebDAV folder. Check URL and credentials.';
      _statusIsError = !ok;
    });
  }

  Future<void> _runSyncNow() async {
    if (widget.onSyncNow == null) return;
    _saveConfig();
    setState(() {
      _syncing = true;
      _statusMessage = null;
    });
    final result = await widget.onSyncNow!();
    if (!mounted) return;
    setState(() {
      _syncing = false;
      if (result == null) {
        _statusMessage = 'Enable Family Cloud with a valid HTTPS URL first.';
        _statusIsError = true;
      } else if (result.skippedDueToOffline) {
        _statusMessage = 'Waiting for Wi-Fi connection to sync.';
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
          if (!widget.isFamilyPro)
            Card(
              color: const Color(0xFFEEF2FF),
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Row(
                  children: [
                    const Icon(Icons.workspace_premium_rounded,
                        color: Color(0xFF4F46E5), size: 32),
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
                            'Sync across iOS & Android and invite remote grandparents (free for them!).',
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
          const Text(
            'Bring Your Own Family Cloud',
            style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 4),
          const Text(
            'Connect your own private HTTPS/WebDAV folder (Nextcloud, pCloud, Synology, or WebDAV). Zero company servers, zero third-party OAuth logins, and equal publishing rights for every invited family member.',
            style: TextStyle(fontSize: 13, color: Color(0xFF475569)),
          ),
          const SizedBox(height: 12),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Enable Family Cloud Sync'),
                    subtitle: const Text('Sync .ytscard bundles across iOS & Android'),
                    value: _enabled,
                    onChanged: (v) => setState(() => _enabled = v),
                  ),
                  const SizedBox(height: 8),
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
                      labelText: 'Bearer Token (optional, instead of user/pass)',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 8),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Sync on Wi-Fi Only'),
                    subtitle: const Text('Saves mobile data for video bundles'),
                    value: _wifiOnly,
                    onChanged: (v) => setState(() => _wifiOnly = v),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Auto-Offload Bucket 2 When Near Cap'),
                    subtitle: const Text(
                      'Safely removes oldest cloud-backed local cards so new family cards always fit',
                    ),
                    value: _autoOffload,
                    onChanged: (v) => setState(() => _autoOffload = v),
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
          const Text(
            'Invite Remote Family (Free Contributor Mode)',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 6),
          const Text(
            'Grandparents and remote parents can join on iOS or Android for free — no account or login needed. They paste this invite to send photo/video cards straight to the shared family folder.',
            style: TextStyle(fontSize: 13, color: Color(0xFF475569)),
          ),
          const SizedBox(height: 10),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  FilledButton.tonalIcon(
                    key: const ValueKey('cloud-generate-invite-btn'),
                    onPressed: _generateInvite,
                    icon: const Icon(Icons.qr_code_2_rounded),
                    label: const Text('Generate Family Invite Link'),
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
                                  subject: 'Your Tiny Syllabus Family Invite',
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
                  if (widget.onOpenContributorJoin != null) ...[
                    const Divider(height: 28),
                    OutlinedButton.icon(
                      key: const ValueKey('cloud-join-contributor-btn'),
                      onPressed: widget.onOpenContributorJoin,
                      icon: const Icon(Icons.group_add_rounded),
                      label: const Text('Join as Family Contributor Instead'),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
