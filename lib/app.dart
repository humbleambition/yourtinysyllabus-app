import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'core/goodnight_timer.dart';
import 'core/orientation_manager.dart';
import 'core/wake_lock_controller.dart';
import 'engine/presentation_engine.dart';
import 'models/app_settings.dart';
import 'models/kid_profile.dart';
import 'models/learning_card.dart';
import 'models/parent_studio_card.dart';
import 'player/card_feed_view.dart';
import 'player/local_card_server.dart';
import 'player/voice_player.dart';
import 'player/webview_card_pool.dart';
import 'services/billing/billing_provider.dart';
import 'services/billing/entitlement_service.dart';
import 'services/family_cloud/family_cloud_models.dart';
import 'services/family_cloud/family_cloud_provider.dart';
import 'services/family_cloud/family_cloud_sync_service.dart';
import 'services/family_cloud/webdav_family_cloud_provider.dart';
import 'services/suggestion_service.dart';
import 'storage/app_state_store.dart';
import 'storage/offline_storage_manager.dart';
import 'storage/parent_studio_repository.dart';
import 'ui/gate/goodnight_screen.dart';
import 'ui/gate/parent_gate.dart';
import 'ui/onboarding/onboarding_flow.dart';
import 'ui/parent/parent_zone_screen.dart';
import 'ui/shell/kid_viewport_shell.dart';
import 'ui/shell/topic_picker_view.dart';
import 'ui/studio/contributor_studio_screen.dart';
import 'ui/studio/join_contributor_screen.dart';

class YourTinySyllabusApp extends StatefulWidget {
  const YourTinySyllabusApp({
    super.key,
    this.wakeLockController,
    this.cardServer,
    this.stateStore,
    this.suggestionService,
    this.offlineStorageManager,
    this.familyCloudProviderFactory,
    this.billingProvider,
  });

  final SmartWakeLockController? wakeLockController;
  final LocalCardServer? cardServer;
  final AppStateStore? stateStore;
  final SuggestionService? suggestionService;
  final OfflineStorageManager? offlineStorageManager;
  final FamilyCloudProvider Function(FamilyCloudConfig config)?
      familyCloudProviderFactory;
  final BillingProvider? billingProvider;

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
  late final VoicePlayer _voicePlayer;
  late final PresentationEngine _engine;
  late final GoodnightTimerController _goodnightTimer;
  OfflineStorageManager? _storageManager;
  ParentStudioRepository? _studioRepository;
  FamilyCloudSyncService? _familySyncService;
  EntitlementService? _entitlementService;
  String _activeCloudEndpointKey = '';

  bool _ownsWakeLock = false;
  bool _ownsServer = false;
  bool _ready = false;
  bool _goodnightActive = false;
  bool _previewingKidFeedInParentMode = false;
  String? _selectedTopicFilter;

