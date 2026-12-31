import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'core/child_name_formatter.dart';
import 'core/goodnight_timer.dart';
import 'core/kid_idle_controller.dart';
import 'core/orientation_manager.dart';
import 'core/parent_gate_session.dart';
import 'core/transition_timer_controller.dart';
import 'core/transition_timer_engine.dart';
import 'core/wake_lock_controller.dart';
import 'engine/graduation_policy.dart';
import 'engine/presentation_engine.dart';
import 'engine/series_units.dart';
import 'models/app_settings.dart';
import 'models/kid_profile.dart';
import 'models/learning_card.dart';
import 'models/parent_studio_card.dart';
import 'models/taxonomy.dart';
import 'models/transition_timer_models.dart';
import 'player/card_feed_view.dart';
import 'player/local_card_server.dart';
import 'player/voice_player.dart';
import 'player/webview_card_pool.dart';
import 'services/billing/billing_provider.dart';
import 'services/billing/entitlement_service.dart';
import 'services/billing/platform_store_adapters.dart';
import 'services/family_cloud/cloud_drive_providers.dart';
import 'services/family_cloud/family_cloud_models.dart';
import 'services/family_cloud/family_cloud_provider.dart';
import 'services/family_cloud/family_cloud_sync_service.dart';
import 'services/family_cloud/google_drive_oauth_service.dart';
import 'services/family_cloud/webdav_family_cloud_provider.dart';
import 'services/library_packs/device_wifi_checker.dart';
import 'services/library_packs/library_pack_client.dart';
import 'services/library_packs/library_pack_manager.dart';
import 'services/share_intake/share_intake_service.dart';
import 'services/suggestion_service.dart';
import 'storage/app_state_store.dart';
import 'storage/offline_storage_manager.dart';
import 'storage/parent_studio_repository.dart';
import 'studio/studio_media_services.dart';
import 'ui/gate/goodnight_screen.dart';
import 'ui/gate/parent_gate.dart';
import 'ui/gate/parent_gate_guard.dart';
import 'ui/onboarding/onboarding_flow.dart';
import 'ui/parent/parent_zone_screen.dart';
import 'ui/shell/kid_viewport_shell.dart';
import 'ui/shell/sleepy_idle_overlay.dart';
import 'ui/shell/topic_picker_view.dart';
import 'ui/theme/storybook_theme.dart';
import 'ui/studio/contributor_studio_screen.dart';
import 'ui/studio/join_contributor_screen.dart';
import 'ui/studio/share_intake_screen.dart';

class YourTinySyllabusApp extends StatefulWidget {
  const YourTinySyllabusApp({
    super.key,
    this.wakeLockController,
    this.cardServer,
    this.stateStore,
    this.suggestionService,
    this.offlineStorageManager,
    this.familyCloudProviderFactory,
    this.googleOAuthService,
    this.shareIntakeService,
    this.billingProvider,
    this.libraryPackHttpClient,
    this.connectivityChecker,
    this.initialDeepLink,
    this.clock,
  });

  final SmartWakeLockController? wakeLockController;
  final LocalCardServer? cardServer;
  final AppStateStore? stateStore;
  final SuggestionService? suggestionService;
  final OfflineStorageManager? offlineStorageManager;
  final FamilyCloudProvider Function(FamilyCloudConfig config)?
      familyCloudProviderFactory;
  final GoogleDriveOAuthService? googleOAuthService;
  final ShareIntakeService? shareIntakeService;
  final BillingProvider? billingProvider;
  final LibraryPackHttpClient? libraryPackHttpClient;
  final NetworkConnectivityChecker? connectivityChecker;
  final String? initialDeepLink;
  final DateTime Function()? clock;

  @override
  State<YourTinySyllabusApp> createState() => _YourTinySyllabusAppState();
}

