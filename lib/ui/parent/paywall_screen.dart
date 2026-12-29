import 'package:flutter/material.dart';

import '../../services/billing/entitlement_models.dart';
import '../../services/billing/entitlement_service.dart';
import '../gate/parent_gate_guard.dart';
import '../theme/storybook_theme.dart';

/// Locked 2-Tier Paywall screen (Core vs. Family Pro), a Parent Zone screen:
/// it is reached only from inside the Parent Zone, never from the Kids Zone.
/// Includes Monthly/Annual toggle, transparent 2026 App Store /
/// Google Play subscription disclosures, offline grace indicator, and Restore
/// Purchases. Remote Contributor Mode remains 100% Free.
///
/// Buy, Restore and Manage each check the [parentGateGuard] first; the screen
/// cannot be built without one. With the Parent Zone open the check passes
/// without asking (A-GATE-2); otherwise the Parent Gate comes first. Nothing
/// here opens a link out of the app.
class PaywallScreen extends StatefulWidget {
  const PaywallScreen({
    super.key,
    required this.entitlementService,
    required this.parentGateGuard,
    this.onEntitlementUpdated,
  });

  final EntitlementService entitlementService;
  final ParentGateGuard parentGateGuard;
  final void Function(EntitlementSnapshot snapshot)? onEntitlementUpdated;

  @override
  State<PaywallScreen> createState() => _PaywallScreenState();
}

class _PaywallScreenState extends State<PaywallScreen> {
  BillingPeriod _selectedPeriod = BillingPeriod.annual;
  List<OfferingPackage> _offerings = OfferingPackage.defaultOfferings;
  bool _busy = false;
  String? _statusMessage;
  bool _statusIsError = false;

  @override
  void initState() {
    super.initState();
    _loadOfferings();
  }

  Future<void> _loadOfferings() async {
    try {
      final list = await widget.entitlementService.fetchOfferings();
      if (mounted && list.isNotEmpty) {
        setState(() => _offerings = list);
      }
    } catch (_) {}
  }

  OfferingPackage? _packageFor(SubscriptionTier tier) {
    for (final pkg in _offerings) {
      if (pkg.tier == tier && pkg.period == _selectedPeriod) {
        return pkg;
      }
    }
    return null;
  }

  /// Passes at once while the Parent Zone is open. Reached any other way, it
  /// shows the Parent Gate, and returns `false` with a note on screen when
  /// the grown-up did not pass it.
  Future<bool> _clearGate() async {
    final cleared = await widget.parentGateGuard.ensureCleared(context);
    if (!cleared && mounted) {
      setState(() {
        _statusMessage = 'Ask a grown-up: the Parent Gate must be passed first.';
        _statusIsError = true;
      });
    }
    return cleared;
  }

