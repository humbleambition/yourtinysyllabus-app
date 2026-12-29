import 'dart:typed_data';

import 'family_cloud_models.dart';

/// Pluggable "Bring Your Own Family Cloud" storage backend.
///
/// Works identically on iOS and Android with zero company servers and zero
/// unapproved third-party OAuth SDKs.
abstract class FamilyCloudProvider {
  /// Reserved non-card control/metadata filenames inside a Family Cloud folder
  /// so future sync manifests never collide with `.ytscard` bundles or remote
  /// transition timer state.
  static const Set<String> reservedControlFileNames = {
    'family_roster.json',
    RemoteTransitionTimerPayload.fileName,
    'family_sync_state.json',
    'family_manifest.json',
    'sync_manifest.json',
  };

  /// Verifies that the configured family cloud folder is reachable and
  /// writable/readable.
  Future<bool> testConnection();

  /// Lists all `.ytscard` bundles currently stored in the shared family folder.
  Future<List<RemoteCardEntry>> listCards();

  /// Uploads a `.ytscard` ZIP bundle to the shared family folder and returns
  /// its ETag (or content version token).
  Future<String> uploadCard({
    required String cardId,
    required Uint8List zipBytes,
  });

  /// Downloads the raw `.ytscard` ZIP bytes for [cardId].
  Future<Uint8List> downloadCard(String cardId);

  /// Removes a `.ytscard` bundle from the shared family folder.
  Future<void> deleteCard(String cardId);

  /// Uploads the lightweight kid nickname/avatar roster (`family_roster.json`)
  /// so remote family contributors can target specific kids.
  Future<void> uploadRoster(List<FamilyKidRosterEntry> kids);

  /// Downloads the family kid roster (`family_roster.json`), returning an empty
  /// list if none has been published yet.
  Future<List<FamilyKidRosterEntry>> downloadRoster();

  /// Validates that a card ID is safe for use as a filename segment.
  static String validateCardId(String cardId) {
    final trimmed = cardId.trim();
    if (trimmed.isEmpty || !RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(trimmed)) {
      throw FormatException('Invalid cardId for Family Cloud: $cardId');
    }
    return trimmed;
  }
}

/// Extended capability for Family Cloud providers that support syncing the
/// lightweight `transition_timer_state.json` remote timer payload.
abstract class TransitionTimerCloudProvider implements FamilyCloudProvider {
  Future<void> uploadTimerState(RemoteTransitionTimerPayload payload);
  Future<RemoteTransitionTimerPayload?> downloadTimerState();
}

/// Abstraction for checking whether the device is currently on Wi-Fi before
/// running automatic background Family Cloud syncs.
abstract class NetworkConnectivityChecker {
  Future<bool> isOnWifi();
}

/// Default connectivity checker that permits sync when requested (or when
/// platform Wi-Fi telemetry isn't injected).
class DefaultNetworkConnectivityChecker implements NetworkConnectivityChecker {
  const DefaultNetworkConnectivityChecker({this.assumeWifi = true});

  final bool assumeWifi;

  @override
  Future<bool> isOnWifi() async => assumeWifi;
}
