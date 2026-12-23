import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../models/app_settings.dart';
import '../../services/billing/entitlement_models.dart';
import '../../services/billing/entitlement_service.dart';
import '../../services/suggestion_service.dart';
import '../../storage/app_state_store.dart';
import '../gate/parent_gate_guard.dart';
import 'paywall_screen.dart';

/// Parent Zone Tab 4: "Suggest a Topic or Game" (strictly anonymous) +
/// About & Compliance (2-Tier Subscription & Restore Purchases, Export/Import
/// Backup, Privacy Policy, Support email, CC BY / CC BY-SA Credits).
class SuggestAndAboutTab extends StatefulWidget {
  const SuggestAndAboutTab({
    super.key,
    required this.settings,
    required this.stateStore,
    required this.suggestionService,
    required this.onSettingsChanged,
    this.entitlementService,
    this.parentGateGuard,
    this.onEntitlementUpdated,
  });

  final AppSettings settings;
  final AppStateStore stateStore;
  final SuggestionService suggestionService;
  final void Function(AppSettings updated) onSettingsChanged;
  final EntitlementService? entitlementService;

  /// Stands in front of the paywall, Restore and the backup dialog. Without
  /// it none of them opens.
  final ParentGateGuard? parentGateGuard;
  final void Function(EntitlementSnapshot snapshot)? onEntitlementUpdated;

  @override
  State<SuggestAndAboutTab> createState() => _SuggestAndAboutTabState();
}

class _SuggestAndAboutTabState extends State<SuggestAndAboutTab> {
  final TextEditingController _ideaController = TextEditingController();
  String? _selectedAgeBand;
  bool _sending = false;
  String? _feedbackBanner;

  @override
  void dispose() {
    _ideaController.dispose();
    super.dispose();
  }

  Future<void> _sendSuggestion() async {
    final text = _ideaController.text.trim();
    if (text.isEmpty) return;
    setState(() {
      _sending = true;
      _feedbackBanner = null;
    });
    final res = await widget.suggestionService.submit(
      ideaText: text,
      ageBand: _selectedAgeBand,
      webhookUrl: widget.settings.suggestionWebhookUrl,
    );
    if (!mounted) return;
    setState(() {
      _sending = false;
      _feedbackBanner = res.message;
      _ideaController.clear();
      _selectedAgeBand = null;
    });
  }

  Future<void> _showExportImportDialog() async {
    // A backup holds the children's names and birthdays, and importing one
    // replaces the family set-up, the cloud account included.
    final guard = widget.parentGateGuard;
    if (guard == null) return;
    if (!await guard.ensureCleared(context) || !mounted) return;
    final exported = widget.stateStore.exportBackupJson(widget.settings);

    await showDialog<void>(
      context: context,
      builder: (_) => _ExportImportBackupDialog(
        exportedJson: exported,
        stateStore: widget.stateStore,
        // Where this device opens is its own choice, never the backup's.
        onRestored: (restored) => widget.onSettingsChanged(
          restored.keepingDeviceZoneOf(widget.settings),
        ),
        parentMessenger: ScaffoldMessenger.maybeOf(context),
      ),
    );
  }

