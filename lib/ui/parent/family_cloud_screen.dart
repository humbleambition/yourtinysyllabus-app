import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';

import '../../models/app_settings.dart';
import '../../models/kid_profile.dart';
import '../../services/family_cloud/cloud_drive_providers.dart';
import '../../services/family_cloud/family_cloud_models.dart';
import '../../services/family_cloud/family_cloud_provider.dart';
import '../../services/family_cloud/webdav_family_cloud_provider.dart';

/// Locked Parent Gate screen for linking a private family cloud drive
/// (Google Drive, iCloud Drive, OneDrive, or private WebDAV), managing
/// invite-only per-child folders (`YourTinySyllabus - [ChildName]`), inviting
/// contributors, and configuring family card playback cadence.
class FamilyCloudScreen extends StatefulWidget {
  const FamilyCloudScreen({
    super.key,
    required this.settings,
    required this.onSettingsChanged,
    this.onSyncNow,
    this.providerFactory,
    this.onOpenContributorJoin,
    this.isFamilyPro = true,
    this.isFamilyProResolver,
    this.onOpenPaywall,
  });

  final AppSettings settings;
  final void Function(AppSettings updated) onSettingsChanged;
  final Future<FamilySyncResult?> Function()? onSyncNow;
  final FamilyCloudProvider Function(FamilyCloudConfig config)? providerFactory;
  final VoidCallback? onOpenContributorJoin;
  final bool isFamilyPro;
  final bool Function()? isFamilyProResolver;
  final VoidCallback? onOpenPaywall;

  @override
  State<FamilyCloudScreen> createState() => _FamilyCloudScreenState();
}