  AppSettings _settings = const AppSettings();
  List<ParentStudioCardManifest> _parentStudioCards = const [];
  List<FeedCardItem> _feedItems = const [];
  Size? _lastAppliedOrientationSize;
  CardFeedController? _feedController;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);

    _voicePlayer = VoicePlayer();
    _engine = PresentationEngine(sameCardCooldown: 18);
    _stateStore = widget.stateStore ?? AppStateStore();
    _suggestionService = widget.suggestionService ?? SuggestionService();
    _goodnightTimer = GoodnightTimerController(
      onGoodnightTriggered: () {
        if (!mounted) return;
        unawaited(_feedController?.pauseAllAudio() ?? _voicePlayer.stop());
        unawaited(_wakeLock.pause());
        setState(() => _goodnightActive = true);
      },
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
    _entitlementService = EntitlementService(
      provider: widget.billingProvider ?? const RevenueCatBillingProvider(),
      stateDir: Directory(p.join(_storageManager!.rootDir.path, 'billing')),
    );
    await _entitlementService!.initialize();
    unawaited(_entitlementService!.refresh());

    if (!mounted) return;

    _settings = loaded;
    _rebuildFamilySyncService();
    _goodnightTimer.configure(loaded.goodnightTimerMode);
    _rebuildFeedQueue();

    setState(() => _ready = true);
    if (_settings.familyCloudConfig.isConfigured && !_settings.contributorMode) {
      unawaited(_syncFamilyCloud());
    }
    if (_settings.onboardingCompleted &&
        !_settings.parentDeviceMode &&
        !_settings.contributorMode) {
      unawaited(_wakeLock.markCardActive());
    }
  }

  void _rebuildFamilySyncService() {
    final repo = _studioRepository;
    final storage = _storageManager;
    final cfg = _settings.familyCloudConfig;
    if (repo == null || storage == null || !cfg.isConfigured) {
      _familySyncService = null;
      _activeCloudEndpointKey = '';
      return;
    }

    final key =
        '${cfg.endpointUrl}|${cfg.username}|${cfg.password}|${cfg.bearerToken}|${cfg.wifiOnly}';
    if (_familySyncService != null && _activeCloudEndpointKey == key) return;

    try {
      final provider = widget.familyCloudProviderFactory != null
          ? widget.familyCloudProviderFactory!(cfg)
          : WebDavFamilyCloudProvider(config: cfg);
      _familySyncService = FamilyCloudSyncService(
        provider: provider,
        repository: repo,
        stateDir: Directory(p.join(storage.rootDir.path, 'family_sync')),
        wifiOnly: cfg.wifiOnly,
      );
      _activeCloudEndpointKey = key;
    } catch (_) {
      _familySyncService = null;
      _activeCloudEndpointKey = '';
    }
  }

  Future<FamilySyncResult?> _syncFamilyCloud() async {
    _rebuildFamilySyncService();
    final sync = _familySyncService;
    if (sync == null) return null;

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

    final result = await sync.syncNow(
      deviceProfileIds: _settings.contributorMode
          ? null
          : _settings.profiles.map((p) => p.id).toList(),
      autoOffloadEnabled: _settings.autoOffloadBucket2,
    );
    await _reloadStudioCards();
    return result;
  }

  Future<void> _openJoinContributor() async {
    final navContext = _navigatorKey.currentContext;
    if (navContext == null) return;
    await Navigator.of(navContext).push<void>(
      MaterialPageRoute(
        builder: (ctx) => JoinContributorScreen(
          providerFactory: widget.familyCloudProviderFactory,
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
        ),
      ),
    );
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

  void _rebuildFeedQueue() {
    final profile = _settings.activeProfile;
    if (profile == null || !_cardServer.isRunning) {
      _feedItems = const [];
      return;
    }

    final catalog = <LearningCard>[
      ...LearningCard.bundledSamples,
      ..._parentStudioCards.map((c) => c.toLearningCard()),
    ];

    final presented = _engine.buildQueue(
      profile: profile,
      catalog: catalog,
      count: 30,
      topicFilter: _selectedTopicFilter,
    );

    _feedItems = presented.map((p) {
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
        url: url,
      );
    }).toList();
  }

  void _updateSettings(AppSettings updated, {bool rebuildQueue = true}) {
    final timerChanged =
        updated.goodnightTimerMode != _settings.goodnightTimerMode;
    final quotaChanged =
        updated.offlineBankDuration != _settings.offlineBankDuration ||
            updated.parentStudioCapMb != _settings.parentStudioCapMb;
    setState(() {
      _settings = updated;
      if (!updated.parentDeviceMode) {
        _previewingKidFeedInParentMode = false;
      }
      if (timerChanged) {
        _goodnightActive = false;
        _goodnightTimer.configure(updated.goodnightTimerMode);
      }
      if (rebuildQueue) {
        _rebuildFeedQueue();
      }
    });
    _rebuildFamilySyncService();
    if (quotaChanged && _storageManager != null) {
      unawaited(
        _storageManager!.updateQuotas(
          bankDuration: updated.offlineBankDuration,
          parentStudioCapBytes: updated.parentStudioCapBytes,
        ),
      );
    }
    unawaited(_stateStore.save(updated));
  }

  void _handleOnboardingComplete(KidProfile firstProfile) {
    final updated = _settings
        .addProfile(firstProfile, makeActive: true)
        .copyWith(onboardingCompleted: true);
    _updateSettings(updated);
    unawaited(_wakeLock.markCardActive());
  }

  void _handleCardViewed(FeedCardItem item, int index) {
    final profile = _settings.activeProfile;
    if (profile == null) return;
    final updatedProfile = profile.recordSeen(
      SeenCardRecord(
        cardId: item.cardId,
        title: item.title,
        languageCode: item.languageCode,
        topic: item.topic,
        seenAt: DateTime.now(),
      ),
    );
    _updateSettings(
      _settings.updateProfile(updatedProfile),
      rebuildQueue: false,
    );
    if (item.topic == 'parent_studio') {
      unawaited(_storageManager?.markParentStudioCardViewed(item.cardId));
    }
    _goodnightTimer.recordCardViewed();
  }

  Future<void> _openParentGateAndZone({bool resumeFromGoodnight = false}) async {
    final navContext = _navigatorKey.currentContext;
    if (navContext == null) return;

    await (_feedController?.pauseAllAudio() ?? _voicePlayer.stop());
    if (!navContext.mounted) return;

    final passed = await ParentGateScreen.show(
      navContext,
      voicePlayer: _voicePlayer,
    );
    if (!passed || !mounted) return;

    if (resumeFromGoodnight) {
      setState(() => _goodnightActive = false);
      _goodnightTimer.resetSession();
      unawaited(_wakeLock.markCardActive());
      return;
    }

    if (_settings.parentDeviceMode && _previewingKidFeedInParentMode) {
      setState(() => _previewingKidFeedInParentMode = false);
      return;
    }

    final parentContext = _navigatorKey.currentContext;
    if (parentContext == null || !parentContext.mounted) return;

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
          onOpenContributorJoin: () => unawaited(_openJoinContributor()),
          entitlementService: _entitlementService,
        ),
      ),
    );
    if (mounted) {
      unawaited(_wakeLock.markCardActive());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _goodnightTimer.dispose();
    unawaited(_voicePlayer.stop());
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
      unawaited(_wakeLock.onAppBackgrounded());
      unawaited(_feedController?.pauseAllAudio() ?? _voicePlayer.stop());
    } else if (state == AppLifecycleState.resumed) {
      if (_settings.onboardingCompleted && !_goodnightActive) {
        unawaited(_wakeLock.onAppResumed());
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
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF4F46E5),
          brightness: Brightness.light,
        ),
        useMaterial3: true,
      ),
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

          if (_settings.parentDeviceMode && !_previewingKidFeedInParentMode) {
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
              onOpenContributorJoin: () => unawaited(_openJoinContributor()),
              entitlementService: _entitlementService,
              isParentDeviceHome: true,
              onPreviewKidFeed: () {
                setState(() {
                  _previewingKidFeedInParentMode = true;
                  _rebuildFeedQueue();
                });
                unawaited(_wakeLock.markCardActive());
              },
            );
          }

          final activeProfile = _settings.activeProfile!;
          final showTopicPicker =
              _settings.startOnMode == StartOnMode.topicPicker &&
                  _selectedTopicFilter == null;

          return AnnotatedRegion<SystemUiOverlayStyle>(
            value: SystemUiOverlayStyle.light,
            child: Scaffold(
              backgroundColor: const Color(0xFF0B0D12),
              body: KidViewportShell(
                onUserInteraction: () =>
                    unawaited(_wakeLock.registerInteraction()),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    if (_goodnightActive)
                      GoodnightScreen(
                        childName: activeProfile.name,
                        onGrownUpContinue: () =>
                            unawaited(_openParentGateAndZone(
                          resumeFromGoodnight: true,
                        )),
                      )
                    else if (showTopicPicker)
                      TopicPickerView(
                        enabledTopics: activeProfile.enabledTopics,
                        onTopicSelected: (topic) {
                          setState(() {
                            _selectedTopicFilter = topic;
                            _rebuildFeedQueue();
                          });
                        },
                        onPlayAll: () {
                          setState(() {
                            _selectedTopicFilter = '';
                            _rebuildFeedQueue();
                          });
                        },
                      )
                    else
                      CardFeedView(
                        items: _feedItems,
                        voicePlayer: _voicePlayer,
                        onCardViewed: _handleCardViewed,
                        onControllerReady: (c) => _feedController = c,
                      ),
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
