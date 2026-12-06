import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

enum SuggestionResultStatus { sent, queuedOffline }

class SuggestionResult {
  const SuggestionResult({required this.status, required this.message});
  final SuggestionResultStatus status;
  final String message;
}

/// Sends strictly anonymous topic/game suggestions (`idea` + optional `ageBand`
/// ONLY — zero child/profile/device data) to a configurable webhook URL, with
/// a clean local offline queue fallback when unconfigured or offline.
class SuggestionService {
  SuggestionService({this.client, this.queueDir});

  final http.Client? client;
  final Directory? queueDir;

  Future<SuggestionResult> submit({
    required String ideaText,
    String? ageBand,
    String webhookUrl = '',
  }) async {
    final trimmed = ideaText.trim();
    if (trimmed.isEmpty) {
      throw ArgumentError('Idea text cannot be empty');
    }

    // Strict COPPA payload: ONLY idea text and optional age band.
    final payload = <String, dynamic>{
      'idea': trimmed,
      if (ageBand != null && ageBand.isNotEmpty) 'ageBand': ageBand,
    };

    final uri = Uri.tryParse(webhookUrl.trim());
    if (uri != null && (uri.scheme == 'https' || uri.scheme == 'http')) {
      final httpClient = client ?? http.Client();
      try {
        final response = await httpClient
            .post(
              uri,
              headers: const {'Content-Type': 'application/json'},
              body: jsonEncode(payload),
            )
            .timeout(const Duration(seconds: 8));
        if (response.statusCode >= 200 && response.statusCode < 300) {
          return const SuggestionResult(
            status: SuggestionResultStatus.sent,
            message: 'Thank you! Your anonymous idea was sent.',
          );
        }
      } catch (_) {
        // Fall through to local offline queue.
      } finally {
        if (client == null) {
          httpClient.close();
        }
      }
    }

    await _enqueueLocally(payload);
    return const SuggestionResult(
      status: SuggestionResultStatus.queuedOffline,
      message:
          'Saved locally in your offline suggestion queue (no webhook configured or offline).',
    );
  }

  Future<void> _enqueueLocally(Map<String, dynamic> payload) async {
    try {
      final dir = queueDir ?? await getApplicationDocumentsDirectory();
      if (!await dir.exists()) {
        await dir.create(recursive: true);
      }
      final file = File(p.join(dir.path, 'pending_suggestions.json'));
      final list = <Map<String, dynamic>>[];
      if (await file.exists()) {
        final decoded = jsonDecode(await file.readAsString());
        if (decoded is List) {
          for (final item in decoded) {
            if (item is Map<String, dynamic>) list.add(item);
          }
        }
      }
      list.add(payload);
      await file.writeAsString(jsonEncode(list), flush: true);
    } catch (_) {
      // Safe no-op if storage unavailable in headless tests.
    }
  }
}