class _FamilyCloudScreenState extends State<FamilyCloudScreen> {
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
    _accountEmailController = TextEditingController(text: cfg.accountEmailHint);
    _urlController = TextEditingController(text: cfg.endpointUrl);
    _usernameController = TextEditingController(text: cfg.username);
    _passwordController = TextEditingController(text: cfg.password);
    _tokenController = TextEditingController(text: cfg.bearerToken);
    _enabled = cfg.enabled;
    _providerType = cfg.providerType;
    _wifiOnly = cfg.wifiOnly;
    _autoOffload = widget.settings.autoOffloadBucket2;
    _childFolders = Map<String, ChildCloudFolderLink>.from(cfg.childFolders);
    _playbackSettings = widget.settings.familyPlaybackSettings;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    TickerMode.valuesOf(context);
  }

  @override
  void dispose() {
    _familyNameController.dispose();
    _accountEmailController.dispose();
    _urlController.dispose();
    _usernameController.dispose();
    _passwordController.dispose();
    _tokenController.dispose();
    super.dispose();
  }

  FamilyCloudConfig _currentConfig() {
    return FamilyCloudConfig(
      enabled: _enabled,
      providerType: _providerType,
      accountEmailHint: _accountEmailController.text.trim(),
      endpointUrl: _urlController.text.trim(),
      username: _usernameController.text.trim(),
      password: _passwordController.text,
      bearerToken: _tokenController.text.trim(),
      familyName: _familyNameController.text.trim().isEmpty
          ? 'Our Family Folder'
          : _familyNameController.text.trim(),
      wifiOnly: _wifiOnly,
      childFolders: _childFolders,
    );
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
    if (message != null) {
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
    final provider = widget.providerFactory != null
        ? widget.providerFactory!(cfg)
        : FamilyCloudProviderFactory.create(cfg, childFolder: firstChild);

    final ok = await provider.testConnection();
    if (provider is WebDavFamilyCloudProvider) provider.dispose();
    if (provider is GoogleDriveFamilyCloudProvider) provider.dispose();
    if (provider is OneDriveFamilyCloudProvider) provider.dispose();

    if (!mounted) return;
    setState(() {
      _testing = false;
      _statusMessage = ok
          ? 'Connected to ${_providerType.displayName}! Ready to sync directly.'
          : 'Could not reach ${_providerType.displayName}. Check credentials or folder link.';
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
            'Enable Family Cloud and link a folder or provider first.';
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
      final provider = widget.providerFactory != null
          ? widget.providerFactory!(cfg)
          : FamilyCloudProviderFactory.create(cfg);

      if (provider is ChildFolderCapableCloudProvider) {
        try {
          final created = await provider.createOrLinkChildFolder(
            profileId: profile.id,
            childName: profile.name,
            accountEmailHint: _accountEmailController.text.trim(),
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
          // Fall through to manual link dialog if API token is missing or rejected.
        } finally {
          if (provider is GoogleDriveFamilyCloudProvider) provider.dispose();
          if (provider is OneDriveFamilyCloudProvider) provider.dispose();
        }
      } else {
        if (provider is WebDavFamilyCloudProvider) provider.dispose();
      }
    }

    if (!mounted) return;
    await _showLinkChildFolderDialog(profile);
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
        accountEmailHint: _accountEmailController.text.trim(),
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
          'Copied invite link & deep link for ${link.childName}! Remember to add the relative as an invited collaborator in ${_providerType.displayName}.';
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
                      'Pulls new family clips on Wi-Fi into Bucket 2',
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
                  if (_providerType != FamilyCloudProviderType.webDav) ...[
                    TextField(
                      key: const ValueKey('cloud-account-email'),
                      controller: _accountEmailController,
                      keyboardType: TextInputType.emailAddress,
                      decoration: InputDecoration(
                        labelText:
                            'Managing Parent ${_providerType.displayName} Account',
                        hintText: switch (_providerType) {
                          FamilyCloudProviderType.googleDrive =>
                            'parent@gmail.com',
                          FamilyCloudProviderType.iCloudDrive =>
                            'parent@icloud.com',
                          FamilyCloudProviderType.oneDrive =>
                            'parent@outlook.com',
                          FamilyCloudProviderType.webDav => '',
                        },
                        border: const OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 12),
                  ],
                  if (_providerType == FamilyCloudProviderType.webDav ||
                      _providerType == FamilyCloudProviderType.iCloudDrive) ...[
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
                  TextField(
                    controller: _tokenController,
                    obscureText: true,
                    decoration: InputDecoration(
                      labelText: _providerType == FamilyCloudProviderType.webDav
                          ? 'Bearer Token (optional, instead of user/pass)'
                          : '${_providerType.displayName} Access Token (for direct API sync)',
                      border: const OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 8),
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
                    title: const Text('Auto-Offload Bucket 2 When Near Cap'),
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
            '2. Per-Child Profile Folders (Invite-Only)',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 4),
          const Text(
            'Create or link a dedicated folder per child (e.g. YourTinySyllabus - Leo). Share only with invited Google/Apple/Microsoft collaborator accounts — never public-write links.',
            style: TextStyle(fontSize: 13, color: Color(0xFF475569)),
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
                          Text(profile.avatar,
                              style: const TextStyle(fontSize: 24)),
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
                                      ? '${linked.folderName} · ${linked.provider.displayName} · Invite-Only'
                                      : 'Suggested folder: $defaultFolderName',
                                  style: const TextStyle(
                                    fontSize: 12,
                                    color: Color(0xFF475569),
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
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          OutlinedButton.icon(
                            key: ValueKey('link-child-folder-${profile.id}'),
                            onPressed: () =>
                                _autoCreateOrLinkChildFolder(profile),
                            icon: const Icon(Icons.create_new_folder_rounded,
                                size: 18),
                            label: Text(
                              linked != null
                                  ? 'Change Folder'
                                  : 'Create / Link Folder',
                            ),
                          ),
                          if (linked != null) ...[
                            FilledButton.icon(
                              key: ValueKey('invite-contributor-${profile.id}'),
                              onPressed: () => _copyChildInvite(linked),
                              icon: const Icon(Icons.person_add_alt_1_rounded,
                                  size: 18),
                              label: const Text('Invite Family Contributor'),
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

          const SizedBox(height: 20),
          const Text(
            'WebDAV Legacy Invite & Contributor Mode',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 8),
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
                      label: const Text('Switch to Invited Member Mode'),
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

/// Modal dialog for linking a child's invite-only Family Cloud folder.
///
/// Owns its [TextEditingController] instances so they stay valid throughout
/// the dialog pop transition animation and dispose cleanly with the State.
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
              style: const TextStyle(fontSize: 12, color: Color(0xFF475569)),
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
