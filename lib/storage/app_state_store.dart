import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../models/app_settings.dart';

/// Persists [AppSettings] (kid profiles, birthdays, language sliders, hidden
/// cards, recently seen history, and storage quotas) locally as JSON on-device.
/// Zero cloud telemetry or device identifiers.
class AppStateStore {
  AppStateStore({Directory? directory}) : _overrideDir = directory;

  final Directory? _overrideDir;
  Future<void> _writeChain = Future<void>.value();

  Future<File> _settingsFile() async {
    final dir = _overrideDir ?? await getApplicationDocumentsDirectory();
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return File(p.join(dir.path, 'yts_app_state.json'));
  }

  Future<AppSettings> load() async {
    try {
      final file = await _settingsFile();
      if (!await file.exists()) {
        return const AppSettings();
      }
      final raw = await file.readAsString();
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        return AppSettings.fromJson(decoded);
      }
    } catch (_) {}
    return const AppSettings();
  }

  Future<void> save(AppSettings settings) {
    final payload =
        const JsonEncoder.withIndent('  ').convert(settings.toJson());
    final op = _writeChain.then((_) async {
      final file = await _settingsFile();
      final tmp = File('${file.path}.tmp');
      await tmp.writeAsString(payload, flush: true);
      if (await file.exists()) {
        await file.delete();
      }
      await tmp.rename(file.path);
    });
    _writeChain = op.catchError((_) {});
    return op;
  }

  String exportBackupJson(AppSettings settings) {
    return const JsonEncoder.withIndent('  ').convert(settings.toJson());
  }

  AppSettings importBackupJson(String rawJson) {
    final decoded = jsonDecode(rawJson);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Backup must be a JSON object');
    }
    return AppSettings.fromJson(decoded);
  }
}
