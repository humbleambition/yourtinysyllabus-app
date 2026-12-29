import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/child_name_formatter.dart';
import '../../core/profile_targeting.dart';
import '../../core/transition_copy.dart';
import '../../core/transition_timer_engine.dart';
import '../../models/app_settings.dart';
import '../../models/kid_profile.dart';
import '../../models/transition_timer_models.dart';
import '../theme/storybook_theme.dart';
import 'profile_target_checkboxes.dart';

/// Unified default landing tab inside Parent Zone across all devices.
///
/// Layout:
/// - Heading: `Transition Timer` with personalized plain-language subcopy
/// - Active timer banner(s) when one-off or recurring timers are running
/// - Collapsible `Scheduled Timers` card (collapsed by default) with recurring
///   daily schedules and bedtime `Quiet until [morning time]`
/// - Open `One-Off Hand-Back Timer` card with clock-time picker, optional
///   transition-to-activity selector, multi-child targeting checkboxes (when
///   2+ profiles exist), unified trigger action button, and inline Family Cloud
///   connectivity note.
class TransitionTimerTab extends StatefulWidget {
  const TransitionTimerTab({
    super.key,
    required this.settings,
    required this.onSettingsChanged,
    this.clock,
    this.onPublishRemoteTimer,
    this.onOpenFamilyCloud,
  });

  final AppSettings settings;
  final void Function(AppSettings updated) onSettingsChanged;
  final DateTime Function()? clock;
  final Future<String?> Function(TransitionTimerConfig config)?
      onPublishRemoteTimer;
  final VoidCallback? onOpenFamilyCloud;

  @override
  State<TransitionTimerTab> createState() => _TransitionTimerTabState();
}

class _TransitionTimerTabState extends State<TransitionTimerTab> {
  TransitionCategory? _selectedCategory;
  int _selectedPresetMinutes = 15;
  TimeOfDay? _pickedOneOffTime;
  List<String> _selectedProfileIds = const <String>[];
  bool _sendingRemote = false;
  String? _remoteFeedback;
  bool _remoteFeedbackIsError = false;
  Timer? _refreshTicker;

  DateTime _now() => (widget.clock ?? DateTime.now)();

  @override
  void initState() {
    super.initState();
    _selectedProfileIds = ProfileTargeting.normalizeSelection(
      selectedIds: _selectedProfileIds,
      profiles: widget.settings.profiles,
    );
    _syncTicker();
  }

  @override
  void didUpdateWidget(covariant TransitionTimerTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    _selectedProfileIds = ProfileTargeting.normalizeSelection(
      selectedIds: _selectedProfileIds,
      profiles: widget.settings.profiles,
    );
    _syncTicker();
  }

  void _syncTicker() {
    final active = widget.settings.transitionTimerConfig.hasAnyActiveTimer;
    if (active && _refreshTicker == null && widget.clock == null) {
      _refreshTicker = Timer.periodic(const Duration(seconds: 1), (_) {
        if (mounted) setState(() {});
      });
    } else if ((!active || widget.clock != null) && _refreshTicker != null) {
      _refreshTicker?.cancel();
      _refreshTicker = null;
    }
  }

  @override
  void dispose() {
    _refreshTicker?.cancel();
    super.dispose();
  }

  DateTime _computeOneOffTargetAt(DateTime now) {
    final picked = _pickedOneOffTime;
    if (picked == null) {
      return now.add(Duration(minutes: _selectedPresetMinutes));
    }
    var target = DateTime(
      now.year,
      now.month,
      now.day,
      picked.hour,
      picked.minute,
    );
    if (!target.isAfter(now)) {
      target = target.add(const Duration(days: 1));
    }
    return target;
  }

  List<String> _resolvedOneOffProfileIds() =>
      ProfileTargeting.normalizeSelection(
        selectedIds: _selectedProfileIds,
        profiles: widget.settings.profiles,
      );

