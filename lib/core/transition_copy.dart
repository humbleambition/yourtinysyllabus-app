import '../models/transition_timer_models.dart';

/// Inclusive, zero-assumption copy for Transition Timer wind-down cards, goodbye
/// cards, calm end screens, and Parent Zone category labels.
///
/// Invariants:
/// - Always refers to the caregiver as "your grown-up" (`en`), 大人 (`zh-TW`),
///   or `tu adulto` (`es`). Never assumes Mom/Dad.
/// - `zh-TW`: Traditional Chinese characters only (Taiwan Mandarin).
/// - `es`: Neutral Latin American Spanish.
class TransitionCopySet {
  const TransitionCopySet({
    required this.category,
    required this.languageCode,
    required this.emoji,
    required this.categoryLabel,
    required this.windDownTitle1,
    required this.windDownTitle2,
    required this.windDownBody,
    required this.goodbyeTitle,
    required this.goodbyeBody,
    required this.endHeadline,
    required this.endSubtitle,
    required this.grownUpButtonLabel,
    this.quietUntilNote,
  });

  final TransitionCategory category;
  final String languageCode;
  final String emoji;
  final String categoryLabel;
  final String windDownTitle1;
  final String windDownTitle2;
  final String windDownBody;
  final String goodbyeTitle;
  final String goodbyeBody;
  final String endHeadline;
  final String endSubtitle;
  final String grownUpButtonLabel;
  final String? quietUntilNote;

  String windDownTitleForStep(int stepIndex) =>
      stepIndex >= 2 ? windDownTitle2 : windDownTitle1;

  static String categoryLabelFor(TransitionCategory category) =>
      switch (category) {
        TransitionCategory.bedtime => 'Bedtime / Naptime',
        TransitionCategory.mealtime => 'Mealtime',
        TransitionCategory.timeToGo => 'Time to Go',
        TransitionCategory.homework => 'Homework / Focus',
        TransitionCategory.generalBreak => 'General Break',
      };

  static String emojiFor(TransitionCategory category) => switch (category) {
        TransitionCategory.bedtime => '🌙',
        TransitionCategory.mealtime => '🍽️',
        TransitionCategory.timeToGo => '👟',
        TransitionCategory.homework => '📚',
        TransitionCategory.generalBreak => '🌈',
      };

  static String _normalizeLang(String raw) {
    final lower = raw.trim().toLowerCase();
    if (lower.startsWith('zh')) return 'zh-TW';
    if (lower.startsWith('es')) return 'es';
    return 'en';
  }

  static String formatQuietUntil({
    required DailyClockTime quietUntilTime,
    required String languageCode,
  }) {
    final lang = _normalizeLang(languageCode);
    final display12 = quietUntilTime.format12h();
    return switch (lang) {
      'zh-TW' =>
        '安靜休息到${quietUntilTime.hour < 12 ? '上午' : '下午'} ${quietUntilTime.hour % 12 == 0 ? 12 : quietUntilTime.hour % 12}:${quietUntilTime.minute.toString().padLeft(2, '0')}',
      'es' => 'Descanso hasta las $display12',
      _ => 'Quiet until $display12',
    };
  }