  Future<void> _openPaywall() async {
    final service = widget.entitlementService;
    final guard = widget.parentGateGuard;
    if (service == null || guard == null) return;
    if (!await guard.ensureCleared(context) || !mounted) return;
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => PaywallScreen(
          entitlementService: service,
          parentGateGuard: guard,
          onEntitlementUpdated: (snap) {
            widget.onEntitlementUpdated?.call(snap);
            if (mounted) setState(() {});
          },
        ),
      ),
    );
  }

  Future<void> _restorePurchases() async {
    final service = widget.entitlementService;
    final guard = widget.parentGateGuard;
    if (service == null || guard == null) return;
    if (!await guard.ensureCleared(context) || !mounted) return;
    final outcome = await service.restore(gate: guard.session);
    widget.onEntitlementUpdated?.call(outcome.snapshot);
    if (!mounted) return;
    setState(() {});
    if (outcome.isProblem) {
      _showInfoDialog('Restore Purchases', outcome.message);
    } else {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(outcome.message)));
    }
  }

  void _showInfoDialog(String title, String body) {
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: SingleChildScrollView(child: Text(body)),
        actions: [
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Done'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const Text(
          'Suggest a Topic or Game',
          style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 6),
        const Text(
          'Anonymous feedback: sends only your idea text and optional age band — zero child names, profiles, or device IDs.',
          style: TextStyle(fontSize: 13, color: Color(0xFF475569)),
        ),
        const SizedBox(height: 12),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  controller: _ideaController,
                  maxLines: 3,
                  decoration: const InputDecoration(
                    hintText: 'e.g. Dinosaur counting game or Taiwan train sounds...',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  children: const ['2–3', '4–5', '6–8'].map((band) {
                    return ChoiceChip(
                      label: Text('Ages $band'),
                      selected: _selectedAgeBand == band,
                      onSelected: (selected) {
                        setState(() => _selectedAgeBand = selected ? band : null);
                      },
                    );
                  }).toList(),
                ),
                const SizedBox(height: 12),
                FilledButton.icon(
                  onPressed: _sending ? null : _sendSuggestion,
                  icon: const Icon(Icons.send_rounded),
                  label: Text(_sending ? 'Sending...' : 'Send'),
                ),
                if (_feedbackBanner != null) ...[
                  const SizedBox(height: 10),
                  Text(
                    _feedbackBanner!,
                    style: const TextStyle(
                      color: Color(0xFF15803D),
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
        const SizedBox(height: 24),
        const Text(
          'About & Compliance',
          style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 8),
        Card(
          child: Column(
            children: [
              if (widget.entitlementService != null &&
                  widget.parentGateGuard != null) ...[
                ListTile(
                  key: const ValueKey('about-manage-plan-tile'),
                  leading: const Icon(Icons.workspace_premium_rounded,
                      color: Color(0xFF4F46E5)),
                  title: const Text('Subscription Plans (Core & Family Pro)'),
                  subtitle: Text(
                    switch (widget.entitlementService!.effectiveTier()) {
                      SubscriptionTier.familyPro =>
                        'Active: Family Pro (7-day offline grace enabled)',
                      SubscriptionTier.core => 'Active: Core',
                      SubscriptionTier.free =>
                        'Upgrade for full offline library & Family Cloud Sync',
                    },
                  ),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: _openPaywall,
                ),
                const Divider(height: 1),
              ],
              ListTile(
                key: const ValueKey('about-restore-purchases-tile'),
                leading: const Icon(Icons.restore_rounded),
                title: const Text('Restore Purchases'),
                subtitle: const Text(
                  'Restore Core or Family Pro from App Store / Google Play',
                ),
                onTap: _restorePurchases,
              ),
              const Divider(height: 1),
              ListTile(
                leading: const Icon(Icons.import_export_rounded),
                title: const Text('Export / Import Local Backup'),
                subtitle: const Text('Transfer profiles & settings offline'),
                onTap: _showExportImportDialog,
              ),
              const Divider(height: 1),
              ListTile(
                leading: const Icon(Icons.privacy_tip_outlined),
                title: const Text('Privacy Policy'),
                subtitle: const Text('COPPA-compliant · Zero tracking or ads'),
                onTap: () => _showInfoDialog(
                  'Privacy Policy (Summary)',
                  'Your Tiny Syllabus is 100% offline-first and COPPA-compliant.\n\n'
                      '• Zero third-party analytics, ads, crash reporters, or device IDs.\n'
                      '• Android Advertising ID permission (AD_ID) is explicitly stripped.\n'
                      '• Kid profiles, birthdays, and history stay strictly on your device.\n'
                      '• Anonymous topic suggestions send only your typed idea and optional age band.',
                ),
              ),
              const Divider(height: 1),
              const ListTile(
                leading: Icon(Icons.mail_outline_rounded),
                title: Text('Support'),
                subtitle: Text('support@yourtinysyllabus.com'),
              ),
              const Divider(height: 1),
              ListTile(
                leading: const Icon(Icons.attribution_rounded),
                title: const Text('CC BY / CC BY-SA Credits'),
                subtitle: const Text('Open educational asset attributions'),
                onTap: () => _showInfoDialog(
                  'CC BY / CC BY-SA Credits',
                  'Your Tiny Syllabus honors all Creative Commons Attribution (CC BY 4.0) and ShareAlike (CC BY-SA 4.0) open educational resources bundled in card packs.\n\n'
                      'Phase 1 includes original sample HTML5 test cards. Future library packs will list per-asset creator attributions here.',
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Modal dialog for copying or importing an offline JSON backup.
///
/// Owns its [TextEditingController] so disposal waits until the dialog route
/// finishes animating out.
class _ExportImportBackupDialog extends StatefulWidget {
  const _ExportImportBackupDialog({
    required this.exportedJson,
    required this.stateStore,
    required this.onRestored,
    required this.parentMessenger,
  });

  final String exportedJson;
  final AppStateStore stateStore;
  final void Function(AppSettings updated) onRestored;
  final ScaffoldMessengerState? parentMessenger;

  @override
  State<_ExportImportBackupDialog> createState() =>
      _ExportImportBackupDialogState();
}

class _ExportImportBackupDialogState extends State<_ExportImportBackupDialog> {
  final TextEditingController _importController = TextEditingController();

  @override
  void dispose() {
    _importController.dispose();
    super.dispose();
  }

  void _showSnack(String message) {
    final messenger =
        widget.parentMessenger ?? ScaffoldMessenger.maybeOf(context);
    messenger?.showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Local Backup (Export / Import)'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            FilledButton.tonalIcon(
              onPressed: () {
                Clipboard.setData(ClipboardData(text: widget.exportedJson));
                _showSnack('Backup JSON copied to clipboard');
              },
              icon: const Icon(Icons.copy_rounded),
              label: const Text('Copy Backup JSON'),
            ),
            const SizedBox(height: 16),
            const Text(
              'Or paste backup JSON below to restore:',
              style: TextStyle(fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _importController,
              maxLines: 5,
              decoration: const InputDecoration(
                hintText: '{ "schemaVersion": 1, ... }',
                border: OutlineInputBorder(),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Close'),
        ),
        FilledButton(
          onPressed: () {
            try {
              final restored = widget.stateStore.importBackupJson(
                _importController.text,
              );
              widget.onRestored(restored);
              Navigator.of(context).pop();
              _showSnack('Local backup restored!');
            } catch (_) {
              _showSnack('Invalid backup JSON');
            }
          },
          child: const Text('Import'),
        ),
      ],
    );
  }
}