  List<KidProfile> _profilesForIds(List<String> ids) {
    if (ids.isEmpty) return widget.settings.profiles;
    final idSet = ids.toSet();
    final matched = [
      for (final p in widget.settings.profiles)
        if (idSet.contains(p.id)) p,
    ];
    return matched.isNotEmpty ? matched : widget.settings.profiles;
  }

  TransitionTimerConfig _buildOneOffConfig({
    required String source,
  }) {
    final now = _now();
    final targetAt = _computeOneOffTargetAt(now);
    final category = _selectedCategory ?? TransitionCategory.generalBreak;
    final profileIds = _resolvedOneOffProfileIds();
    final oneOff = OneOffTransitionTimer(
      id: 'oneoff_${now.microsecondsSinceEpoch}',
      category: category,
      targetAt: targetAt.toUtc(),
      createdAt: now.toUtc(),
      profileIds: profileIds,
      active: true,
      source: source,
    );
    return widget.settings.transitionTimerConfig.addOneOffTimer(
      oneOff,
      updatedAt: now.toUtc(),
    );
  }

  Future<void> _triggerOneOffTimer({required bool publishRemotely}) async {
    if (_sendingRemote) return;
    final publisher = widget.onPublishRemoteTimer;
    final category = _selectedCategory ?? TransitionCategory.generalBreak;
    final targetIds = _resolvedOneOffProfileIds();
    final targetProfiles = _profilesForIds(targetIds);
    final phoneOwner = ChildNameFormatter.possessive(
      targetProfiles,
      fallback: "your child's",
    );

    final nextConfig = _buildOneOffConfig(
      source: publishRemotely ? 'family_cloud' : 'local',
    );
    widget.onSettingsChanged(
      widget.settings.copyWith(transitionTimerConfig: nextConfig),
    );

    if (!publishRemotely || publisher == null) {
      setState(() {
        _remoteFeedback = null;
        _remoteFeedbackIsError = false;
      });
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(
          content: Text(
            '${TransitionCopySet.categoryLabelFor(category)} timer started on this phone.',
          ),
        ),
      );
      return;
    }