  void _showOutcome(BillingOutcome outcome) {
    widget.onEntitlementUpdated?.call(outcome.snapshot);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _statusMessage = outcome.message;
      _statusIsError = outcome.isProblem;
    });
  }

  Future<void> _purchase(OfferingPackage pkg) async {
    if (_busy || !await _clearGate() || !mounted) return;
    setState(() {
      _busy = true;
      _statusMessage = null;
    });
    _showOutcome(
      await widget.entitlementService.purchase(
        pkg,
        gate: widget.parentGateGuard.session,
      ),
    );
  }

  Future<void> _restore() async {
    if (_busy || !await _clearGate() || !mounted) return;
    setState(() {
      _busy = true;
      _statusMessage = null;
    });
    _showOutcome(
      await widget.entitlementService.restore(
        gate: widget.parentGateGuard.session,
      ),
    );
  }

  Future<void> _manage() async {
    if (_busy || !await _clearGate() || !mounted) return;
    setState(() {
      _busy = true;
      _statusMessage = null;
    });
    _showOutcome(
      await widget.entitlementService.manageSubscription(
        gate: widget.parentGateGuard.session,
      ),
    );
  }

  String? _trialNote(OfferingPackage pkg) {
    final days = pkg.freeTrialDays;
    if (days == null || days <= 0) return null;
    return '$days-day free trial, then ${pkg.priceString}${pkg.periodLabel}. '
        'Cancel any time before the trial ends and nothing is charged.';
  }

  String _tierLabel(SubscriptionTier tier) => switch (tier) {
        SubscriptionTier.free => 'Free Starter',
        SubscriptionTier.core => 'Core',
        SubscriptionTier.familyPro => 'Family Pro',
      };

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final activeTier = widget.entitlementService.effectiveTier(now: now);
    final inGrace = widget.entitlementService.isInOfflineGrace(now: now);
    final inTrial = widget.entitlementService.isInTrial(now: now);
    final pending = widget.entitlementService.hasPendingPurchase(now: now);
    final storeReady = _offerings.any((pkg) => pkg.available);
    final corePkg = _packageFor(SubscriptionTier.core);
    final proPkg = _packageFor(SubscriptionTier.familyPro);

    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'Choose Your Family Plan',
          style: TextStyle(fontWeight: FontWeight.w800),
        ),
        actions: [
          TextButton(
            key: const ValueKey('paywall-restore-btn'),
            onPressed: _busy ? null : _restore,
            child: const Text('Restore'),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (activeTier != SubscriptionTier.free)
            Card(
              color: const Color(0xFFDCFCE7),
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Row(
                  children: [
                    const Icon(Icons.verified_rounded,
                        color: Color(0xFF15803D)),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        inGrace
                            ? 'Active Plan: ${_tierLabel(activeTier)} (7-day Offline Grace Period active — connect to Wi-Fi to refresh)'
                            : inTrial
                                ? 'Active Plan: ${_tierLabel(activeTier)} (free trial)'
                                : 'Active Plan: ${_tierLabel(activeTier)}',
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          color: Color(0xFF14532D),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          if (activeTier != SubscriptionTier.free)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                key: const ValueKey('paywall-manage-btn'),
                onPressed: _busy ? null : _manage,
                icon: const Icon(Icons.settings_outlined, size: 18),
                label: const Text('Manage or cancel subscription'),
              ),
            ),
          if (pending && activeTier == SubscriptionTier.free)
            Card(
              key: const ValueKey('paywall-pending-card'),
              color: const Color(0xFFFEF3C7),
              child: const Padding(
                padding: EdgeInsets.all(14),
                child: Row(
                  children: [
                    Icon(Icons.hourglass_top_rounded, color: Color(0xFFB45309)),
                    SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        'A purchase is waiting for approval or payment. Nothing is unlocked until the store confirms it.',
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          color: Color(0xFF78350F),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          if (!storeReady)
            const Padding(
              key: ValueKey('paywall-store-unavailable'),
              padding: EdgeInsets.symmetric(vertical: 6),
              child: Text(
                'The store cannot be reached right now, so plans cannot be bought. Check the connection and open this page again.',
                style: TextStyle(
                  fontWeight: FontWeight.w700,
                  color: Color(0xFFB45309),
                ),
              ),
            ),
          const SizedBox(height: 8),
          SegmentedButton<BillingPeriod>(
            key: const ValueKey('paywall-period-toggle'),
            segments: const [
              ButtonSegment(
                value: BillingPeriod.annual,
                label: Text('Annual (Save ~33%)'),
              ),
              ButtonSegment(
                value: BillingPeriod.monthly,
                label: Text('Monthly'),
              ),
            ],
            selected: {_selectedPeriod},
            onSelectionChanged: (s) =>
                setState(() => _selectedPeriod = s.first),
          ),
          const SizedBox(height: 16),

          // Tier 1: Core
          if (corePkg != null)
            _TierCard(
              cardKey: const ValueKey('paywall-tier-core'),
              title: 'Core',
              subtitle: 'Full offline learning & local Parent Studio',
              price: corePkg.priceString,
              periodLabel: corePkg.periodLabel,
              badge: corePkg.savingsBadge,
              highlighted: false,
              isCurrent: activeTier == SubscriptionTier.core,
              features: const [
                'Full curated offline library (YTS Offline Cards)',
                'English, 臺灣華語 (Traditional + Zhuyin) & Español',
                'Unlimited child profiles with birthday auto-age',
                'Local Parent Studio (Photo & Video Studio, Peekaboo)',
                '7-day offline grace period for flights & road trips',
              ],
              buttonKey: const ValueKey('paywall-buy-core-btn'),
              busy: _busy || !corePkg.available,
              trialNote: _trialNote(corePkg),
              onSelect: () => _purchase(corePkg),
            ),
          const SizedBox(height: 14),

          // Tier 2: Family Pro
          if (proPkg != null)
            _TierCard(
              cardKey: const ValueKey('paywall-tier-family-pro'),
              title: 'Family Pro',
              subtitle: 'Cross-platform Family Cloud Sync & Auto-Offload',
              price: proPkg.priceString,
              periodLabel: proPkg.periodLabel,
              badge: proPkg.savingsBadge ?? 'Most Popular',
              highlighted: true,
              isCurrent: activeTier == SubscriptionTier.familyPro,
              features: const [
                'Everything in Core',
                'Cross-Platform Family Cloud Sync (iOS + Android)',
                'Bring Your Own Cloud (Google Drive, iCloud, OneDrive, WebDAV) — zero company servers',
                'Unlimited Remote Family Contributors (always FREE for them!)',
                'Your Family Offline Cards Auto-Offload keeps child tablets never full',
              ],
              buttonKey: const ValueKey('paywall-buy-pro-btn'),
              busy: _busy || !proPkg.available,
              trialNote: _trialNote(proPkg),
              onSelect: () => _purchase(proPkg),
            ),

          if (_statusMessage != null) ...[
            const SizedBox(height: 14),
            Text(
              _statusMessage!,
              key: const ValueKey('paywall-status-text'),
              textAlign: TextAlign.center,
              style: TextStyle(
                fontWeight: FontWeight.w700,
                color: _statusIsError
                    ? const Color(0xFFDC2626)
                    : const Color(0xFF15803D),
              ),
            ),
          ],

          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: const Color(0xFFF1F5F9),
              borderRadius: BorderRadius.circular(12),
            ),
            child: const Text(
              'Remote grandparents and family contributors never need a subscription — Contributor Mode is always free.\n\n'
              'Subscriptions renew automatically unless canceled at least 24 hours before the end of the current period in your Apple App Store or Google Play account settings. Zero ads, zero third-party tracking, and 100% COPPA compliant.',
              style: TextStyle(fontSize: 12, color: StorybookColors.inkSecondary),
            ),
          ),
        ],
      ),
    );
  }
}

