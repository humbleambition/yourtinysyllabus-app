/// A single spoken word or syllable token for synchronized karaoke highlighting.
class KaraokeToken {
  const KaraokeToken({
    required this.index,
    required this.text,
    required this.startOffset,
    required this.endOffset,
    this.zhuyin,
  });

  final int index;
  final String text;
  final int startOffset;
  final int endOffset;
  final String? zhuyin;

  Map<String, dynamic> toJson() => {
        'index': index,
        'text': text,
        'startOffset': startOffset,
        'endOffset': endOffset,
        if (zhuyin != null) 'zhuyin': zhuyin,
      };
}

/// Real-time highlight progress emitted by [VoicePlayer] and forwarded to
/// active HTML5 cards via `window.ytsOnKaraokeProgress` / `yts:karaoke`.
class KaraokeHighlightEvent {
  const KaraokeHighlightEvent({
    required this.voiceId,
    required this.text,
    required this.languageCode,
    required this.tokenIndex,
    required this.totalTokens,
    required this.startOffset,
    required this.endOffset,
    required this.activeToken,
    this.isDone = false,
  });

  final String voiceId;
  final String text;
  final String languageCode;
  final int tokenIndex;
  final int totalTokens;
  final int startOffset;
  final int endOffset;
  final String activeToken;
  final bool isDone;

  Map<String, dynamic> toJson() => {
        'voiceId': voiceId,
        'text': text,
        'languageCode': languageCode,
        'tokenIndex': tokenIndex,
        'totalTokens': totalTokens,
        'startOffset': startOffset,
        'endOffset': endOffset,
        'activeToken': activeToken,
        'isDone': isDone,
      };
}

/// Language-aware tokenizer and syllabifier for English, Taiwan Mandarin
/// (`zh-TW` + optional Zhuyin), and Spanish (`es`).
class KaraokeTokenizer {
  const KaraokeTokenizer._();

  static final RegExp _cjkCharRegex = RegExp(r'[\u4E00-\u9FFF\u3400-\u4DBF]');
  static final RegExp _cjkTokenRegex =
      RegExp(r'[\u4E00-\u9FFF\u3400-\u4DBF\u3105-\u312FA-Za-z0-9]');
  static final RegExp _latinWordRegex =
      RegExp(r"[A-Za-zÀ-ÖØ-öø-ÿ0-9]+(?:'[A-Za-zÀ-ÖØ-öø-ÿ]+)?");
  static final RegExp _vowelClusterRegex =
      RegExp(r'[aeiouyáéíóúüAEIOUYÁÉÍÓÚÜ]+');
  static const Set<String> _onsetDigraphs = {
    'ch',
    'gh',
    'll',
    'ph',
    'qu',
    'rr',
    'sh',
    'th',
    'wh',
  };

  /// Splits [text] into ordered karaoke tokens with character offsets.
  ///
  /// For `zh-TW` (or CJK text), each spoken character becomes one token with
  /// optional matching [zhuyinPerToken] annotation. For `en` / `es`, each word
  /// becomes a token.
  static List<KaraokeToken> tokenize(
    String text, {
    required String languageCode,
    List<String>? zhuyinPerToken,
  }) {
    if (text.isEmpty) return const [];
    final isZh = languageCode.toLowerCase().startsWith('zh') ||
        _cjkCharRegex.hasMatch(text);
    final regex = isZh ? _cjkTokenRegex : _latinWordRegex;
    final tokens = <KaraokeToken>[];
    var idx = 0;
    for (final match in regex.allMatches(text)) {
      final tokenText = match.group(0)!;
      final zhuyin = (zhuyinPerToken != null && idx < zhuyinPerToken.length)
          ? zhuyinPerToken[idx]
          : null;
      tokens.add(
        KaraokeToken(
          index: idx,
          text: tokenText,
          startOffset: match.start,
          endOffset: match.end,
          zhuyin: zhuyin,
        ),
      );
      idx++;
    }
    return tokens;
  }

  /// Splits a single [word] into syllable chunks whose concatenation equals [word]
  /// (or single characters for `zh-TW` / CJK text).
  static List<String> syllabify(
    String word, {
    String languageCode = 'en',
  }) {
    if (word.isEmpty) return const [];
    final isZh = languageCode.toLowerCase().startsWith('zh') ||
        _cjkCharRegex.hasMatch(word);
    if (isZh) {
      return _cjkTokenRegex
          .allMatches(word)
          .map((m) => m.group(0)!)
          .toList();
    }

    if (word.length <= 3) return [word];

    final nuclei = _vowelClusterRegex
        .allMatches(word)
        .map((m) => (start: m.start, end: m.end))
        .toList();

    // Ignore trailing silent 'e' in English (unless preceded by 'l', e.g. circle).
    if (!languageCode.toLowerCase().startsWith('es') && nuclei.length > 1) {
      final last = nuclei.last;
      if (last.end == word.length &&
          last.end - last.start == 1 &&
          word[last.start].toLowerCase() == 'e' &&
          last.start > 0 &&
          word[last.start - 1].toLowerCase() != 'l') {
        nuclei.removeLast();
      }
    }

    if (nuclei.length <= 1) return [word];

    final chunks = <String>[];
    var cursor = 0;
    for (var i = 0; i < nuclei.length - 1; i++) {
      final curr = nuclei[i];
      final next = nuclei[i + 1];
      final consonantLen = next.start - curr.end;
      int splitAt;
      if (consonantLen <= 0) {
        splitAt = curr.end;
      } else if (consonantLen == 1) {
        splitAt = curr.end;
      } else {
        final pair = word.substring(curr.end, curr.end + 2).toLowerCase();
        if (consonantLen == 2 && _onsetDigraphs.contains(pair)) {
          splitAt = curr.end;
        } else {
          splitAt = curr.end + 1;
        }
      }
      if (splitAt > cursor && splitAt < word.length) {
        chunks.add(word.substring(cursor, splitAt));
        cursor = splitAt;
      }
    }
    if (cursor < word.length) {
      chunks.add(word.substring(cursor));
    }
    return chunks.isEmpty ? [word] : chunks;
  }

  /// Maps a character offset from native TTS progress callbacks to the matching
  /// token index inside [tokens].
  static int tokenIndexForOffset(List<KaraokeToken> tokens, int charOffset) {
    if (tokens.isEmpty) return 0;
    if (charOffset <= tokens.first.startOffset) return 0;
    var best = 0;
    for (var i = 0; i < tokens.length; i++) {
      final token = tokens[i];
      if (charOffset >= token.startOffset && charOffset < token.endOffset) {
        return i;
      }
      if (token.startOffset <= charOffset) {
        best = i;
      }
    }
    return best;
  }
}
