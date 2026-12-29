import '../models/kid_profile.dart';

/// Pure helper for stable multi-child profile ID targeting.
///
/// Convention:
/// - `0` profiles -> `const []` (generic fallback).
/// - `1` profile -> `[profiles.first.id]` (auto-targeted; no checkboxes).
/// - `2+` profiles -> `const []` represents "All kids"; otherwise a non-empty
///   deduplicated subset of valid profile IDs in [profiles] order.
class ProfileTargeting {
  const ProfileTargeting._();

  static List<String> normalizeSelection({
    required List<String> selectedIds,
    required List<KidProfile> profiles,
  }) {
    if (profiles.isEmpty) return const <String>[];
    if (profiles.length == 1) return <String>[profiles.first.id];
    if (selectedIds.isEmpty) return const <String>[];

    final validSet = selectedIds.toSet();
    final kept = [
      for (final p in profiles)
        if (validSet.contains(p.id)) p.id,
    ];
    if (kept.isEmpty || kept.length == profiles.length) {
      return const <String>[];
    }
    return kept;
  }

  static bool isAllSelected(
    List<String> selectedIds,
    List<KidProfile> profiles,
  ) {
    if (profiles.length < 2) return false;
    if (selectedIds.isEmpty) return true;
    final idSet = selectedIds.toSet();
    return profiles.every((p) => idSet.contains(p.id));
  }

  static List<String> toggleAll({
    required bool selectAll,
    required List<KidProfile> profiles,
  }) {
    if (profiles.isEmpty) return const <String>[];
    if (profiles.length == 1) return <String>[profiles.first.id];
    if (selectAll) return const <String>[];
    // Prevent empty selection: fall back to the first profile.
    return <String>[profiles.first.id];
  }

  static List<String> toggleProfile({
    required String profileId,
    required bool selected,
    required List<String> currentSelectedIds,
    required List<KidProfile> profiles,
  }) {
    if (profiles.isEmpty) return const <String>[];
    if (profiles.length == 1) return <String>[profiles.first.id];

    final validIds = {for (final p in profiles) p.id};
    final normalized = normalizeSelection(
      selectedIds: currentSelectedIds,
      profiles: profiles,
    );
    final working = normalized.isEmpty
        ? Set<String>.from(validIds)
        : Set<String>.from(normalized);

    if (selected) {
      if (validIds.contains(profileId)) {
        working.add(profileId);
      }
    } else {
      working.remove(profileId);
    }

    if (working.isEmpty) {
      // Prevent empty selection: keep previous valid selection.
      return normalized;
    }
    if (working.length == profiles.length) {
      return const <String>[];
    }
    return [
      for (final p in profiles)
        if (working.contains(p.id)) p.id,
    ];
  }
}