class _TierCard extends StatelessWidget {
  const _TierCard({
    required this.cardKey,
    required this.title,
    required this.subtitle,
    required this.price,
    required this.periodLabel,
    required this.highlighted,
    required this.isCurrent,
    required this.features,
    required this.buttonKey,
    required this.busy,
    required this.onSelect,
    this.badge,
    this.trialNote,
  });

  final Key cardKey;
  final String title;
  final String subtitle;
  final String price;
  final String periodLabel;
  final String? badge;
  final String? trialNote;
  final bool highlighted;
  final bool isCurrent;
  final List<String> features;
  final Key buttonKey;
  final bool busy;
  final VoidCallback onSelect;

  @override
  Widget build(BuildContext context) {
    return Card(
      key: cardKey,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(
          color: highlighted
              ? StorybookColors.accentCoralBtn
              : const Color(0xFFE2E8F0),
          width: highlighted ? 2.5 : 1,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: const TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                      Text(
                        subtitle,
                        style: const TextStyle(
                          fontSize: 13,
                          color: StorybookColors.inkSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                if (badge != null)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: highlighted
                          ? StorybookColors.accentCoralBtn
                          : StorybookColors.paperCoralTint,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      badge!,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w800,
                        color: highlighted
                            ? Colors.white
                            : const Color(0xFF3730A3),
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                Text(
                  price,
                  style: const TextStyle(
                    fontSize: 28,
                    fontWeight: FontWeight.w900,
                    color: StorybookColors.inkPrimary,
                  ),
                ),
                const SizedBox(width: 4),
                Text(
                  periodLabel,
                  style: const TextStyle(
                    fontSize: 14,
                    color: Color(0xFF64748B),
                  ),
                ),
              ],
            ),
            if (trialNote != null) ...[
              const SizedBox(height: 6),
              Text(
                trialNote!,
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: Color(0xFF3730A3),
                ),
              ),
            ],
            const SizedBox(height: 12),
            ...features.map(
              (f) => Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Icon(
                      Icons.check_circle_rounded,
                      size: 18,
                      color: Color(0xFF15803D),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(f, style: const TextStyle(fontSize: 13)),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
            FilledButton(
              key: buttonKey,
              onPressed: (busy || isCurrent) ? null : onSelect,
              style: FilledButton.styleFrom(
                backgroundColor: highlighted ? StorybookColors.accentCoralBtn : null,
                padding: const EdgeInsets.symmetric(vertical: 14),
              ),
              child: Text(
                isCurrent ? 'Current Plan' : 'Choose $title',
                style: const TextStyle(fontWeight: FontWeight.w800),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