class _YourTinySyllabusAppState extends State<YourTinySyllabusApp>
    with WidgetsBindingObserver {
  final GlobalKey<NavigatorState> _navigatorKey = GlobalKey<NavigatorState>();

  late final SmartWakeLockController _wakeLock;
  late final LocalCardServer _cardServer;
  late final AppStateStore _stateStore;
  late final SuggestionService _suggestionService;
  late final GoogleDriveOAuthService _googleOAuthService;
  late final ShareIntakeService _shareIntakeService;
  StreamSubscription<ShareIntakePayload>? _shareIntakeSub;
  late final VoicePlayer _voicePlayer;
  late final PresentationEngine _engine;

  /// Cards finished since they last came on screen, so a card that reports
  /// its key moment twice is counted once for the repeat cap.
  final Set<String> _completedSinceViewed = <String>{};
  late final GoodnightTimerController _goodnightTimer;
  late final TransitionTimerController _transitionTimer;
  TransitionTargetStatus _activeTransitionCutoff =
      TransitionTargetStatus.inactive;
  Timer? _remoteTimerPollTimer;
  late final KidIdleController _idleController;
  OfflineStorageManager? _storageManager;
  ParentStudioRepository? _studioRepository;
  FamilyCloudSyncService? _familySyncService;
  LibraryPackManager? _libraryPackManager;
  EntitlementService? _entitlementService;
  String _activeCloudEndpointKey = '';
  final Map<String, LearningCard> _catalogById = {};
  final Set<String> _playedFamilyCardsThisVisit = {};
  bool _handledInitialDeepLink = false;
  bool _parentGateInProgress = false;
  bool _purchaseGateInProgress = false;

  /// The Parent Zone was opened through the gate on a kid device and is still
  /// showing on top of the Kids Zone.
  bool _pushedParentZoneOpen = false;

  /// Proof that the Parent Zone is open: cleared for as long as it shows,
  /// closed whenever the Kids Zone shows (see [_syncParentZoneClearance]).
  /// Money refuses to run without it (A-GATE-2), so nothing inside the Parent
  /// Zone asks the gate again and the Kids Zone can never reach a store.
  final ParentGateSession _parentGateSession = ParentGateSession();
  late final ParentGateGuard _parentGateGuard = ParentGateGuard(
    session: _parentGateSession,
    prompt: _promptParentGateForPurchase,
  );

  bool _ownsWakeLock = false;
  bool _ownsServer = false;
  bool _ownsGoogleOAuth = false;
  bool _ownsShareIntake = false;
  bool _ready = false;
  bool _goodnightActive = false;
  KidIdleState _idleState = KidIdleState.active;
  String? _selectedTopicFilter;
  String? _selectedGameTypeFilter;

  AppSettings _settings = const AppSettings();
  List<ParentStudioCardManifest> _parentStudioCards = const [];
  List<FeedCardItem> _feedItems = const [];
  Size? _lastAppliedOrientationSize;
  CardFeedController? _feedController;

  DateTime _now() => (widget.clock ?? DateTime.now)();

  void _applyTransitionCutoff(TransitionTargetStatus status) {
    if (!mounted) return;
    _idleController.pause();
    unawaited(_feedController?.pauseAllAudio() ?? _voicePlayer.stop());
    unawaited(_wakeLock.pause());
    setState(() {
      _activeTransitionCutoff = status;
      _goodnightActive = true;
      _idleState = KidIdleState.active;
    });
  }

  void _syncRemoteTimerPoll() {
    _remoteTimerPollTimer?.cancel();
    _remoteTimerPollTimer = null;
    if (!_settings.familyCloudConfig.isConfigured ||
        _settings.contributorMode) {
      return;
    }
    _remoteTimerPollTimer = Timer.periodic(
      const Duration(seconds: 60),
      (_) {
        if (!mounted || !_ready) return;
        unawaited(_pollRemoteTimerState());
      },
    );
  }

  Future<void> _pollRemoteTimerState() async {
    _rebuildFamilySyncService();
    final sync = _familySyncService;
    if (sync == null) return;
    if (!await sync.canUseNetwork()) return;

    final cfg = _settings.familyCloudConfig;
    final activeProfileId = _settings.activeProfile?.id;
    final candidates = <RemoteTransitionTimerPayload>[];

    if (!_settings.contributorMode && cfg.childFolders.isNotEmpty) {
      final foldersToPoll = cfg.childFolders.values.where(
        (folder) =>
            activeProfileId == null ||
            activeProfileId.isEmpty ||
            folder.profileId == activeProfileId,
      );
      final targetFolders =
          foldersToPoll.isNotEmpty ? foldersToPoll : cfg.childFolders.values;
      for (final folder in targetFolders) {
        final folderProvider = widget.familyCloudProviderFactory != null
            ? widget.familyCloudProviderFactory!(
                cfg.copyWith(endpointUrl: folder.folderShareUrl),
              )
            : FamilyCloudProviderFactory.create(cfg, childFolder: folder);
        try {
          if (folderProvider is TransitionTimerCloudProvider) {
            final remote = await folderProvider.downloadTimerState();
            if (remote != null) candidates.add(remote);
          }
        } catch (_) {
          // Ignore transient single-folder poll failures.
        } finally {
          _disposeProvider(folderProvider);
        }
      }
    } else {
      try {
        final remote = await sync.fetchTimerState();
        if (remote != null) candidates.add(remote);
      } catch (_) {}
    }

    if (!mounted || candidates.isEmpty) return;
    final matching = candidates
        .where((payload) => payload.appliesToProfile(activeProfileId))
        .toList();
    if (matching.isEmpty) return;
    matching.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    final newest = matching.first;
    final localUpdated = _settings.transitionTimerConfig.updatedAt;
    if (localUpdated == null || newest.updatedAt.isAfter(localUpdated)) {
      _updateSettings(
        _settings.copyWith(transitionTimerConfig: newest.timerConfig),
      );
    }
  }

  Future<String?> _publishRemoteTimerState(
    TransitionTimerConfig config,
  ) async {
    _rebuildFamilySyncService();
    final sync = _familySyncService;
    if (sync == null) {
      return 'Family Cloud is not configured on this device.';
    }
    final oneOffs = List<OneOffTransitionTimer>.from(config.allOneOffTimers)
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    final latestOneOff = oneOffs.isNotEmpty ? oneOffs.first : null;
    final targetIds = latestOneOff?.profileIds ?? const <String>[];
    final targetProfiles = targetIds.isEmpty
        ? _settings.profiles
        : [
            for (final p in _settings.profiles)
              if (targetIds.contains(p.id)) p,
          ];
    final phoneOwner = ChildNameFormatter.possessive(
      targetProfiles,
      fallback: "your child's",
    );
    if (!await sync.canUseNetwork()) {
      return 'Waiting for Wi-Fi. Connect to Wi-Fi (or allow mobile data in Family Cloud), or activate the timer directly on $phoneOwner phone.';
    }
    final payload = RemoteTransitionTimerPayload(
      updatedAt: config.updatedAt ?? _now().toUtc(),
      profileId: targetIds.length == 1 ? targetIds.first : null,
      profileIds: targetIds,
      timerConfig: config,
    );
    final cfg = _settings.familyCloudConfig;
    var sent = false;
    if (!_settings.contributorMode && cfg.childFolders.isNotEmpty) {
      for (final folder in cfg.childFolders.values) {
        if (!payload.appliesToProfile(folder.profileId)) {
          continue;
        }
        final folderProvider = widget.familyCloudProviderFactory != null
            ? widget.familyCloudProviderFactory!(
                cfg.copyWith(endpointUrl: folder.folderShareUrl),
              )
            : FamilyCloudProviderFactory.create(cfg, childFolder: folder);
        try {
          if (folderProvider is TransitionTimerCloudProvider) {
            await folderProvider.uploadTimerState(payload);
            sent = true;
          }
        } finally {
          _disposeProvider(folderProvider);
        }
      }
    } else {
      sent = await sync.publishTimerState(payload);
    }
    if (!sent) {
      return 'This Family Cloud provider does not support remote timer triggers yet.';
    }
    return null;
  }

  String _primaryLanguageForProfile(KidProfile? profile) {
    if (profile == null) return 'en';
    String bestLang = 'en';
    double bestWeight = -1;
    for (final entry in profile.languageWeights.entries) {
      if (entry.value > bestWeight) {
        bestWeight = entry.value;
        bestLang = entry.key;
      }
    }
    return bestLang;
  }

  FeedCardItem _transitionFeedItemFromDecision(
    TransitionSwipeDecision decision,
    KidProfile profile,
  ) {
    final category = decision.category ?? TransitionCategory.generalBreak;
    final role = decision.action == NextSwipeAction.goodbyeCard
        ? TransitionCardRole.goodbye
        : TransitionCardRole.windDown;
    final lang = _primaryLanguageForProfile(profile);
    final card = decision.card;
    if (card != null) {
      final queryParams = <String, String>{
        'lang': lang,
        if (lang == 'zh-TW') 'zhuyin': profile.showZhuyin ? '1' : '0',
      };
      final Uri url = switch (card.source) {
        CardSourceBucket.parentStudio => _cardServer.urlForLocalCard(
            'parent_studio',
            card.id,
            queryParams: queryParams,
          ),
        CardSourceBucket.library => _cardServer.urlForLocalCard(
            'library_bank',
            card.id,
            queryParams: queryParams,
          ),
        CardSourceBucket.bundledSample => _cardServer.urlForBundledCard(
            card.bundleFolder ?? card.id,
            queryParams: queryParams,
          ),
      };
      return FeedCardItem(
        cardId: card.id,
        title: card.titleForLanguage(lang),
        languageCode: lang,
        topic: card.topic,
        mechanic: card.mechanic,
        format: card.graduationKey,
        url: url,
        estimatedDurationSec: card.estimatedDurationSec,
        showZhuyin: profile.showZhuyin,
        transitionRole: role,
        transitionCategory: category,
        transitionStepIndex: decision.windDownStepIndex,
      );
    }
    return FeedCardItem(
      cardId: 'builtin_${category.wireName}_${role.wireName}_${decision.windDownStepIndex}',
      title: role == TransitionCardRole.goodbye ? 'Goodbye' : 'Wind Down',
      languageCode: lang,
      topic: 'transition',
      url: Uri.parse('about:blank'),
      estimatedDurationSec: role == TransitionCardRole.goodbye ? 20 : 30,
      transitionRole: role,
      transitionCategory: category,
      transitionStepIndex: decision.windDownStepIndex,
      isBuiltInTransitionFallback: true,
    );
  }

  FeedCardItem _endSentinelItem(
    TransitionCategory category,
    KidProfile profile,
  ) {
    return FeedCardItem(
      cardId: 'transition_end_sentinel',
      title: 'All Done',
      languageCode: _primaryLanguageForProfile(profile),
      topic: 'transition',
      url: Uri.parse('about:blank'),
      estimatedDurationSec: 0,
      transitionCategory: category,
      isTransitionEndSentinel: true,
    );
  }

  void _refreshNextTransitionSlotAfter(int currentIndex) {
    final profile = _settings.activeProfile;
    if (profile == null || _goodnightActive) return;
    final status = _transitionTimer.evaluate();
    if (!status.isActive) return;
    if (status.isCutoff) {
      _applyTransitionCutoff(status);
      return;
    }

    final remainingNormals = <LearningCard>[];
    for (var i = currentIndex + 1; i < _feedItems.length; i++) {
      final item = _feedItems[i];
      if (item.isTransitionCard || item.isTransitionEndSentinel) continue;
      final meta = _catalogById[item.cardId];
      if (meta != null) remainingNormals.add(meta);
    }

    final decision = TransitionTimerEngine.decideNextOnSwipe(
      status: status,
      upcomingNormalCandidates: remainingNormals,
      catalog: _catalogById.values.toList(),
      windDownShownCount: _transitionTimer.windDownShownCount,
      goodbyeShown: _transitionTimer.goodbyeShown,
      usedTransitionCardIds: _transitionTimer.usedTransitionCardIds,
      activeLanguages: profile.activeLanguages,
    );

    if (decision.action == NextSwipeAction.cutoffScreen) {
      final cat = decision.category ??
          status.category ??
          TransitionCategory.generalBreak;
      if (_transitionTimer.goodbyeShown ||
          (status.remainingSec ?? 0) <= 0) {
        final nextItems = List<FeedCardItem>.from(_feedItems);
        if (currentIndex + 1 < nextItems.length) {
          nextItems[currentIndex + 1] = _endSentinelItem(cat, profile);
        } else {
          nextItems.add(_endSentinelItem(cat, profile));
        }
        setState(() => _feedItems = nextItems);
      }
      return;
    }

    if (decision.action == NextSwipeAction.windDownCard ||
        decision.action == NextSwipeAction.goodbyeCard) {
      final transitionItem = _transitionFeedItemFromDecision(decision, profile);
      final nextItems = List<FeedCardItem>.from(_feedItems);
      final targetIdx = currentIndex + 1;
      if (targetIdx < nextItems.length) {
        if (nextItems[targetIdx].cacheKey == transitionItem.cacheKey) return;
        nextItems[targetIdx] = transitionItem;
      } else {
        nextItems.add(transitionItem);
      }
      setState(() => _feedItems = nextItems);
      return;
    }

    if (decision.action == NextSwipeAction.normalCard &&
        status.phase == TransitionPhase.budgeting) {
      final nextItems = <FeedCardItem>[
        ..._feedItems.take(currentIndex + 1),
      ];
      var added = 0;
      for (var i = currentIndex + 1; i < _feedItems.length; i++) {
        final candidate = _feedItems[i];
        if (!candidate.isTransitionCard &&
            !candidate.isTransitionEndSentinel &&
            candidate.estimatedDurationSec <= status.normalBudgetSec) {
          nextItems.add(candidate);
          added++;
        }
      }
      if (added == 0) {
        final fallbackDecision = TransitionTimerEngine.decideNextOnSwipe(
          status: status,
          upcomingNormalCandidates: const [],
          catalog: _catalogById.values.toList(),
          windDownShownCount: _transitionTimer.windDownShownCount,
          goodbyeShown: _transitionTimer.goodbyeShown,
          usedTransitionCardIds: _transitionTimer.usedTransitionCardIds,
          activeLanguages: profile.activeLanguages,
        );
        if (fallbackDecision.action == NextSwipeAction.windDownCard ||
            fallbackDecision.action == NextSwipeAction.goodbyeCard) {
          nextItems.add(
            _transitionFeedItemFromDecision(fallbackDecision, profile),
          );
        }
      }
      setState(() => _feedItems = nextItems);
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);

    _voicePlayer = VoicePlayer();
    _engine = PresentationEngine(sameCardCooldown: 20);
    StudioAudioSessionCoordinator.beforeRecord = () async {
      await _voicePlayer.stop();
      await _feedController?.pauseAllAudio();
    };
    _stateStore = widget.stateStore ?? AppStateStore();
    _suggestionService = widget.suggestionService ?? SuggestionService();
    if (widget.googleOAuthService != null) {
      _googleOAuthService = widget.googleOAuthService!;
    } else {
      _googleOAuthService = GoogleDriveOAuthService();
      _ownsGoogleOAuth = true;
    }
    if (widget.shareIntakeService != null) {
      _shareIntakeService = widget.shareIntakeService!;
    } else {
      _shareIntakeService = PlatformShareIntakeService();
      _ownsShareIntake = true;
    }
    _shareIntakeSub = _shareIntakeService.incomingPayloads.listen((payload) {
      if (!mounted || !_ready) return;
      unawaited(_handleIncomingSharePayload(payload));
    });
    _goodnightTimer = GoodnightTimerController(
      onGoodnightTriggered: () {
        _applyTransitionCutoff(
          const TransitionTargetStatus(
            phase: TransitionPhase.cutoff,
            category: TransitionCategory.bedtime,
            remainingSec: 0,
          ),
        );
      },
    );
    _transitionTimer = TransitionTimerController(
      clock: widget.clock,
      onCutoffReached: _applyTransitionCutoff,
    );
    _idleController = KidIdleController(
      sleepyAfter: const Duration(seconds: 20),
      asleepAfter: const Duration(seconds: 60),
      onStateChanged: _handleIdleStateChanged,
    );

    if (widget.wakeLockController != null) {
      _wakeLock = widget.wakeLockController!;
    } else {
      _wakeLock = SmartWakeLockController();
      _ownsWakeLock = true;
    }

    if (widget.cardServer != null) {
      _cardServer = widget.cardServer!;
    } else {
      _cardServer = LocalCardServer();
      _ownsServer = true;
    }

    unawaited(_bootstrap());
  }

  Future<void> _bootstrap() async {
    await _cardServer.start();
    final loaded = await _stateStore.load();

    if (widget.offlineStorageManager != null) {
      _storageManager = widget.offlineStorageManager!;
    } else {
      final docs = await getApplicationDocumentsDirectory();
      _storageManager = OfflineStorageManager(
        rootDir: Directory(p.join(docs.path, 'yts_offline_buckets')),
        bankDuration: loaded.offlineBankDuration,
        parentStudioCapBytes: loaded.parentStudioCapBytes,
      );
    }
    await _storageManager!.initialize();
    await _storageManager!.updateQuotas(
      bankDuration: loaded.offlineBankDuration,
      parentStudioCapBytes: loaded.parentStudioCapBytes,
    );
    _cardServer.registerLocalBucket(
      'library_bank',
      _storageManager!.libraryBucketDir,
    );
    _cardServer.registerLocalBucket(
      'parent_studio',
      _storageManager!.parentStudioBucketDir,
    );
    _studioRepository = ParentStudioRepository(storage: _storageManager!);
    _parentStudioCards = await _studioRepository!.listCards();
    _libraryPackManager = LibraryPackManager(
      storage: _storageManager!,
      httpClient: widget.libraryPackHttpClient ?? HttpLibraryPackClient(),
      stateDir: Directory(p.join(_storageManager!.rootDir.path, 'library_packs')),
      connectivityChecker:
          widget.connectivityChecker ?? DeviceWifiChecker(),
      source: loaded.libraryPackSource,
    );
    await _libraryPackManager!.initialize();
    // A recall takes its card out of the feed at once, mid-visit included.
    _libraryPackManager!.recalls.onFeedChanged = () {
      if (mounted) setState(_rebuildFeedQueue);
    };
    _entitlementService = EntitlementService(
      provider: widget.billingProvider ??
          StoreBillingProvider(adapter: createPlatformStoreAdapter()),
      stateDir: Directory(p.join(_storageManager!.rootDir.path, 'billing')),
    );
    _entitlementService!.onSnapshotChanged = (_) {
      if (mounted) setState(() {});
    };
    await _entitlementService!.initialize();
    unawaited(_entitlementService!.refresh());

    if (!mounted) return;

    _settings = loaded;
    _rebuildFamilySyncService();
    _goodnightTimer.configure(loaded.goodnightTimerMode);
    _transitionTimer.configure(
      loaded.transitionTimerConfig,
      profileId: loaded.activeProfile?.id,
    );
    final initialStatus = _transitionTimer.evaluate();
    if (initialStatus.isCutoff) {
      _goodnightActive = true;
      _activeTransitionCutoff = initialStatus;
    }
    _rebuildFeedQueue();

    setState(() => _ready = true);
    // A device that opens in the Parent Zone starts there with no gate.
    _syncParentZoneClearance();
    _syncIdleMonitor();
    _syncRemoteTimerPoll();
    if (widget.initialDeepLink != null &&
        widget.initialDeepLink!.trim().isNotEmpty &&
        !_handledInitialDeepLink) {
      _handledInitialDeepLink = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        // An invite opens a parent-side screen. While the Kids Zone is
        // showing, that is a move from the Kids Zone to the parent side, so
        // it meets the Parent Gate first. A device already showing the Parent
        // Zone opens it straight away (A-GATE-1).
        final needsParentGate = _settings.onboardingCompleted &&
            !_settings.contributorMode &&
            !_settings.showsParentZoneHome;
        if (needsParentGate) {
          unawaited(_openProtectedDeepLinkJoin(widget.initialDeepLink!));
        } else {
          unawaited(_openJoinContributor(initialLink: widget.initialDeepLink));
        }
      });
    }
    if (_settings.familyCloudConfig.isConfigured && !_settings.contributorMode) {
      unawaited(_syncFamilyCloud());
    }
    if (_settings.activeProfile != null && !_settings.contributorMode) {
      unawaited(_refillLibraryPacks());
    }
    if (_settings.onboardingCompleted &&
        !_settings.showsParentZoneHome &&
        !_settings.contributorMode) {
      unawaited(_wakeLock.markCardActive());
    }
    final initialShare = await _shareIntakeService.consumeInitialPayload();
    if (mounted && initialShare != null && initialShare.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        unawaited(_handleIncomingSharePayload(initialShare));
      });
    }
  }

  bool get _shouldMonitorKidIdle {
    if (!_ready || _goodnightActive) return false;
    if (_settings.contributorMode || !_settings.onboardingCompleted) return false;
    if (_settings.activeProfile == null) return false;
    if (_settings.showsParentZoneHome) return false;
    final showTopicPicker =
        _settings.startOnMode == StartOnMode.topicPicker &&
            _selectedTopicFilter == null &&
            _selectedGameTypeFilter == null;
    if (showTopicPicker) return false;
    return true;
  }

  void _syncIdleMonitor() {
    if (_shouldMonitorKidIdle) {
      if (!_idleController.isRunning) {
        _idleController.start();
      }
    } else {
      if (_idleController.isRunning) {
        _idleController.pause();
      }
    }
  }

  void _handleIdleStateChanged(KidIdleState next) {
    if (!mounted) return;
    setState(() => _idleState = next);
    switch (next) {
      case KidIdleState.active:
        unawaited(_feedController?.notifyIdleState('active'));
        break;
      case KidIdleState.sleepy:
        unawaited(_feedController?.notifyIdleState('sleepy'));
        break;
      case KidIdleState.asleep:
        unawaited(_feedController?.pauseAllAudio() ?? _voicePlayer.stop());
        unawaited(_feedController?.notifyIdleState('asleep'));
        unawaited(_wakeLock.pause());
        break;
    }
  }

  void _registerKidActivity() {
    unawaited(_wakeLock.registerInteraction());
    _idleController.recordActivity();
  }

  void _wakeFromSleepyOverlay() {
    _idleController.wake();
    unawaited(_wakeLock.markCardActive());
    unawaited(_feedController?.notifyIdleState('active'));
    unawaited(_feedController?.resumeActiveCard());
  }

  void _disposeProvider(FamilyCloudProvider provider) {
    if (provider is WebDavFamilyCloudProvider) {
      provider.dispose();
    } else if (provider is GoogleDriveFamilyCloudProvider) {
      provider.dispose();
    } else if (provider is OneDriveFamilyCloudProvider) {
      provider.dispose();
    }
  }

  void _rebuildFamilySyncService() {
    final repo = _studioRepository;
    final storage = _storageManager;
    final cfg = _settings.familyCloudConfig;
    if (repo == null || storage == null || !cfg.isConfigured) {
      if (_familySyncService != null) {
        _disposeProvider(_familySyncService!.provider);
      }
      _familySyncService = null;
      _activeCloudEndpointKey = '';
      return;
    }

    final folderKey = cfg.childFolders.entries
        .map((e) => '${e.key}:${e.value.folderId}:${e.value.folderShareUrl}')
        .toList()
      ..sort();
    final key =
        '${cfg.providerType.name}|${cfg.endpointUrl}|${cfg.username}|${cfg.password}|${cfg.bearerToken}|${cfg.wifiOnly}|${folderKey.join(",")}';
    if (_familySyncService != null && _activeCloudEndpointKey == key) return;
    if (_familySyncService != null) {
      _disposeProvider(_familySyncService!.provider);
    }

    try {
      final firstFolder =
          cfg.childFolders.isNotEmpty ? cfg.childFolders.values.first : null;
      final provider = widget.familyCloudProviderFactory != null
          ? widget.familyCloudProviderFactory!(cfg)
          : FamilyCloudProviderFactory.create(cfg, childFolder: firstFolder);
      _familySyncService = FamilyCloudSyncService(
        provider: provider,
        repository: repo,
        stateDir: Directory(p.join(storage.rootDir.path, 'family_sync')),
        connectivityChecker: widget.connectivityChecker ?? DeviceWifiChecker(),
        wifiOnly: cfg.wifiOnly,
      );
      _activeCloudEndpointKey = key;
    } catch (_) {
      _familySyncService = null;
      _activeCloudEndpointKey = '';
    }
  }

  Future<void> _refillLibraryPacks() async {
    final manager = _libraryPackManager;
    final profile = _settings.activeProfile;
    if (manager == null || profile == null) return;
    manager.source = _settings.libraryPackSource;
    final report = await manager.syncAndRefillBuffer(
      profile: profile,
      targetDuration: _settings.offlineBankDuration,
      allowCellular: _settings.allowCellularLibraryDownloads,
    );
    if (report.downloadedCardIds.isNotEmpty && mounted) {
      setState(_rebuildFeedQueue);
    }
  }

  Future<FamilySyncResult?> _syncFamilyCloud() async {
    _rebuildFamilySyncService();
    final sync = _familySyncService;
    final repo = _studioRepository;
    final storage = _storageManager;
    if (sync == null || repo == null || storage == null) return null;

    final cfg = _settings.familyCloudConfig;
    final autoApprove =
        _settings.familyPlaybackSettings.autoApproveFamilyUploads;

    // Before anything touches the network, the roster below included.
    if (!await sync.canUseNetwork()) {
      return FamilySyncResult(
        skippedDueToOffline: true,
        syncedAt: DateTime.now(),
      );
    }

    // Publish lightweight kid roster so remote contributors see up-to-date kids.
    if (!_settings.contributorMode && _settings.profiles.isNotEmpty) {
      try {
        await sync.provider.uploadRoster(
          _settings.profiles
              .map(
                (p) => FamilyKidRosterEntry(
                  id: p.id,
                  name: p.name,
                  avatar: p.avatar,
                ),
              )
              .toList(),
        );
      } catch (_) {}
    }

    FamilySyncResult result;
    if (!_settings.contributorMode && cfg.childFolders.isNotEmpty) {
      final uploaded = <String>[];
      final downloaded = <String>[];
      final skipped = <String>[];
      final offloaded = <String>[];
      final failed = <String, String>{};
      var skippedOffline = false;
      var syncedAt = DateTime.now();

      for (final folder in cfg.childFolders.values) {
        final folderProvider = widget.familyCloudProviderFactory != null
            ? widget.familyCloudProviderFactory!(
                cfg.copyWith(endpointUrl: folder.folderShareUrl),
              )
            : FamilyCloudProviderFactory.create(cfg, childFolder: folder);
        final folderSync = FamilyCloudSyncService(
          provider: folderProvider,
          repository: repo,
          stateDir: Directory(
            p.join(storage.rootDir.path, 'family_sync_${folder.profileId}'),
          ),
          connectivityChecker:
              widget.connectivityChecker ?? DeviceWifiChecker(),
          wifiOnly: cfg.wifiOnly,
        );
        final res = await () async {
          try {
            return await folderSync.syncNow(
              deviceProfileIds: [folder.profileId],
              targetProfileId: folder.profileId,
              sourceFolderId: folder.folderId,
              autoOffloadEnabled: _settings.autoOffloadBucket2,
              autoApproveFamilyUploads: autoApprove,
            );
          } finally {
            _disposeProvider(folderProvider);
          }
        }();
        uploaded.addAll(res.uploadedIds);
        downloaded.addAll(res.downloadedIds);
        skipped.addAll(res.skippedIds);
        offloaded.addAll(res.offloadedIds);
        failed.addAll(res.failedIds);
        skippedOffline = skippedOffline || res.skippedDueToOffline;
        syncedAt = res.syncedAt;
      }

      result = FamilySyncResult(
        uploadedIds: uploaded,
        downloadedIds: downloaded,
        skippedIds: skipped,
        offloadedIds: offloaded,
        failedIds: failed,
        skippedDueToOffline: skippedOffline,
        syncedAt: syncedAt,
      );
    } else {
      result = await sync.syncNow(
        deviceProfileIds: _settings.contributorMode
            ? null
            : _settings.profiles.map((p) => p.id).toList(),
        autoOffloadEnabled: _settings.autoOffloadBucket2,
        autoApproveFamilyUploads: autoApprove,
      );
    }

    await _reloadStudioCards();
    if (!_settings.contributorMode) {
      unawaited(_pollRemoteTimerState());
    }
    return result;
  }

  /// The Parent Zone is this device's home screen and is the screen showing
  /// (same order as the screen choice in [build]).
  bool get _parentZoneIsHome =>
      _ready &&
      !_settings.contributorMode &&
      _settings.onboardingCompleted &&
      _settings.activeProfile != null &&
      _settings.showsParentZoneHome;

  /// Keeps the clearance in step with the screen: cleared while the Parent
  /// Zone is open (as the home screen, or opened through the gate), closed
  /// otherwise. Called after every change of zone.
  void _syncParentZoneClearance() {
    if (_parentZoneIsHome || _pushedParentZoneOpen) {
      _parentGateSession.grant();
    } else {
      _parentGateSession.revoke();
    }
  }

  /// Safety net only: the Parent Gate shown in front of a money action that
  /// was somehow reached without the Parent Zone being open. Inside the
  /// Parent Zone clearance is always there, so this never shows.
  Future<bool> _promptParentGateForPurchase(BuildContext context) async {
    // Its own flag: the Parent Zone keeps _parentGateInProgress set for as
    // long as it is open.
    if (_purchaseGateInProgress) return false;
    _purchaseGateInProgress = true;
    try {
      return await ParentGateScreen.show(context, voicePlayer: _voicePlayer);
    } finally {
      _purchaseGateInProgress = false;
    }
  }

  Future<void> _openProtectedDeepLinkJoin(String initialLink) async {
    final navContext = _navigatorKey.currentContext;
    if (navContext == null || _parentGateInProgress) return;
    _parentGateInProgress = true;
    _idleController.pause();
    try {
      await (_feedController?.pauseAllAudio() ?? _voicePlayer.stop());
      if (!navContext.mounted) return;
      final passed = await ParentGateScreen.show(
        navContext,
        voicePlayer: _voicePlayer,
      );
      if (!passed || !mounted) return;
      await _openJoinContributor(initialLink: initialLink);
    } finally {
      _parentGateInProgress = false;
      if (mounted) _syncIdleMonitor();
    }
  }

  Future<void> _openJoinContributor({String? initialLink}) async {
    final navContext = _navigatorKey.currentContext;
    if (navContext == null) return;
    await Navigator.of(navContext).push<void>(
      MaterialPageRoute(
        builder: (ctx) => JoinContributorScreen(
          initialInviteLink: initialLink,
          providerFactory: widget.familyCloudProviderFactory,
          googleOAuthService: _googleOAuthService,
          onJoined: (invite) {
            final updated = _settings.copyWith(
              onboardingCompleted: true,
              contributorMode: true,
              familyCloudConfig: invite.toCloudConfig(),
              contributorKidRoster: invite.kids,
            );
            _updateSettings(updated);
            Navigator.of(ctx).popUntil((route) => route.isFirst);
          },
          onJoinedChildFolder: (folderLink, {required bearerToken}) {
            final updatedConfig = FamilyCloudConfig(
              enabled: true,
              providerType: folderLink.provider,
              accountEmailHint: folderLink.accountEmailHint,
              bearerToken: bearerToken,
              familyName: folderLink.folderName,
              childFolders: {folderLink.profileId: folderLink},
            );
            final updated = _settings.copyWith(
              onboardingCompleted: true,
              contributorMode: true,
              familyCloudConfig: updatedConfig,
              contributorKidRoster: [
                FamilyKidRosterEntry(
                  id: folderLink.profileId,
                  name: folderLink.childName,
                ),
              ],
            );
            _updateSettings(updated);
            Navigator.of(ctx).popUntil((route) => route.isFirst);
          },
          onJoinedChildFolders: (
            folderLinks, {
            required bearerToken,
            refreshToken = '',
            tokenExpiresAt,
            accountEmail = '',
          }) {
            if (folderLinks.isEmpty) return;
            final updatedConfig = FamilyCloudConfig(
              enabled: true,
              providerType: folderLinks.first.provider,
              accountEmailHint: accountEmail.isNotEmpty
                  ? accountEmail
                  : folderLinks.first.accountEmailHint,
              bearerToken: bearerToken,
              oauthRefreshToken: refreshToken,
              oauthTokenExpiresAt: tokenExpiresAt,
              familyName: folderLinks.length == 1
                  ? folderLinks.first.folderName
                  : 'Shared Family Folders',
              childFolders: {
                for (final link in folderLinks) link.profileId: link,
              },
            );
            final updated = _settings.copyWith(
              onboardingCompleted: true,
              contributorMode: true,
              familyCloudConfig: updatedConfig,
              contributorKidRoster: [
                for (final link in folderLinks)
                  FamilyKidRosterEntry(
                    id: link.profileId,
                    name: link.childName,
                  ),
              ],
            );
            _updateSettings(updated);
            Navigator.of(ctx).popUntil((route) => route.isFirst);
          },
        ),
      ),
    );
  }

  Future<void> _handleIncomingSharePayload(ShareIntakePayload payload) async {
    if (payload.isEmpty || _studioRepository == null) return;
    // Share Sheet intake targets parent-managed cards: enforce A-GATE-1
    // whenever the Kids Zone is currently on screen.
    final needsParentGate = _settings.onboardingCompleted &&
        !_settings.contributorMode &&
        !_settings.showsParentZoneHome &&
        !_pushedParentZoneOpen;
    if (needsParentGate) {
      await _openProtectedShareIntake(payload);
    } else {
      await _openShareIntakeScreen(payload);
    }
  }

  Future<void> _openProtectedShareIntake(ShareIntakePayload payload) async {
    final navContext = _navigatorKey.currentContext;
    if (navContext == null || _parentGateInProgress) return;
    _parentGateInProgress = true;
    _idleController.pause();
    try {
      await (_feedController?.pauseAllAudio() ?? _voicePlayer.stop());
      if (!navContext.mounted) return;
      final passed = await ParentGateScreen.show(
        navContext,
        voicePlayer: _voicePlayer,
      );
      if (!passed || !mounted) return;
      await _openShareIntakeScreen(payload);
    } finally {
      _parentGateInProgress = false;
      if (mounted) _syncIdleMonitor();
    }
  }

  Future<void> _openShareIntakeScreen(ShareIntakePayload payload) async {
    final navContext = _navigatorKey.currentContext;
    final repo = _studioRepository;
    if (navContext == null || repo == null) return;

    final profiles = _settings.contributorMode &&
            _settings.contributorKidRoster.isNotEmpty
        ? _settings.contributorKidRoster
            .map(
              (k) => KidProfile(
                id: k.id,
                name: k.name,
                avatar: k.avatar,
                birthday: DateTime(2022, 6, 15),
              ),
            )
            .toList()
        : _settings.profiles;

    final savedCards =
        await Navigator.of(navContext).push<List<ParentStudioCardManifest>>(
      MaterialPageRoute(
        builder: (_) => ShareIntakeScreen(
          payload: payload,
          profiles: profiles,
          repository: repo,
        ),
      ),
    );
    if (savedCards != null && savedCards.isNotEmpty && mounted) {
      await _reloadStudioCards();
      if (_settings.familyCloudConfig.isConfigured) {
        unawaited(_syncFamilyCloud());
      }
    }
  }

  Future<void> _reloadStudioCards() async {
    final repo = _studioRepository;
    if (repo == null) return;
    final cards = await repo.listCards();
    if (!mounted) return;
    setState(() {
      _parentStudioCards = cards;
      _rebuildFeedQueue();
    });
  }

  void _previewStudioCard(ParentStudioCardManifest card) {
    final navContext = _navigatorKey.currentContext;
    if (navContext == null || !_cardServer.isRunning) return;
    final item = FeedCardItem(
      cardId: card.id,
      title: card.title.isEmpty ? 'Made by You' : card.title,
      languageCode: 'en',
      topic: 'parent_studio',
      mechanic: card.peekabooEnabled ? 'wipe' : null,
      url: _cardServer.urlForLocalCard('parent_studio', card.id),
    );
    unawaited(
      Navigator.of(navContext).push<void>(
        MaterialPageRoute(
          builder: (ctx) => Scaffold(
            backgroundColor: const Color(0xFF0B0D12),
            appBar: AppBar(
              backgroundColor: const Color(0xFF0B0D12),
              foregroundColor: Colors.white,
              title: Text(item.title),
            ),
            body: KidViewportShell(
              child: CardFeedView(
                items: [item],
                voicePlayer: _voicePlayer,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Set<String> get _availableTopics => {
        ...KidProfile.defaultTopics,
        for (final c in _buildCatalog())
          if (c.source != CardSourceBucket.parentStudio && c.topic.isNotEmpty)
            c.topic,
        for (final c in _buildCatalog())
          if (c.source != CardSourceBucket.parentStudio) ...c.topics,
      };

  ({Map<String, int> topics, Map<String, int> gameTypes})
      _pickerCountsForProfile(KidProfile profile) {
    final taxonomy = _libraryPackManager?.taxonomy ?? PackTaxonomy.defaults;
    final catalog = _buildCatalog();
    final topicCounts = <String, int>{
      for (final t in taxonomy.topics) t.id: 0,
    };
    final gameCounts = <String, int>{
      for (final g in taxonomy.gameTypes) g.id: 0,
    };
    final childAge = profile.ageInYears(_now());
    for (final card in catalog) {
      if (!card.isEligibleForFeed || card.isExcludedFromNormalFeed) continue;
      if (card.source == CardSourceBucket.parentStudio) continue;
      if (!card.suitsAge(childAge)) continue;
      for (final t in topicCounts.keys) {
        if (card.matchesTopic(t)) {
          topicCounts[t] = (topicCounts[t] ?? 0) + 1;
        }
      }
      for (final g in card.gameTypes) {
        if (gameCounts.containsKey(g)) {
          gameCounts[g] = (gameCounts[g] ?? 0) + 1;
        }
      }
    }
    return (topics: topicCounts, gameTypes: gameCounts);
  }

  List<LearningCard> _buildCatalog() {
    final byId = <String, LearningCard>{};
    final raw = <LearningCard>[
      ...LearningCard.bundledSamples,
      ...?_libraryPackManager?.cachedLibraryCards,
      ..._parentStudioCards.map((c) => c.toLearningCard()),
    ];
    final recalls = _libraryPackManager?.recalls;
    for (final card in raw) {
      // A recalled card (A-RECALL-1) is not offered, the built-in samples
      // included. Cards a family made are theirs and are never recalled.
      if (card.source != CardSourceBucket.parentStudio &&
          (recalls?.isRecalled(card.id) ?? false)) {
        continue;
      }
      final existing = byId[card.id];
      if (existing == null ||
          (existing.source == CardSourceBucket.bundledSample &&
              card.source == CardSourceBucket.library)) {
        byId[card.id] = card;
      }
    }
    return byId.values.toList();
  }

  List<FeedCardItem> _toFeedCardItems(
    List<PresentedCard> presented,
    KidProfile profile,
  ) {
    return presented.map((p) {
      final queryParams = <String, String>{
        'lang': p.languageCode,
        if (p.languageCode == 'zh-TW')
          'zhuyin': profile.showZhuyin ? '1' : '0',
      };
      final Uri url = switch (p.card.source) {
        CardSourceBucket.parentStudio => _cardServer.urlForLocalCard(
            'parent_studio',
            p.card.id,
            queryParams: queryParams,
          ),
        CardSourceBucket.library => _cardServer.urlForLocalCard(
            'library_bank',
            p.card.id,
            queryParams: queryParams,
          ),
        CardSourceBucket.bundledSample => _cardServer.urlForBundledCard(
            p.card.bundleFolder ?? p.card.id,
            queryParams: queryParams,
          ),
      };
      return FeedCardItem(
        cardId: p.card.id,
        title: p.card.titleForLanguage(p.languageCode),
        languageCode: p.languageCode,
        topic: p.card.topic,
        mechanic: p.card.mechanic,
        format: p.card.graduationKey,
        interactiveGestures: p.card.interactiveGestures,
        url: url,
        estimatedDurationSec: p.card.estimatedDurationSec,
        showZhuyin: profile.showZhuyin,
        transitionRole: p.card.transitionRole,
        transitionCategory: p.card.transitionCategory,
      );
    }).toList();
  }

  void _rebuildFeedQueue() {
    _playedFamilyCardsThisVisit.clear();
    final profile = _settings.activeProfile;
    if (profile == null || !_cardServer.isRunning) {
      _feedItems = const [];
      return;
    }

    final catalog = _buildCatalog();
    _catalogById
      ..clear()
      ..addEntries(catalog.map((c) => MapEntry(c.id, c)));

    assert(() {
      for (final m in PresentationEngine.seriesAgeMismatches(catalog)) {
        debugPrint('Pack fault: $m');
      }
      return true;
    }());

    final presented = _engine.buildQueue(
      profile: profile,
      catalog: catalog,
      count: 30,
      topicFilter: _selectedTopicFilter,
      gameTypeFilter: _selectedGameTypeFilter,
      familyPlaybackSettings: _settings.familyPlaybackSettings,
      pendingLadderRungs:
          _libraryPackManager?.shippedLadderRungsFor(profile) ?? const {},
    );

    final normalItems = _toFeedCardItems(presented, profile);
    final status = _transitionTimer.evaluate();
    if (!status.isActive || status.isCutoff) {
      _feedItems = normalItems;
      return;
    }

    if (status.phase == TransitionPhase.budgeting) {
      final filtered = normalItems
          .where((i) => i.estimatedDurationSec <= status.normalBudgetSec)
          .toList();
      if (filtered.isNotEmpty) {
        _feedItems = filtered;
        return;
      }
    }

    final decision = TransitionTimerEngine.decideNextOnSwipe(
      status: status,
      upcomingNormalCandidates: const [],
      catalog: catalog,
      windDownShownCount: _transitionTimer.windDownShownCount,
      goodbyeShown: _transitionTimer.goodbyeShown,
      usedTransitionCardIds: _transitionTimer.usedTransitionCardIds,
      activeLanguages: profile.activeLanguages,
    );
    if (decision.action == NextSwipeAction.windDownCard ||
        decision.action == NextSwipeAction.goodbyeCard) {
      _feedItems = [_transitionFeedItemFromDecision(decision, profile)];
    } else {
      _feedItems = normalItems;
    }
  }

  void _appendMoreFeedItems() {
    final profile = _settings.activeProfile;
    if (profile == null || !_cardServer.isRunning) return;
    final catalog = _buildCatalog();
    if (catalog.isEmpty) return;

    final virtualRecords = <SeenCardRecord>[
      for (final item in _feedItems.reversed.take(KidProfile.maxRecentlySeen))
        SeenCardRecord(
          cardId: item.cardId,
          title: item.title,
          languageCode: item.languageCode,
          topic: item.topic,
          seenAt: DateTime.now(),
        ),
    ];
    var virtualProfile = profile.copyWith(
      recentlySeen: [
        ...virtualRecords,
        ...profile.recentlySeen,
      ].take(KidProfile.maxRecentlySeen).toList(),
    );
    // Cards already queued count as seen for the fixed age order, so the
    // next batch carries on from where this one stops.
    for (final item in _feedItems) {
      if (item.topic == 'parent_studio') continue;
      virtualProfile = virtualProfile.recordLibraryCardSeen(item.cardId);
    }

    final more = _engine.buildQueue(
      profile: virtualProfile,
      catalog: catalog,
      count: 20,
      topicFilter: _selectedTopicFilter,
      gameTypeFilter: _selectedGameTypeFilter,
      familyPlaybackSettings: _settings.familyPlaybackSettings,
      pendingLadderRungs:
          _libraryPackManager?.shippedLadderRungsFor(virtualProfile) ?? const {},
    );
    if (more.isEmpty) return;
    setState(() {
      _feedItems = [..._feedItems, ..._toFeedCardItems(more, profile)];
    });
  }

  void _updateSettings(AppSettings updated, {bool rebuildQueue = true}) {
    final timerChanged =
        updated.goodnightTimerMode != _settings.goodnightTimerMode;
    final transitionConfigChanged =
        updated.transitionTimerConfig != _settings.transitionTimerConfig ||
            updated.activeProfileId != _settings.activeProfileId;
    final onlyParentZonePrefChanged =
        updated.parentZoneLandingPage != _settings.parentZoneLandingPage ||
            updated.lastVisitedParentTab != _settings.lastVisitedParentTab ||
            updated.parentZoneLayoutDensity !=
                _settings.parentZoneLayoutDensity;
    final effectiveRebuildQueue = rebuildQueue &&
        !(onlyParentZonePrefChanged &&
            updated.activeProfileId == _settings.activeProfileId &&
            updated.startOnMode == _settings.startOnMode &&
            updated.familyPlaybackSettings == _settings.familyPlaybackSettings &&
            !transitionConfigChanged);
    final quotaChanged =
        updated.offlineBankDuration != _settings.offlineBankDuration ||
            updated.parentStudioCapMb != _settings.parentStudioCapMb;
    final prevProfile = _settings.activeProfile;
    final nextProfile = updated.activeProfile;
    final shouldRefillLibrary = !updated.contributorMode &&
        nextProfile != null &&
        (updated.offlineBankDuration != _settings.offlineBankDuration ||
            updated.allowCellularLibraryDownloads !=
                _settings.allowCellularLibraryDownloads ||
            updated.libraryPackMode != _settings.libraryPackMode ||
            updated.libraryPacksBaseUrl != _settings.libraryPacksBaseUrl ||
            updated.libraryPacksCdnBaseUrl !=
                _settings.libraryPacksCdnBaseUrl ||
            updated.activeProfileId != _settings.activeProfileId ||
            prevProfile == null ||
            prevProfile.enabledTopics.length !=
                nextProfile.enabledTopics.length ||
            !prevProfile.enabledTopics.containsAll(nextProfile.enabledTopics) ||
            prevProfile.languageWeights.toString() !=
                nextProfile.languageWeights.toString());
    // The Parent Zone stops being this device's home screen: the Kids Zone
    // was opened from it, or the device was set to open in the Kids Zone.
    final leavesParentHome =
        _settings.showsParentZoneHome && !updated.showsParentZoneHome;
    if (leavesParentHome) {
      _goodnightTimer.resetSession();
    }
    // At once, so a download pass that is still running stops too.
    _libraryPackManager?.source = updated.libraryPackSource;
    setState(() {
      _settings = updated;
      if (leavesParentHome) {
        // A fresh visit: the Topic Picker again, if that is the start screen.
        _selectedTopicFilter = null;
        _selectedGameTypeFilter = null;
        _goodnightActive = false;
        _activeTransitionCutoff = TransitionTargetStatus.inactive;
        _idleState = KidIdleState.active;
      }
      if (timerChanged) {
        _goodnightActive = false;
        _goodnightTimer.configure(updated.goodnightTimerMode);
      }
      if (transitionConfigChanged) {
        _transitionTimer.configure(
          updated.transitionTimerConfig,
          profileId: updated.activeProfile?.id,
        );
        final nextStatus = _transitionTimer.evaluate();
        if (nextStatus.isCutoff) {
          _goodnightActive = true;
          _activeTransitionCutoff = nextStatus;
        } else if (leavesParentHome || _activeTransitionCutoff.isActive) {
          _goodnightActive = false;
          _activeTransitionCutoff = TransitionTargetStatus.inactive;
        }
      }
      if (effectiveRebuildQueue) {
        _rebuildFeedQueue();
      }
    });
    // The parent side opened or closed with this change: clearance follows.
    _syncParentZoneClearance();
    if (effectiveRebuildQueue) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _feedController?.jumpToStart();
      });
    }
    if (leavesParentHome) {
      unawaited(_wakeLock.markCardActive());
    }
    _syncIdleMonitor();
    _syncRemoteTimerPoll();
    _rebuildFamilySyncService();
    if (quotaChanged && _storageManager != null) {
      unawaited(
        _storageManager!.updateQuotas(
          bankDuration: updated.offlineBankDuration,
          parentStudioCapBytes: updated.parentStudioCapBytes,
        ),
      );
    }
    if (shouldRefillLibrary) {
      unawaited(_refillLibraryPacks());
    }
    unawaited(_stateStore.save(updated));
  }

  void _handleOnboardingComplete(
    KidProfile firstProfile,
    DeviceStartZone startZone,
  ) {
    final updated = _settings.addProfile(firstProfile, makeActive: true).copyWith(
          onboardingCompleted: true,
          deviceStartZone: startZone,
          kidsZoneOpen: false,
        );
    _updateSettings(updated);
    if (!updated.showsParentZoneHome) {
      unawaited(_wakeLock.markCardActive());
    }
  }

  /// The one "Kids Zone" switch in the Parent Zone. [profileId] is the child
  /// who is playing (picked there when the family has more than one). On a
  /// device that opens in the Parent Zone the switch is saved, so the only way
  /// back is the 3-second hold and the Parent Gate.
  void _enterKidsZone(String profileId) {
    final childChanged = profileId != _settings.activeProfile?.id;
    final fromParentHome = _settings.showsParentZoneHome;
    if (childChanged && !fromParentHome) {
      _selectedTopicFilter = null;
      _selectedGameTypeFilter = null;
    }
    if (childChanged || fromParentHome) {
      _updateSettings(
        _settings.copyWith(
          activeProfileId: profileId,
          kidsZoneOpen:
              _settings.deviceStartZone == DeviceStartZone.parentZone,
        ),
      );
    }
    // On a kid device the Parent Zone is a pushed screen: close it, and its
    // clearance with it.
    _pushedParentZoneOpen = false;
    _syncParentZoneClearance();
    _navigatorKey.currentState?.popUntil((route) => route.isFirst);
  }

  /// The episode count a series wraps on: the stated `series_total`, or the
  /// highest episode in the catalog when none is stated.
  int? _seriesTotalFor(LearningCard card) {
    final sid = card.seriesId;
    if (sid == null || sid.isEmpty) return card.seriesTotal;
    return SeriesUnits(_catalogById.values).totalOf(sid) ?? card.seriesTotal;
  }

  void _handleCardViewed(FeedCardItem item, int index) {
    final profile = _settings.activeProfile;
    if (profile == null) return;
    if (item.isTransitionEndSentinel) {
      final status = _transitionTimer.evaluate();
      _applyTransitionCutoff(
        status.isActive
            ? status
            : TransitionTargetStatus(
                phase: TransitionPhase.cutoff,
                category:
                    item.transitionCategory ?? TransitionCategory.generalBreak,
                remainingSec: 0,
              ),
      );
      return;
    }
    if (item.isTransitionCard) {
      _transitionTimer.recordTransitionCardShown(
        item.transitionRole ?? TransitionCardRole.windDown,
        item.cardId,
      );
      _refreshNextTransitionSlotAfter(index);
      return;
    }
    var updatedProfile = profile.recordSeen(
      SeenCardRecord(
        cardId: item.cardId,
        title: item.title,
        languageCode: item.languageCode,
        topic: item.topic,
        seenAt: DateTime.now(),
      ),
    );
    final cardMeta = _catalogById[item.cardId];
    _completedSinceViewed.remove(item.cardId);
    if (cardMeta != null && cardMeta.source != CardSourceBucket.parentStudio) {
      updatedProfile = updatedProfile.recordLibraryCardSeen(item.cardId);
    }
    if (cardMeta != null &&
        cardMeta.seriesId != null &&
        cardMeta.seriesOrder != null) {
      updatedProfile = updatedProfile.recordSeriesProgress(
        cardMeta.seriesId!,
        cardMeta.seriesOrder!,
        seriesTotal: _seriesTotalFor(cardMeta),
      );
    }
    _updateSettings(
      _settings.updateProfile(updatedProfile),
      rebuildQueue: false,
    );
    if (item.topic == 'parent_studio') {
      unawaited(_storageManager?.markParentStudioCardViewed(item.cardId));
      final studioMatch =
          _parentStudioCards.where((c) => c.id == item.cardId).toList();
      if (studioMatch.isNotEmpty &&
          !studioMatch.first.peekabooEnabled &&
          studioMatch.first.type == StudioCardType.photo &&
          _playedFamilyCardsThisVisit.add(item.cardId)) {
        unawaited(_markParentStudioCardPlayed(item.cardId));
      }
    } else if (cardMeta?.source == CardSourceBucket.library) {
      unawaited(_storageManager?.markLibraryCardViewed(item.cardId));
      unawaited(
        _libraryPackManager?.onCardPlayed(
          profile: updatedProfile,
          targetDuration: _settings.offlineBankDuration,
          allowCellular: _settings.allowCellularLibraryDownloads,
        ),
      );
    }
    _goodnightTimer.recordCardViewed();
    _refreshNextTransitionSlotAfter(index);
  }

  void _handleCardCompleted(FeedCardItem item) {
    final profile = _settings.activeProfile;
    final cardMeta = _catalogById[item.cardId];
    if (profile != null && cardMeta != null) {
      var updatedProfile = profile;
      if (cardMeta.seriesId != null && cardMeta.seriesOrder != null) {
        updatedProfile = updatedProfile.recordSeriesProgress(
          cardMeta.seriesId!,
          cardMeta.seriesOrder!,
          seriesTotal: _seriesTotalFor(cardMeta),
        );
      }
      // Repeat cap count (off-device never): one per finished library card,
      // once per viewing; a series counts when its last part is finished.
      final exposureKey = GraduationPolicy.exposureKeyFor(
        cardMeta,
        profile.ageInYears(),
        seriesTotal: _seriesTotalFor(cardMeta),
      );
      if (exposureKey != null && _completedSinceViewed.add(item.cardId)) {
        updatedProfile = updatedProfile.recordExposure(exposureKey);
      }
      // Ladder "seen" = the child reached the card's key moment (ladders.md
      // rule 8), so rungs are recorded on completion, not on scroll-past.
      if (cardMeta.hasLadderRung) {
        updatedProfile =
            updatedProfile.recordLadderRungSeen(cardMeta.ladderRungId!);
      }
      if (!identical(updatedProfile, profile)) {
        _updateSettings(
          _settings.updateProfile(updatedProfile),
          rebuildQueue: false,
        );
      }
    }
    if (cardMeta?.source == CardSourceBucket.library && profile != null) {
      unawaited(
        _libraryPackManager?.onCardPlayed(
          profile: _settings.activeProfile ?? profile,
          targetDuration: _settings.offlineBankDuration,
          allowCellular: _settings.allowCellularLibraryDownloads,
        ),
      );
    } else if (item.topic == 'parent_studio' &&
        _studioRepository != null &&
        _playedFamilyCardsThisVisit.add(item.cardId)) {
      unawaited(_markParentStudioCardPlayed(item.cardId));
    }
  }

  Future<void> _markParentStudioCardPlayed(String cardId) async {
    final repo = _studioRepository;
    if (repo == null) return;
    final manifest = await repo.getCard(cardId);
    if (manifest == null) return;
    final shouldArchive = _settings.familyPlaybackSettings.repeatBehavior ==
        FamilyCardRepeatBehavior.playOnceThenArchive;
    await repo.updateCardMetadata(
      manifest.copyWith(
        playedCount: manifest.playedCount + 1,
        approvalStatus: shouldArchive
            ? FamilyCardApprovalStatus.archived
            : manifest.approvalStatus,
      ),
    );
    final refreshed = await repo.listCards();
    if (!mounted) return;
    setState(() {
      _parentStudioCards = refreshed;
    });
  }

  Future<void> _openParentGateAndZone({bool resumeFromGoodnight = false}) async {
    final navContext = _navigatorKey.currentContext;
    if (navContext == null || _parentGateInProgress) return;
    _parentGateInProgress = true;
    _idleController.pause();

    try {
      await (_feedController?.pauseAllAudio() ?? _voicePlayer.stop());
      if (!navContext.mounted) return;

      final passed = await ParentGateScreen.show(
        navContext,
        voicePlayer: _voicePlayer,
      );
      if (!passed || !mounted) return;

      if (resumeFromGoodnight) {
        final unlockedConfig = TransitionTimerEngine.unlockViaParentGate(
          _settings.transitionTimerConfig,
          now: _now(),
          profileId: _settings.activeProfile?.id,
        );
        _transitionTimer.resetWindDownProgress();
        _goodnightTimer.resetSession();
        _updateSettings(
          _settings.copyWith(transitionTimerConfig: unlockedConfig),
        );
        setState(() {
          _goodnightActive = false;
          _activeTransitionCutoff = TransitionTargetStatus.inactive;
          _idleState = KidIdleState.active;
        });
        unawaited(_wakeLock.markCardActive());
        unawaited(_feedController?.resumeActiveCard());
        return;
      }

      if (_settings.deviceStartZone == DeviceStartZone.parentZone) {
        // Out of the Kids Zone on a grown-up's device: the Parent Zone is the
        // home screen again, which clears the session (_updateSettings).
        _updateSettings(
          _settings.copyWith(kidsZoneOpen: false),
          rebuildQueue: false,
        );
        return;
      }

      final parentContext = _navigatorKey.currentContext;
      if (parentContext == null || !parentContext.mounted) return;

      // Kids Zone to Parent Zone, through the gate: the parent side is open.
      _pushedParentZoneOpen = true;
      _syncParentZoneClearance();
      await Navigator.of(parentContext).push<void>(
        MaterialPageRoute(
          builder: (_) => ParentZoneScreen(
            initialSettings: _settings,
            stateStore: _stateStore,
            suggestionService: _suggestionService,
            studioRepository: _studioRepository,
            onSettingsChanged: (updated) => _updateSettings(updated),
            onStudioCardsChanged: () {
              unawaited(_reloadStudioCards());
              if (_settings.familyCloudConfig.isConfigured) {
                unawaited(_syncFamilyCloud());
              }
            },
            onPreviewStudioCard: _previewStudioCard,
            onSyncFamilyCloud: _syncFamilyCloud,
            familyCloudProviderFactory: widget.familyCloudProviderFactory,
            googleOAuthService: _googleOAuthService,
            onOpenContributorJoin: () => unawaited(_openJoinContributor()),
            entitlementService: _entitlementService,
            parentGateGuard: _parentGateGuard,
            availableTopics: _availableTopics,
            onEnterKidsZone: _enterKidsZone,
            recallLedger: _libraryPackManager?.recalls,
            onPublishRemoteTimer: _publishRemoteTimerState,
            clock: widget.clock,
          ),
        ),
      );
      if (mounted) {
        unawaited(_wakeLock.markCardActive());
        unawaited(_feedController?.resumeActiveCard());
      }
    } finally {
      // Leaving the Parent Zone ends the clearance, unless the device was just
      // set to open in the Parent Zone and still shows it.
      _pushedParentZoneOpen = false;
      _syncParentZoneClearance();
      _parentGateInProgress = false;
      if (mounted) {
        _syncIdleMonitor();
        if (!_settings.showsParentZoneHome && !_goodnightActive) {
          unawaited(_feedController?.resumeActiveCard());
        }
      }
    }
  }

  @override
  void dispose() {
    StudioAudioSessionCoordinator.beforeRecord = null;
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_shareIntakeSub?.cancel());
    if (_ownsShareIntake) {
      _shareIntakeService.dispose();
    }
    if (_ownsGoogleOAuth) {
      _googleOAuthService.dispose();
    }
    _remoteTimerPollTimer?.cancel();
    _transitionTimer.dispose();
    _goodnightTimer.dispose();
    _idleController.dispose();
    unawaited(_entitlementService?.dispose());
    if (_familySyncService != null) {
      _disposeProvider(_familySyncService!.provider);
    }
    unawaited(_voicePlayer.dispose());
    if (_ownsWakeLock) {
      unawaited(_wakeLock.dispose());
    }
    if (_ownsServer) {
      unawaited(_cardServer.stop());
    }
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive ||
        state == AppLifecycleState.detached) {
      // Clearance is not touched here: it follows the zone on screen, so a
      // Parent Zone left open is still open after the app comes back, and
      // the Kids Zone is still gated (A-GATE-1).
      _idleController.pause();
      _transitionTimer.pause();
      _remoteTimerPollTimer?.cancel();
      _remoteTimerPollTimer = null;
      unawaited(_wakeLock.onAppBackgrounded());
      unawaited(_feedController?.pauseAllAudio() ?? _voicePlayer.stop());
    } else if (state == AppLifecycleState.resumed) {
      _syncIdleMonitor();
      _transitionTimer.resume();
      _syncRemoteTimerPoll();
      if (_settings.onboardingCompleted && !_goodnightActive) {
        unawaited(_wakeLock.onAppResumed());
      }
      if (_ready &&
          _settings.onboardingCompleted &&
          !_goodnightActive &&
          !_pushedParentZoneOpen &&
          !_settings.showsParentZoneHome &&
          !_settings.contributorMode) {
        unawaited(_feedController?.resumeActiveCard());
      }
      if (_settings.familyCloudConfig.isConfigured &&
          !_settings.contributorMode) {
        unawaited(_syncFamilyCloud());
      }
      if (_settings.activeProfile != null && !_settings.contributorMode) {
        unawaited(_refillLibraryPacks());
      }
    }
  }

  void _syncOrientation(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    if (size.isEmpty) return;
    if (_lastAppliedOrientationSize != size) {
      _lastAppliedOrientationSize = size;
      unawaited(OrientationManager.applyForSize(size));
    }
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      navigatorKey: _navigatorKey,
      title: 'Your Tiny Syllabus',
      debugShowCheckedModeBanner: false,
      theme: StorybookTheme.buildTheme(),
      home: Builder(
        builder: (context) {
          _syncOrientation(context);

          if (!_ready) {
            return const Scaffold(
              backgroundColor: Color(0xFF0B0D12),
              body: Center(
                child: CircularProgressIndicator(color: Colors.white),
              ),
            );
          }

          if (_settings.contributorMode &&
              _studioRepository != null &&
              _familySyncService != null) {
            return ContributorStudioScreen(
              settings: _settings,
              repository: _studioRepository!,
              syncService: _familySyncService!,
              onExitContributorMode: () {
                _updateSettings(
                  _settings.copyWith(
                    contributorMode: false,
                    onboardingCompleted: _settings.profiles.isNotEmpty,
                  ),
                );
              },
            );
          }

          if (!_settings.onboardingCompleted ||
              _settings.activeProfile == null) {
            return OnboardingFlow(
              onComplete: _handleOnboardingComplete,
              onJoinContributor: () => unawaited(_openJoinContributor()),
            );
          }

          if (_settings.showsParentZoneHome) {
            return ParentZoneScreen(
              initialSettings: _settings,
              stateStore: _stateStore,
              suggestionService: _suggestionService,
              studioRepository: _studioRepository,
              onSettingsChanged: (updated) => _updateSettings(updated),
              onStudioCardsChanged: () {
                unawaited(_reloadStudioCards());
                if (_settings.familyCloudConfig.isConfigured) {
                  unawaited(_syncFamilyCloud());
                }
              },
              onPreviewStudioCard: _previewStudioCard,
              onSyncFamilyCloud: _syncFamilyCloud,
              familyCloudProviderFactory: widget.familyCloudProviderFactory,
              googleOAuthService: _googleOAuthService,
              onOpenContributorJoin: () => unawaited(_openJoinContributor()),
              entitlementService: _entitlementService,
              parentGateGuard: _parentGateGuard,
              availableTopics: _availableTopics,
              isDeviceHome: true,
              onEnterKidsZone: _enterKidsZone,
              recallLedger: _libraryPackManager?.recalls,
              onPublishRemoteTimer: _publishRemoteTimerState,
              clock: widget.clock,
            );
          }

          final activeProfile = _settings.activeProfile!;
          final showTopicPicker =
              _settings.startOnMode == StartOnMode.topicPicker &&
                  _selectedTopicFilter == null &&
                  _selectedGameTypeFilter == null;
          final activeTaxonomy =
              _libraryPackManager?.taxonomy ?? PackTaxonomy.defaults;
          final pickerCounts = showTopicPicker
              ? _pickerCountsForProfile(activeProfile)
              : null;

          return AnnotatedRegion<SystemUiOverlayStyle>(
            value: SystemUiOverlayStyle.light,
            child: Scaffold(
              backgroundColor: const Color(0xFF0B0D12),
              body: KidViewportShell(
                onUserInteraction: _registerKidActivity,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    if (_goodnightActive)
                      GoodnightScreen(
                        childName: activeProfile.name,
                        category: _activeTransitionCutoff.category ??
                            TransitionCategory.bedtime,
                        languageCode:
                            _primaryLanguageForProfile(activeProfile),
                        quietUntilTime: _activeTransitionCutoff.quietUntilTime,
                        onGrownUpContinue: () =>
                            unawaited(_openParentGateAndZone(
                          resumeFromGoodnight: true,
                        )),
                      )
                    else if (showTopicPicker)
                      TopicPickerView(
                        enabledTopics: activeProfile.enabledTopics,
                        taxonomy: activeTaxonomy,
                        languageCode:
                            _primaryLanguageForProfile(activeProfile),
                        showZhuyin: activeProfile.showZhuyin,
                        resolveTileFiles: _libraryPackManager == null
                            ? null
                            : (item) =>
                                _libraryPackManager!.tileCache.resolveTileFiles(
                                  item,
                                ),
                        topicCardCounts: pickerCounts?.topics,
                        gameTypeCardCounts: pickerCounts?.gameTypes,
                        onTopicSelected: (topic) {
                          setState(() {
                            _selectedTopicFilter = topic;
                            _selectedGameTypeFilter = null;
                            _rebuildFeedQueue();
                          });
                          _syncIdleMonitor();
                        },
                        onGameTypeSelected: (gameType) {
                          setState(() {
                            _selectedTopicFilter = null;
                            _selectedGameTypeFilter = gameType;
                            _rebuildFeedQueue();
                          });
                          _syncIdleMonitor();
                        },
                        onPlayAll: () {
                          setState(() {
                            _selectedTopicFilter = '';
                            _selectedGameTypeFilter = '';
                            _rebuildFeedQueue();
                          });
                          _syncIdleMonitor();
                        },
                      )
                    else if (_feedItems.isEmpty &&
                        ((_selectedTopicFilter ?? '').isNotEmpty ||
                            (_selectedGameTypeFilter ?? '').isNotEmpty))
                      _EmptyFilterFallback(
                        onBackToTopics: () {
                          setState(() {
                            _selectedTopicFilter = null;
                            _selectedGameTypeFilter = null;
                          });
                          _syncIdleMonitor();
                        },
                        onSurpriseMix: () {
                          setState(() {
                            _selectedTopicFilter = '';
                            _selectedGameTypeFilter = '';
                            _rebuildFeedQueue();
                          });
                          _syncIdleMonitor();
                        },
                      )
                    else ...[
                      CardFeedView(
                        items: _feedItems,
                        voicePlayer: _voicePlayer,
                        allowedServerPort: _cardServer.port,
                        childName: activeProfile.name,
                        onCardViewed: _handleCardViewed,
                        onCardCompleted: _handleCardCompleted,
                        onUserActivity: _registerKidActivity,
                        onNearEnd: _appendMoreFeedItems,
                        onControllerReady: (c) => _feedController = c,
                      ),
                      if (_idleState == KidIdleState.sleepy)
                        const SleepyHintVeil(),
                      if (_idleState == KidIdleState.asleep)
                        TapToWakeOverlay(
                          childName: activeProfile.name,
                          onWake: _wakeFromSleepyOverlay,
                        ),
                    ],
                    // Invisible 3-second hold corner (zero clickable buttons in Kid Feed)
                    ParentGateHoldCorner(
                      onHoldComplete: () => unawaited(_openParentGateAndZone()),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _EmptyFilterFallback extends StatelessWidget {
  const _EmptyFilterFallback({
    required this.onBackToTopics,
    required this.onSurpriseMix,
  });

  final VoidCallback onBackToTopics;
  final VoidCallback onSurpriseMix;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFF1E1B4B), Color(0xFF0F172A)],
        ),
      ),
      padding: const EdgeInsets.all(28),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('✨', style: TextStyle(fontSize: 56)),
            const SizedBox(height: 12),
            const Text(
              'Coming soon!',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: Colors.white,
                fontSize: 26,
                fontWeight: FontWeight.w900,
              ),
            ),
            const SizedBox(height: 20),
            FilledButton(
              onPressed: onSurpriseMix,
              style: FilledButton.styleFrom(
                backgroundColor: Colors.white,
                foregroundColor: const Color(0xFF1E1B4B),
                padding:
                    const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
              ),
              child: const Text(
                'Surprise Mix!',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
              ),
            ),
            const SizedBox(height: 12),
            TextButton(
              onPressed: onBackToTopics,
              child: const Text(
                'Back to Topics',
                style: TextStyle(
                  color: Colors.white70,
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
