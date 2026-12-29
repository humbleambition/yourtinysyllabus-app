import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/transition_copy.dart';
import '../../core/transition_timer_engine.dart';
import '../../models/app_settings.dart';
import '../../models/transition_timer_models.dart';
import '../theme/storybook_theme.dart';

/// Unified default landing tab inside Parent Zone across all devices.
///
/// Supports:
/// - Active clock-time status + one-tap cancel
/// - One-off hand-back timers (presets or exact clock time)
/// - Remote recurring/one-off triggers via Family Cloud with an explicit
///   inline connectivity & latency warning banner
/// - Recurring daily schedules with configurable "Quiet until [morning time]"
///   on bedtime schedules (always unlockable early via Parent Gate)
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
  TransitionCategory _selectedCategory = TransitionCategory.bedtime;
  int _selectedPresetMinutes = 15;
  TimeOfDay? _pickedOneOffTime;
  String? _selectedProfileId;
  bool _sendingRemote = false;
  String? _remoteFeedback;
  bool _remoteFeedbackIsError = false;
  Timer? _refreshTicker;

  DateTime _now() => (widget.clock ?? DateTime.now)();

  @override
  void initState() {
    super.initState();
    _syncTicker();
  }

  @override
  void didUpdateWidget(covariant TransitionTimerTab oldWidget) {
    super.didUpdateWidget(oldWidget);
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

  TransitionTimerConfig _buildOneOffConfig({
    required String source,
  }) {
    final now = _now();
    final targetAt = _computeOneOffTargetAt(now);
    final oneOff = OneOffTransitionTimer(
      id: 'oneoff_${now.millisecondsSinceEpoch}',
      category: _selectedCategory,
      targetAt: targetAt.toUtc(),
      createdAt: now.toUtc(),
      profileId: _selectedProfileId,
      active: true,
      source: source,
    );
    return widget.settings.transitionTimerConfig.copyWith(
      oneOffTimer: oneOff,
      updatedAt: now.toUtc(),
    );
  }

  void _startLocalOneOff() {
    final nextConfig = _buildOneOffConfig(source: 'local');
    widget.onSettingsChanged(
      widget.settings.copyWith(transitionTimerConfig: nextConfig),
    );
    setState(() {
      _remoteFeedback = null;
      _remoteFeedbackIsError = false;
    });
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(
        content: Text(
          '${TransitionCopySet.categoryLabelFor(_selectedCategory)} timer started on this device.',
        ),
      ),
    );
  }

  Future<void> _sendRemoteOneOff() async {
    final publisher = widget.onPublishRemoteTimer;
    if (publisher == null || _sendingRemote) return;
    setState(() {
      _sendingRemote = true;
      _remoteFeedback = null;
      _remoteFeedbackIsError = false;
    });
    try {
      final nextConfig = _buildOneOffConfig(source: 'family_cloud');
      widget.onSettingsChanged(
        widget.settings.copyWith(transitionTimerConfig: nextConfig),
      );
      final error = await publisher(nextConfig);
      if (!mounted) return;
      setState(() {
        _remoteFeedbackIsError = error != null;
        _remoteFeedback = error ??
            'Timer sent to your Family Cloud folder. It takes about 1 minute to activate once the child\'s phone is connected.';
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

  void _cancelActiveTimer() {
    final now = _now();
    final updated = TransitionTimerEngine.unlockViaParentGate(
      widget.settings.transitionTimerConfig,
      now: now,
      profileId: widget.settings.activeProfile?.id,
    );
    widget.onSettingsChanged(
      widget.settings.copyWith(
        transitionTimerConfig: updated.copyWith(
          clearOneOffTimer: true,
          updatedAt: now.toUtc(),
        ),
      ),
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
      builder: (_) => _RecurringScheduleDialog(existing: existing),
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

  @override
  Widget build(BuildContext context) {
    final now = _now();
    final config = widget.settings.transitionTimerConfig;
    final status = TransitionTimerEngine.evaluate(
      config,
      now: now,
      profileId: widget.settings.activeProfile?.id,
    );
    final cloudConfigured = widget.settings.familyCloudConfig.isConfigured;

    return ListView(
      key: const ValueKey('transition-timer-tab'),
      padding: const EdgeInsets.all(16),
      children: [
        _buildStatusCard(status),
        const SizedBox(height: 16),
        _buildOneOffCard(now),
        const SizedBox(height: 16),
        _buildRemoteTriggerCard(cloudConfigured),
        const SizedBox(height: 16),
        _buildRecurringSchedulesCard(config.recurringSchedules),
        const SizedBox(height: 24),
      ],
    );
  }

  Widget _buildStatusCard(TransitionTargetStatus status) {
    final category = status.category;
    final emoji = category != null ? TransitionCopySet.emojiFor(category) : '⏰';
    final label = category != null
        ? TransitionCopySet.categoryLabelFor(category)
        : 'No active timer';

    String subtitle;
    Color bg;
    if (status.phase == TransitionPhase.inactive) {
      subtitle =
          'Set a one-off hand-back timer or a daily schedule. The final 2 minutes automatically wind down gently.';
      bg = StorybookColors.paperLinen;
    } else if (status.isQuietUntilMorning && status.quietUntilTime != null) {
      subtitle =
          'Quiet until ${status.quietUntilTime!.format12h()} (still unlockable early via Parent Gate).';
      bg = StorybookColors.paperCoralTint;
    } else if (status.isCutoff) {
      subtitle = 'Waiting on the calm end screen for your grown-up to continue.';
      bg = StorybookColors.paperButterTint;
    } else if (status.phase == TransitionPhase.windDown) {
      subtitle =
          'Wind-down active · ${_formatRemaining(status.remainingSec ?? 0)} remaining before hand-back.';
      bg = StorybookColors.paperButterTint;
    } else {
      final targetClock = status.targetAt != null
          ? DailyClockTime(
              hour: status.targetAt!.hour,
              minute: status.targetAt!.minute,
            ).format12h()
          : '';
      subtitle =
          'Target $targetClock · ${_formatRemaining(status.remainingSec ?? 0)} left (reserves 2 min wind-down).';
      bg = StorybookColors.paperSageTint;
    }

    return Card(
      key: const ValueKey('timer-status-card'),
      color: bg,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          children: [
            Text(emoji, style: const TextStyle(fontSize: 36)),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    status.isActive ? label : 'Transition Timer',
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 4),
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
            if (status.isActive)
              TextButton(
                key: const ValueKey('timer-cancel-active-btn'),
                onPressed: _cancelActiveTimer,
                child: const Text('Cancel'),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildOneOffCard(DateTime now) {
    final targetPreview = _computeOneOffTargetAt(now);
    final previewText = DailyClockTime(
      hour: targetPreview.hour,
      minute: targetPreview.minute,
    ).format12h();

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'One-Off Hand-Back Timer',
              style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 4),
            const Text(
              'Uses clock time and reserves ~2 minutes to wind down gently before handing back to your grown-up.',
              style: TextStyle(fontSize: 12, color: StorybookColors.inkSecondary),
            ),
            const SizedBox(height: 12),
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
                  onSelected: (_) => setState(() => _selectedCategory = cat),
                );
              }).toList(),
            ),
            const SizedBox(height: 14),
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
            if (widget.settings.profiles.length > 1) ...[
              const SizedBox(height: 12),
              DropdownButtonFormField<String?>(
                key: const ValueKey('timer-profile-selector'),
                initialValue: _selectedProfileId,
                decoration: const InputDecoration(
                  labelText: 'For child',
                  isDense: true,
                  border: OutlineInputBorder(),
                ),
                items: [
                  const DropdownMenuItem<String?>(
                    value: null,
                    child: Text('All children on this device'),
                  ),
                  for (final p in widget.settings.profiles)
                    DropdownMenuItem<String?>(
                      value: p.id,
                      child: Text('${p.avatar} ${p.name}'),
                    ),
                ],
                onChanged: (v) => setState(() => _selectedProfileId = v),
              ),
            ],
            const SizedBox(height: 14),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                key: const ValueKey('timer-start-local-btn'),
                onPressed: _startLocalOneOff,
                icon: const Icon(Icons.play_arrow_rounded),
                label: Text('Start Timer on This Device (until $previewText)'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildRemoteTriggerCard(bool cloudConfigured) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Trigger Remotely (Family Cloud)',
              style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 10),
            Container(
              key: const ValueKey('remote-timer-warning-banner'),
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: StorybookColors.paperButterTint,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: StorybookColors.accentButtercup),
              ),
              child: const Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    Icons.wifi_rounded,
                    color: StorybookColors.accentButterInk,
                    size: 20,
                  ),
                  SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Requires Wi-Fi (or shared data) on both phones and takes about 1 minute to activate. If your child\'s phone is not connected, activate the timer directly on the child\'s phone.',
                      style: TextStyle(
                        fontSize: 12.5,
                        color: StorybookColors.accentButterInk,
                        height: 1.4,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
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
            const SizedBox(height: 12),
            if (cloudConfigured && widget.onPublishRemoteTimer != null)
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  key: const ValueKey('timer-send-remote-btn'),
                  onPressed: _sendingRemote ? null : _sendRemoteOneOff,
                  icon: _sendingRemote
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.cloud_upload_outlined),
                  label: const Text('Send to Child\'s Phone'),
                ),
              )
            else if (widget.onOpenFamilyCloud != null)
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  key: const ValueKey('timer-setup-cloud-btn'),
                  onPressed: widget.onOpenFamilyCloud,
                  icon: const Icon(Icons.cloud_outlined),
                  label: const Text('Set Up Family Cloud to Trigger Remotely'),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildRecurringSchedulesCard(
    List<RecurringTransitionSchedule> schedules,
  ) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Expanded(
                  child: Text(
                    'Recurring Daily Schedules',
                    style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
                  ),
                ),
                TextButton.icon(
                  key: const ValueKey('timer-add-schedule-btn'),
                  onPressed: () => _openScheduleEditor(),
                  icon: const Icon(Icons.add_rounded),
                  label: const Text('Add'),
                ),
              ],
            ),
            if (schedules.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 8),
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
      ),
    );
  }
}

class _RecurringScheduleDialog extends StatefulWidget {
  const _RecurringScheduleDialog({this.existing});

  final RecurringTransitionSchedule? existing;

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
            final schedule = RecurringTransitionSchedule(
              id: widget.existing?.id ??
                  'sched_${DateTime.now().millisecondsSinceEpoch}',
              label: _labelCtrl.text.trim(),
              category: _category,
              targetTime: _targetTime,
              enabled: widget.existing?.enabled ?? true,
              daysOfWeek: daysList,
              quietUntilMorningEnabled: isBedtime ? _quietEnabled : false,
              quietUntilTime: _quietUntilTime,
              profileIds: widget.existing?.profileIds ?? const <String>[],
            );
            Navigator.of(context).pop(schedule);
          },
          child: const Text('Save'),
        ),
      ],
    );
  }
}