  static TransitionCopySet forCategory(
    TransitionCategory category, {
    String languageCode = 'en',
    String childName = '',
    DailyClockTime? quietUntilTime,
  }) {
    final lang = _normalizeLang(languageCode);
    final name = childName.trim();
    final hasName = name.isNotEmpty;
    final emoji = emojiFor(category);
    final label = categoryLabelFor(category);
    final quietNote = quietUntilTime != null
        ? formatQuietUntil(quietUntilTime: quietUntilTime, languageCode: lang)
        : null;

    if (lang == 'zh-TW') {
      final grownUpBtn = '請大人協助繼續';
      return switch (category) {
        TransitionCategory.bedtime => TransitionCopySet(
            category: category,
            languageCode: lang,
            emoji: emoji,
            categoryLabel: label,
            windDownTitle1: '星星準備閃亮囉',
            windDownTitle2: '最後一張輕輕看',
            windDownBody: '慢慢深呼吸，我們快要和你的大人一起準備休息了。',
            goodbyeTitle: hasName ? '晚安囉，$name！' : '晚安囉！',
            goodbyeBody: '卡片要蓋好被子睡覺了，明天再一起玩喔！',
            endHeadline: hasName ? '晚安，$name！' : '休息時間到了！',
            endSubtitle: '卡片正在安靜地小睡。\n把手機交給你的大人吧。',
            grownUpButtonLabel: grownUpBtn,
            quietUntilNote: quietNote,
          ),
        TransitionCategory.mealtime => TransitionCopySet(
            category: category,
            languageCode: lang,
            emoji: emoji,
            categoryLabel: label,
            windDownTitle1: '快到用餐時間囉',
            windDownTitle2: '最後一張就去吃飯',
            windDownBody: '先準備好小手，待會兒陪你的大人一起享用美味餐點。',
            goodbyeTitle: hasName ? '吃飯囉，$name！' : '吃飯囉！',
            goodbyeBody: '卡片先休息一下，祝你吃得開心喔！',
            endHeadline: '用餐時間到了！',
            endSubtitle: '先把手洗乾淨吧。\n把手機交給你的大人。',
            grownUpButtonLabel: grownUpBtn,
            quietUntilNote: quietNote,
          ),
        TransitionCategory.timeToGo => TransitionCopySet(
            category: category,
            languageCode: lang,
            emoji: emoji,
            categoryLabel: label,
            windDownTitle1: '快要出門囉',
            windDownTitle2: '最後一張就要出發',
            windDownBody: '準備好鞋子和小包包，快要和你的大人一起出發了。',
            goodbyeTitle: hasName ? '我們出發吧，$name！' : '我們出發吧！',
            goodbyeBody: '卡片在這裡等你回來，一路順風喔！',
            endHeadline: '準備出門囉！',
            endSubtitle: '卡片會等你回來。\n把手機交給你的大人吧。',
            grownUpButtonLabel: grownUpBtn,
            quietUntilNote: quietNote,
          ),
        TransitionCategory.homework => TransitionCopySet(
            category: category,
            languageCode: lang,
            emoji: emoji,
            categoryLabel: label,
            windDownTitle1: '快到專心時間囉',
            windDownTitle2: '最後一張就收好手機',
            windDownBody: '準備好鉛筆和書本，待會兒和你的大人一起專心學習。',
            goodbyeTitle: hasName ? '加油喔，$name！' : '專心時間開始！',
            goodbyeBody: '卡片先幫你加油，等一下完成再見喔！',
            endHeadline: '專心時間到了！',
            endSubtitle: '先放下手機吧。\n把手機交給你的大人。',
            grownUpButtonLabel: grownUpBtn,
            quietUntilNote: quietNote,
          ),
        TransitionCategory.generalBreak => TransitionCopySet(
            category: category,
            languageCode: lang,
            emoji: emoji,
            categoryLabel: label,
            windDownTitle1: '快到休息時間囉',
            windDownTitle2: '最後一張就休息',
            windDownBody: '讓眼睛放鬆一下，我們快要把手機交給你的大人囉。',
            goodbyeTitle: hasName ? '待會見，$name！' : '待會見！',
            goodbyeBody: '今天表現得很棒，卡片在這裡等你喔！',
            endHeadline: '休息時間到了！',
            endSubtitle: '讓眼睛休息一下。\n把手機交給你的大人吧。',
            grownUpButtonLabel: grownUpBtn,
            quietUntilNote: quietNote,
          ),
      };
    }

    if (lang == 'es') {
      final grownUpBtn = 'Pídele a tu adulto para continuar';
      return switch (category) {
        TransitionCategory.bedtime => TransitionCopySet(
            category: category,
            languageCode: lang,
            emoji: emoji,
            categoryLabel: label,
            windDownTitle1: 'Hora de bajar el ritmo',
            windDownTitle2: 'Una última tarjeta tranquila',
            windDownBody:
                'Respira despacio. Ya casi es momento de descansar con tu adulto.',
            goodbyeTitle:
                hasName ? '¡Buenas noches, $name!' : '¡Hora de descansar!',
            goodbyeBody:
                'Las tarjetas también van a dormir. ¡Nos vemos pronto!',
            endHeadline:
                hasName ? '¡Buenas noches, $name!' : '¡Buenas noches!',
            endSubtitle:
                'Las tarjetas están tomando una siesta tranquila.\nPásale el teléfono a tu adulto.',
            grownUpButtonLabel: grownUpBtn,
            quietUntilNote: quietNote,
          ),
        TransitionCategory.mealtime => TransitionCopySet(
            category: category,
            languageCode: lang,
            emoji: emoji,
            categoryLabel: label,
            windDownTitle1: 'Casi es hora de comer',
            windDownTitle2: 'Una última tarjeta antes de comer',
            windDownBody:
                'Prepara tus manos. Ya casi es hora de comer con tu adulto.',
            goodbyeTitle: hasName ? '¡Buen provecho, $name!' : '¡Hora de comer!',
            goodbyeBody:
                'Las tarjetas esperan aquí mientras disfrutas tu comida.',
            endHeadline: '¡Hora de comer!',
            endSubtitle:
                'Vamos a lavarnos las manos.\nPásale el teléfono a tu adulto.',
            grownUpButtonLabel: grownUpBtn,
            quietUntilNote: quietNote,
          ),
        TransitionCategory.timeToGo => TransitionCopySet(
            category: category,
            languageCode: lang,
            emoji: emoji,
            categoryLabel: label,
            windDownTitle1: 'Ya casi salimos',
            windDownTitle2: 'Una última tarjeta antes de salir',
            windDownBody: 'Prepara tus zapatos para salir con tu adulto.',
            goodbyeTitle: hasName ? '¡Nos vamos, $name!' : '¡Hora de salir!',
            goodbyeBody: 'Las tarjetas estarán aquí cuando regreses.',
            endHeadline: '¡Hora de salir!',
            endSubtitle:
                'Las tarjetas te esperan al volver.\nPásale el teléfono a tu adulto.',
            grownUpButtonLabel: grownUpBtn,
            quietUntilNote: quietNote,
          ),
        TransitionCategory.homework => TransitionCopySet(
            category: category,
            languageCode: lang,
            emoji: emoji,
            categoryLabel: label,
            windDownTitle1: 'Casi es hora de concentrarse',
            windDownTitle2: 'Una última tarjeta antes de estudiar',
            windDownBody:
                'Alista tus cosas para trabajar tranquilo con tu adulto.',
            goodbyeTitle: hasName ? '¡Tú puedes, $name!' : '¡Hora de tarea!',
            goodbyeBody: 'Las tarjetas descansan mientras tú terminas.',
            endHeadline: '¡Hora de concentrarse!',
            endSubtitle:
                'Es momento de poner el teléfono a un lado.\nPásale el teléfono a tu adulto.',
            grownUpButtonLabel: grownUpBtn,
            quietUntilNote: quietNote,
          ),
        TransitionCategory.generalBreak => TransitionCopySet(
            category: category,
            languageCode: lang,
            emoji: emoji,
            categoryLabel: label,
            windDownTitle1: 'Casi es hora de un descanso',
            windDownTitle2: 'Una última tarjeta antes del descanso',
            windDownBody:
                'Descansa tus ojos. Ya casi entregas el teléfono a tu adulto.',
            goodbyeTitle: hasName ? '¡Hasta luego, $name!' : '¡Hasta pronto!',
            goodbyeBody: '¡Buen trabajo hoy! Las tarjetas descansan ahora.',
            endHeadline: '¡Hora de descansar!',
            endSubtitle:
                'Dale un descanso a tus ojos.\nPásale el teléfono a tu adulto.',
            grownUpButtonLabel: grownUpBtn,
            quietUntilNote: quietNote,
          ),
      };
    }

    const grownUpBtn = 'Ask your grown-up to continue';
    return switch (category) {
      TransitionCategory.bedtime => TransitionCopySet(
          category: category,
          languageCode: lang,
          emoji: emoji,
          categoryLabel: label,
          windDownTitle1: 'Almost time to rest',
          windDownTitle2: 'One last sleepy card',
          windDownBody:
              'Take a slow breath. It is almost time to wind down with your grown-up.',
          goodbyeTitle:
              hasName ? 'Sweet dreams, $name!' : 'Time to say goodnight!',
          goodbyeBody:
              'The cards are tucking in for a cozy rest. See you soon!',
          endHeadline: hasName ? 'Goodnight, $name!' : 'Time to rest!',
          endSubtitle:
              'The cards are taking a cozy nap.\nPlease hand the device back to your grown-up.',
          grownUpButtonLabel: grownUpBtn,
          quietUntilNote: quietNote,
        ),
      TransitionCategory.mealtime => TransitionCopySet(
          category: category,
          languageCode: lang,
          emoji: emoji,
          categoryLabel: label,
          windDownTitle1: 'Almost mealtime',
          windDownTitle2: 'One last card before eating',
          windDownBody:
              'Ready to wash hands? Mealtime with your grown-up is coming right up.',
          goodbyeTitle:
              hasName ? 'Enjoy your meal, $name!' : 'Time to eat!',
          goodbyeBody:
              'The cards will wait right here while you eat.',
          endHeadline: 'Mealtime is here!',
          endSubtitle:
              'Time to wash up and eat.\nPlease hand the device back to your grown-up.',
          grownUpButtonLabel: grownUpBtn,
          quietUntilNote: quietNote,
        ),
      TransitionCategory.timeToGo => TransitionCopySet(
          category: category,
          languageCode: lang,
          emoji: emoji,
          categoryLabel: label,
          windDownTitle1: 'Almost time to go',
          windDownTitle2: 'One last card before we head out',
          windDownBody:
              'Shoes on soon! Your grown-up is getting ready to head out.',
          goodbyeTitle: hasName ? 'Let us go, $name!' : 'Time to go!',
          goodbyeBody: 'The cards will be waiting when you come back.',
          endHeadline: 'Time to go!',
          endSubtitle:
              'Ready for your next adventure.\nPlease hand the device back to your grown-up.',
          grownUpButtonLabel: grownUpBtn,
          quietUntilNote: quietNote,
        ),
      TransitionCategory.homework => TransitionCopySet(
          category: category,
          languageCode: lang,
          emoji: emoji,
          categoryLabel: label,
          windDownTitle1: 'Almost focus time',
          windDownTitle2: 'One last card before homework',
          windDownBody:
              'Get your pencils ready. Focus time with your grown-up starts soon.',
          goodbyeTitle: hasName ? 'You got this, $name!' : 'Time to focus!',
          goodbyeBody: 'The cards are resting while you focus.',
          endHeadline: 'Focus time is here!',
          endSubtitle:
              'Time to set the screen down.\nPlease hand the device back to your grown-up.',
          grownUpButtonLabel: grownUpBtn,
          quietUntilNote: quietNote,
        ),
      TransitionCategory.generalBreak => TransitionCopySet(
          category: category,
          languageCode: lang,
          emoji: emoji,
          categoryLabel: label,
          windDownTitle1: 'Almost time for a break',
          windDownTitle2: 'One last card before our break',
          windDownBody:
              'Rest your eyes soon. Break time with your grown-up is right around the corner.',
          goodbyeTitle: hasName ? 'See you soon, $name!' : 'Time for a break!',
          goodbyeBody: 'Great playing today! The cards are resting now.',
          endHeadline: 'Time for a break!',
          endSubtitle:
              'Great learning today.\nPlease hand the device back to your grown-up.',
          grownUpButtonLabel: grownUpBtn,
          quietUntilNote: quietNote,
        ),
    };
  }
}