    setState(() {
      _sendingRemote = true;
      _remoteFeedback = null;
      _remoteFeedbackIsError = false;
    });
    try {
      final error = await publisher(nextConfig);
      if (!mounted) return;
      setState(() {
        _remoteFeedbackIsError = error != null;
        _remoteFeedback = error ??
            'Timer started and sent via Family Cloud. It takes about 1 minute to activate once $phoneOwner phone is connected.';
      });
    } catch (err) {
      if (!mounted) return;
      setState(() {
        _remoteFeedbackIsError = true;
        _remoteFeedback = 'Could not send remote timer: $err';
      });
    } finally {
      if (mounted) {
        setState(() => _sendingRemote = false);
      }
    }
  }

  void _cancelOneOffTimer(String timerId) {
    final now = _now();
    final nextConfig = widget.settings.transitionTimerConfig.removeOneOffTimer(
      timerId,
      updatedAt: now.toUtc(),
    );
    widget.onSettingsChanged(
      widget.settings.copyWith(transitionTimerConfig: nextConfig),
    );
  }

  void _cancelActiveRecurringOrStatus() {
    final now = _now();
    final updated = TransitionTimerEngine.unlockViaParentGate(
      widget.settings.transitionTimerConfig,
      now: now,
      profileId: widget.settings.activeProfile?.id,
    );
    widget.onSettingsChanged(
      widget.settings.copyWith(transitionTimerConfig: updated),
    );
  }

  Future<void> _pickOneOffClockTime() async {
    final now = _now();
    final initial = _pickedOneOffTime ??
        TimeOfDay.fromDateTime(
          now.add(Duration(minutes: _selectedPresetMinutes)),
        );
    final picked = await showTimePicker(
      context: context,
      initialTime: initial,
    );
    if (picked != null && mounted) {
      setState(() => _pickedOneOffTime = picked);
    }
  }

  Future<void> _openScheduleEditor({
    RecurringTransitionSchedule? existing,
  }) async {
    final result = await showDialog<RecurringTransitionSchedule>(
      context: context,
      builder: (_) => _RecurringScheduleDialog(
        existing: existing,
        profiles: widget.settings.profiles,
      ),
    );
    if (result == null || !mounted) return;
    final current = List<RecurringTransitionSchedule>.from(
      widget.settings.transitionTimerConfig.recurringSchedules,
    );
    final idx = current.indexWhere((s) => s.id == result.id);
    if (idx >= 0) {
      current[idx] = result;
    } else {
      current.add(result);
    }
    widget.onSettingsChanged(
      widget.settings.copyWith(
        transitionTimerConfig: widget.settings.transitionTimerConfig.copyWith(
          recurringSchedules: current,
          updatedAt: _now().toUtc(),
        ),
      ),
    );
  }

  void _toggleSchedule(RecurringTransitionSchedule schedule, bool enabled) {
    final next = [
      for (final s in widget.settings.transitionTimerConfig.recurringSchedules)
        if (s.id == schedule.id) s.copyWith(enabled: enabled) else s,
    ];
    widget.onSettingsChanged(
      widget.settings.copyWith(
        transitionTimerConfig: widget.settings.transitionTimerConfig.copyWith(
          recurringSchedules: next,
          updatedAt: _now().toUtc(),
        ),
      ),
    );
  }

  void _deleteSchedule(RecurringTransitionSchedule schedule) {
    final next = widget.settings.transitionTimerConfig.recurringSchedules
        .where((s) => s.id != schedule.id)
        .toList();
    widget.onSettingsChanged(
      widget.settings.copyWith(
        transitionTimerConfig: widget.settings.transitionTimerConfig.copyWith(
          recurringSchedules: next,
          updatedAt: _now().toUtc(),
        ),
      ),
    );
  }

  String _formatRemaining(int sec) {
    if (sec <= 0) return '0:00';
    final hours = sec ~/ 3600;
    final mins = (sec % 3600) ~/ 60;
    final remSec = sec % 60;
    if (hours > 0) {
      return '${hours}h ${mins}m';
    }
    return '$mins:${remSec.toString().padLeft(2, '0')}';
  }

  String _formatDays(List<int> days) {
    if (days.isEmpty || days.length == 7) return 'Every day';
    const labels = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    return days.map((d) => labels[(d - 1).clamp(0, 6)]).join(', ');
  }

  String _formatClock(DateTime dt) {
    final local = dt.toLocal();
    return DailyClockTime(hour: local.hour, minute: local.minute).format12h();
  }

  String _scheduledSummary(List<RecurringTransitionSchedule> schedules) {
    if (schedules.isEmpty) return 'No daily schedules yet';
    final enabled = schedules.where((s) => s.enabled).toList();
    if (enabled.isEmpty) {
      return schedules.length == 1
          ? '1 schedule (paused)'
          : '${schedules.length} schedules (paused)';
    }
    final countLabel = enabled.length == 1
        ? '1 active schedule'
        : '${enabled.length} active schedules';
    final preview = enabled
        .take(2)
        .map(
          (s) =>
              '${s.label.isNotEmpty ? s.label : TransitionCopySet.categoryLabelFor(s.category)} ${s.targetTime.format12h()}',
        )
        .join(', ');
    final overflow = enabled.length > 2 ? ', …' : '';
    return '$countLabel · $preview$overflow';
  }

  @override
  Widget build(BuildContext context) {
    final now = _now();
    final config = widget.settings.transitionTimerConfig;
    final status = TransitionTimerEngine.evaluate(
      config,
      now: now,
      profileId: widget.settings.activeProfile?.id,
    );
    final activeOneOffs =
        config.allOneOffTimers.where((t) => t.active).toList();
    final cloudConfigured = widget.settings.familyCloudConfig.isConfigured;
    final canPublishRemote =
        cloudConfigured && widget.onPublishRemoteTimer != null;
    final showStatusBanner = status.isActive || activeOneOffs.isNotEmpty;

    return ListView(
      key: const ValueKey('transition-timer-tab'),
      padding: const EdgeInsets.all(16),
      children: [
        _buildHeader(),
        const SizedBox(height: 14),
        if (showStatusBanner) ...[
          _buildActiveTimersBanner(now, status, activeOneOffs),
          const SizedBox(height: 14),
        ],
        _buildScheduledTimersCard(config.recurringSchedules),
        const SizedBox(height: 14),
        _buildOneOffCard(
          now,
          cloudConfigured: cloudConfigured,
          canPublishRemote: canPublishRemote,
        ),
        const SizedBox(height: 24),
      ],
    );
  }

  Widget _buildHeader() {
    final childNames = ChildNameFormatter.joinAnd(
      widget.settings.profiles,
      fallback: 'your child',
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Transition Timer',
          style: TextStyle(
            fontSize: 22,
            fontWeight: FontWeight.w800,
            color: StorybookColors.inkPrimary,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          'Set a daily schedule and/or one-off timers. The game will play cards relevant to the transition(s) before the time(s) and encourage $childNames to hand their phone to you at your set time(s).',
          key: const ValueKey('timer-intro-subcopy'),
          style: const TextStyle(
            fontSize: 13.5,
            height: 1.4,
            color: StorybookColors.inkSecondary,
          ),
        ),
      ],
    );
  }

  Widget _buildActiveTimersBanner(
    DateTime now,
    TransitionTargetStatus status,
    List<OneOffTransitionTimer> activeOneOffs,
  ) {
    final showRecurringRow = status.isActive && !status.isOneOff;
    final showMultiNames = widget.settings.profiles.length >= 2;

    Color bg = StorybookColors.paperSageTint;
    if (status.isQuietUntilMorning) {
      bg = StorybookColors.paperCoralTint;
    } else if (status.isCutoff || status.phase == TransitionPhase.windDown) {
      bg = StorybookColors.paperButterTint;
    }

    return Card(
      key: const ValueKey('timer-status-card'),
      color: bg,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (showRecurringRow) ...[
              _buildRecurringStatusRow(status),
              if (activeOneOffs.isNotEmpty) const Divider(height: 16),
            ],
            for (var i = 0; i < activeOneOffs.length; i++) ...[
              _buildOneOffStatusRow(
                now,
                activeOneOffs[i],
                showProfileNames: showMultiNames,
              ),
              if (i < activeOneOffs.length - 1) const Divider(height: 14),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildRecurringStatusRow(TransitionTargetStatus status) {
    final category = status.category ?? TransitionCategory.generalBreak;
    final emoji = TransitionCopySet.emojiFor(category);
    final label = status.scheduleLabel ?? TransitionCopySet.categoryLabelFor(category);

    final String subtitle;
    if (status.isQuietUntilMorning && status.quietUntilTime != null) {
      subtitle =
          'Quiet until ${status.quietUntilTime!.format12h()} (still unlockable early via Parent Gate).';
    } else if (status.isCutoff) {
      subtitle =
          'Waiting on the calm end screen for your grown-up to continue.';
    } else if (status.phase == TransitionPhase.windDown) {
      subtitle =
          'Wind-down active · ${_formatRemaining(status.remainingSec ?? 0)} remaining before hand-back.';
    } else {
      final targetClock =
          status.targetAt != null ? _formatClock(status.targetAt!) : '';
      subtitle =
          'Next at $targetClock · ${_formatRemaining(status.remainingSec ?? 0)} left.';
    }

    return Row(
      children: [
        Text(emoji, style: const TextStyle(fontSize: 28)),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                style: const TextStyle(
                  fontSize: 15.5,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                subtitle,
                style: const TextStyle(
                  fontSize: 12.5,
                  color: StorybookColors.inkSecondary,
                ),
              ),
            ],
          ),
        ),
        TextButton(
          key: const ValueKey('timer-cancel-active-btn'),
          onPressed: _cancelActiveRecurringOrStatus,
          child: const Text('Cancel'),
        ),
      ],
    );
  }

  Widget _buildOneOffStatusRow(
    DateTime now,
    OneOffTransitionTimer timer, {
    required bool showProfileNames,
  }) {
    final emoji = TransitionCopySet.emojiFor(timer.category);
    final label = TransitionCopySet.categoryLabelFor(timer.category);
    final targetLocal = timer.targetAt.toLocal();
    final remSec = targetLocal.difference(now.toLocal()).inSeconds;
    final timingText = remSec <= 0
        ? 'Hand-back ready · Waiting for your grown-up'
        : 'Until ${_formatClock(targetLocal)} · ${_formatRemaining(remSec)} left';
    final profileText = showProfileNames
        ? ' · For ${ChildNameFormatter.namesForIds(timer.profileIds, widget.settings.profiles)}'
        : '';

    return Row(
      children: [
        Text(emoji, style: const TextStyle(fontSize: 28)),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                style: const TextStyle(
                  fontSize: 15.5,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                '$timingText$profileText',
                style: const TextStyle(
                  fontSize: 12.5,
                  color: StorybookColors.inkSecondary,
                ),
              ),
            ],
          ),
        ),
        TextButton(
          key: ValueKey('timer-cancel-oneoff-${timer.id}'),
          onPressed: () => _cancelOneOffTimer(timer.id),
          child: const Text('Cancel'),
        ),
      ],
    );
  }

  Widget _buildScheduledTimersCard(
    List<RecurringTransitionSchedule> schedules,
  ) {
    final showMultiNames = widget.settings.profiles.length >= 2;
    return Card(
      clipBehavior: Clip.antiAlias,
      child: ExpansionTile(
        key: const ValueKey('timer-scheduled-section'),
        initiallyExpanded: false,
        shape: const Border(),
        collapsedShape: const Border(),
        leading: const Icon(
          Icons.calendar_today_rounded,
          color: StorybookColors.accentCoralBtn,
        ),
        title: const Text(
          'Scheduled Timers',
          style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.w800),
        ),
        subtitle: Text(
          _scheduledSummary(schedules),
          style: const TextStyle(
            fontSize: 12.5,
            color: StorybookColors.inkSecondary,
          ),
        ),
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        children: [
          Align(
            alignment: Alignment.centerRight,
            child: TextButton.icon(
              key: const ValueKey('timer-add-schedule-btn'),
              onPressed: () => _openScheduleEditor(),
              icon: const Icon(Icons.add_rounded),
              label: const Text('Add Schedule'),
            ),
          ),
          if (schedules.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 6),
              child: Text(
                'No daily schedules yet. Add a bedtime, mealtime, time-to-go, homework, or break schedule.',
                style: TextStyle(fontSize: 13, color: StorybookColors.inkMuted),
              ),
            )
          else
            for (final s in schedules) ...[
              const Divider(height: 12),
              ListTile(
                key: ValueKey('schedule-tile-${s.id}'),
                contentPadding: EdgeInsets.zero,
                leading: Text(
                  TransitionCopySet.emojiFor(s.category),
                  style: const TextStyle(fontSize: 26),
                ),
                title: Text(
                  '${s.label.isNotEmpty ? s.label : TransitionCopySet.categoryLabelFor(s.category)} · ${s.targetTime.format12h()}',
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                subtitle: Text(
                  [
                    _formatDays(s.daysOfWeek),
                    if (s.category == TransitionCategory.bedtime &&
                        s.quietUntilMorningEnabled)
                      'Quiet until ${s.quietUntilTime.format12h()}',
                    if (showMultiNames)
                      ChildNameFormatter.namesForIds(
                        s.profileIds,
                        widget.settings.profiles,
                      ),
                  ].join(' · '),
                  style: const TextStyle(fontSize: 12),
                ),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Switch(
                      value: s.enabled,
                      onChanged: (v) => _toggleSchedule(s, v),
                    ),
                    IconButton(
                      tooltip: 'Edit schedule',
                      icon: const Icon(Icons.edit_outlined, size: 20),
                      onPressed: () => _openScheduleEditor(existing: s),
                    ),
                    IconButton(
                      tooltip: 'Delete schedule',
                      icon: const Icon(Icons.delete_outline, size: 20),
                      onPressed: () => _deleteSchedule(s),
                    ),
                  ],
                ),
              ),
            ],
        ],
      ),
    );
  }

  Widget _buildOneOffCard(
    DateTime now, {
    required bool cloudConfigured,
    required bool canPublishRemote,
  }) {
    final targetPreview = _computeOneOffTargetAt(now);
    final previewText = DailyClockTime(
      hour: targetPreview.hour,
      minute: targetPreview.minute,
    ).format12h();
    final targetIds = _resolvedOneOffProfileIds();
    final targetProfiles = _profilesForIds(targetIds);
    final noteChildName = ChildNameFormatter.joinOr(
      targetProfiles,
      fallback: 'your child',
    );
    final directDevicePhrase = targetProfiles.length == 1
        ? "directly on ${targetProfiles.first.name}'s phone."
        : targetProfiles.isEmpty
            ? "directly on your child's phone."
            : 'directly on their phone.';

    return Card(
      key: const ValueKey('timer-oneoff-card'),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'One-Off Hand-Back Timer',
              style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                for (final mins in const [5, 10, 15, 30])
                  ChoiceChip(
                    key: ValueKey('timer-preset-$mins'),
                    label: Text('$mins min'),
                    selected:
                        _pickedOneOffTime == null && _selectedPresetMinutes == mins,
                    onSelected: (_) => setState(() {
                      _pickedOneOffTime = null;
                      _selectedPresetMinutes = mins;
                    }),
                  ),
                ActionChip(
                  key: const ValueKey('timer-pick-clock-btn'),
                  avatar: const Icon(Icons.schedule_rounded, size: 18),
                  label: Text(
                    _pickedOneOffTime == null
                        ? 'Pick Clock Time'
                        : 'At $previewText',
                  ),
                  onPressed: _pickOneOffClockTime,
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              'Ends at $previewText',
              style: const TextStyle(
                fontSize: 12,
                color: StorybookColors.inkSecondary,
              ),
            ),
            const SizedBox(height: 14),
            const Text(
              'Transitioning to (optional)',
              style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 2),
            const Text(
              'Optional — selects matching wind-down and goodbye cards before hand-back.',
              key: ValueKey('timer-activity-helper'),
              style: TextStyle(
                fontSize: 12,
                color: StorybookColors.inkSecondary,
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: TransitionCategory.values.map((cat) {
                final selected = _selectedCategory == cat;
                return ChoiceChip(
                  key: ValueKey('timer-cat-${cat.wireName}'),
                  label: Text(
                    '${TransitionCopySet.emojiFor(cat)} ${TransitionCopySet.categoryLabelFor(cat)}',
                  ),
                  selected: selected,
                  onSelected: (isSelected) => setState(
                    () => _selectedCategory = isSelected ? cat : null,
                  ),
                );
              }).toList(),
            ),
            if (widget.settings.profiles.length >= 2) ...[
              const SizedBox(height: 14),
              ProfileTargetCheckboxes(
                keyPrefix: 'timer-oneoff',
                profiles: widget.settings.profiles,
                selectedProfileIds: _selectedProfileIds,
                onChanged: (next) => setState(() => _selectedProfileIds = next),
              ),
            ],
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                key: const ValueKey('timer-trigger-btn'),
                onPressed: _sendingRemote
                    ? null
                    : () => _triggerOneOffTimer(
                          publishRemotely: canPublishRemote,
                        ),
                icon: _sendingRemote
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : const Icon(Icons.play_arrow_rounded),
                label: Text(
                  canPublishRemote
                      ? 'Trigger from this phone'
                      : 'Start Timer',
                ),
              ),
            ),
            const SizedBox(height: 12),
            Container(
              key: const ValueKey('remote-timer-warning-banner'),
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: StorybookColors.paperButterTint,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: StorybookColors.accentButtercup),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Icon(
                        Icons.wifi_rounded,
                        color: StorybookColors.accentButterInk,
                        size: 18,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Requires Wi-Fi (or shared data) on both phones and takes about 1 minute to activate via Family Cloud. If $noteChildName\'s phone is not connected, activate the timer $directDevicePhrase',
                          style: const TextStyle(
                            fontSize: 12,
                            color: StorybookColors.accentButterInk,
                            height: 1.4,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (!cloudConfigured && widget.onOpenFamilyCloud != null) ...[
                    const SizedBox(height: 4),
                    TextButton.icon(
                      key: const ValueKey('timer-setup-cloud-btn'),
                      onPressed: widget.onOpenFamilyCloud,
                      style: TextButton.styleFrom(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 2,
                        ),
                        visualDensity: VisualDensity.compact,
                      ),
                      icon: const Icon(Icons.cloud_outlined, size: 16),
                      label: const Text('Set up Family Cloud'),
                    ),
                  ],
                ],
              ),
            ),
            if (_remoteFeedback != null) ...[
              const SizedBox(height: 10),
              Text(
                _remoteFeedback!,
                key: const ValueKey('remote-timer-feedback'),
                style: TextStyle(
                  fontSize: 12.5,
                  color: _remoteFeedbackIsError
                      ? StorybookColors.danger
                      : StorybookColors.accentSage,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _RecurringScheduleDialog extends StatefulWidget {
  const _RecurringScheduleDialog({
    this.existing,
    required this.profiles,
  });

  final RecurringTransitionSchedule? existing;
  final List<KidProfile> profiles;

  @override
  State<_RecurringScheduleDialog> createState() =>
      _RecurringScheduleDialogState();
}

class _RecurringScheduleDialogState extends State<_RecurringScheduleDialog> {
  late TransitionCategory _category;
  late DailyClockTime _targetTime;
  late bool _quietEnabled;
  late DailyClockTime _quietUntilTime;
  late Set<int> _days;
  late List<String> _selectedProfileIds;
  late TextEditingController _labelCtrl;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _category = e?.category ?? TransitionCategory.bedtime;
    _targetTime = e?.targetTime ?? const DailyClockTime(hour: 20, minute: 0);
    _quietEnabled = e?.quietUntilMorningEnabled ?? true;
    _quietUntilTime = e?.quietUntilTime ??
        RecurringTransitionSchedule.defaultQuietUntilTime;
    _days = Set<int>.from(e?.daysOfWeek ?? const <int>[]);
    _selectedProfileIds = ProfileTargeting.normalizeSelection(
      selectedIds: e?.profileIds ?? const <String>[],
      profiles: widget.profiles,
    );
    _labelCtrl = TextEditingController(text: e?.label ?? '');
  }

  @override
  void dispose() {
    _labelCtrl.dispose();
    super.dispose();
  }

  Future<void> _pickTargetTime() async {
    final picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: _targetTime.hour, minute: _targetTime.minute),
    );
    if (picked != null && mounted) {
      setState(() {
        _targetTime = DailyClockTime(hour: picked.hour, minute: picked.minute);
      });
    }
  }

  Future<void> _pickQuietTime() async {
    final picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(
        hour: _quietUntilTime.hour,
        minute: _quietUntilTime.minute,
      ),
    );
    if (picked != null && mounted) {
      setState(() {
        _quietUntilTime =
            DailyClockTime(hour: picked.hour, minute: picked.minute);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    const dayLabels = ['M', 'T', 'W', 'T', 'F', 'S', 'S'];
    final isBedtime = _category == TransitionCategory.bedtime;
    return AlertDialog(
      title: Text(
        widget.existing == null ? 'Add Daily Schedule' : 'Edit Schedule',
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            DropdownButtonFormField<TransitionCategory>(
              key: const ValueKey('schedule-category-dropdown'),
              initialValue: _category,
              decoration: const InputDecoration(
                labelText: 'Category',
                border: OutlineInputBorder(),
                isDense: true,
              ),
              items: [
                for (final c in TransitionCategory.values)
                  DropdownMenuItem(
                    value: c,
                    child: Text(
                      '${TransitionCopySet.emojiFor(c)} ${TransitionCopySet.categoryLabelFor(c)}',
                    ),
                  ),
              ],
              onChanged: (c) {
                if (c == null) return;
                setState(() {
                  _category = c;
                  if (c == TransitionCategory.bedtime &&
                      widget.existing == null) {
                    _quietEnabled = true;
                  }
                });
              },
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _labelCtrl,
              decoration: const InputDecoration(
                labelText: 'Label (optional)',
                border: OutlineInputBorder(),
                isDense: true,
              ),
            ),
            const SizedBox(height: 12),
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Target Clock Time'),
              trailing: TextButton(
                key: const ValueKey('schedule-target-time-btn'),
                onPressed: _pickTargetTime,
                child: Text(_targetTime.format12h()),
              ),
            ),
            const SizedBox(height: 8),
            const Text(
              'Days (leave empty for every day)',
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 4,
              children: [
                for (var i = 1; i <= 7; i++)
                  FilterChip(
                    label: Text(dayLabels[i - 1]),
                    selected: _days.contains(i),
                    onSelected: (v) => setState(() {
                      if (v) {
                        _days.add(i);
                      } else {
                        _days.remove(i);
                      }
                    }),
                  ),
              ],
            ),
            if (widget.profiles.length >= 2) ...[
              const SizedBox(height: 12),
              ProfileTargetCheckboxes(
                keyPrefix: 'schedule-target',
                profiles: widget.profiles,
                selectedProfileIds: _selectedProfileIds,
                onChanged: (next) => setState(() => _selectedProfileIds = next),
              ),
            ],
            if (isBedtime) ...[
              const SizedBox(height: 12),
              SwitchListTile(
                key: const ValueKey('schedule-quiet-switch'),
                contentPadding: EdgeInsets.zero,
                title: const Text('Quiet until morning'),
                subtitle: const Text(
                  'Still unlockable early via Parent Gate.',
                  style: TextStyle(fontSize: 12),
                ),
                value: _quietEnabled,
                onChanged: (v) => setState(() => _quietEnabled = v),
              ),
              if (_quietEnabled)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Morning unlock time'),
                  trailing: TextButton(
                    key: const ValueKey('schedule-quiet-time-btn'),
                    onPressed: _pickQuietTime,
                    child: Text(_quietUntilTime.format12h()),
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
          key: const ValueKey('schedule-save-btn'),
          onPressed: () {
            final daysList = _days.toList()..sort();
            final profileIds = ProfileTargeting.normalizeSelection(
              selectedIds: _selectedProfileIds,
              profiles: widget.profiles,
            );
            final schedule = RecurringTransitionSchedule(
              id: widget.existing?.id ??
                  'sched_${DateTime.now().microsecondsSinceEpoch}',
              label: _labelCtrl.text.trim(),
              category: _category,
              targetTime: _targetTime,
              enabled: widget.existing?.enabled ?? true,
              daysOfWeek: daysList,
              quietUntilMorningEnabled: isBedtime ? _quietEnabled : false,
              quietUntilTime: _quietUntilTime,
              profileIds: profileIds,
            );
            Navigator.of(context).pop(schedule);
          },
          child: const Text('Save'),
        ),
      ],
    );
  }
}
