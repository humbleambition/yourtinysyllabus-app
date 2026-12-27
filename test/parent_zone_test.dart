import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:your_tiny_syllabus/models/app_settings.dart';
import 'package:your_tiny_syllabus/models/kid_profile.dart';
import 'package:your_tiny_syllabus/services/suggestion_service.dart';
import 'package:your_tiny_syllabus/storage/app_state_store.dart';

void main() {
  group('SuggestionService anonymous submission', () {
    test('queues strictly anonymous payload (only idea + optional ageBand) offline when unconfigured', () async {
      final tempDir = await Directory.systemTemp.createTemp('yts_suggest_test_');
      addTearDown(() async {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      });

      final service = SuggestionService(queueDir: tempDir);
      final result = await service.submit(
        ideaText: 'Train sounds matching game',
        ageBand: '4–5',
      );

      expect(result.status, SuggestionResultStatus.queuedOffline);

      final queueFile = File('${tempDir.path}/pending_suggestions.json');
      expect(await queueFile.exists(), isTrue);
      final decoded = jsonDecode(await queueFile.readAsString()) as List;
      expect(decoded.length, 1);

      final payload = decoded.first as Map<String, dynamic>;
      expect(payload.keys.toSet(), equals({'idea', 'ageBand'}));
      expect(payload['idea'], 'Train sounds matching game');
      expect(payload['ageBand'], '4–5');
    });
  });

  group('AppStateStore local backup export/import', () {
    test('round-trips profiles, birthdays, hidden cards, and storage quotas', () async {
      final tempDir = await Directory.systemTemp.createTemp('yts_state_test_');
      addTearDown(() async {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      });

      final store = AppStateStore(directory: tempDir);
      final profile = KidProfile(
        id: 'kid_fake_1',
        name: 'Fake Child',
        avatar: '🐼',
        birthday: DateTime(2021, 9, 10),
        showZhuyin: true,
        hiddenCardIds: const {'72-balloon-liftoff'},
        hiddenCardLanguages: const {
          '77-find-the-mom': {'es'},
        },
      );
      final original = AppSettings(
        profiles: [profile],
        activeProfileId: profile.id,
        onboardingCompleted: true,
        startOnMode: StartOnMode.topicPicker,
        goodnightTimerMode: GoodnightTimerMode.cards10,
        offlineBankDuration: OfflineBankDuration.min60,
        parentStudioCapMb: 500,
      );

      await store.save(original);
      final loaded = await store.load();
      expect(loaded.onboardingCompleted, isTrue);
      expect(loaded.startOnMode, StartOnMode.topicPicker);
      expect(loaded.goodnightTimerMode, GoodnightTimerMode.cards10);
      expect(loaded.offlineBankDuration, OfflineBankDuration.min60);
      expect(loaded.parentStudioCapMb, 500);
      expect(loaded.activeProfile?.name, 'Fake Child');
      expect(
        loaded.activeProfile?.isCardHidden('72-balloon-liftoff', 'en'),
        isTrue,
      );
      expect(
        loaded.activeProfile?.isCardHidden('77-find-the-mom', 'es'),
        isTrue,
      );
      expect(
        loaded.activeProfile?.isCardHidden('77-find-the-mom', 'en'),
        isFalse,
      );

      final backupJson = store.exportBackupJson(loaded);
      final imported = store.importBackupJson(backupJson);
      expect(imported.activeProfile?.birthday, DateTime(2021, 9, 10));
      expect(imported.parentStudioCapMb, 500);
    });
  });
}
