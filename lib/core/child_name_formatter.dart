import '../models/kid_profile.dart';

/// Pure helper for resolving child display name(s) across Parent Zone copy.
class ChildNameFormatter {
  const ChildNameFormatter._();

  static List<String> _cleanNames(List<KidProfile> profiles) => [
        for (final p in profiles)
          if (p.name.trim().isNotEmpty) p.name.trim(),
      ];

  static String _joinWithConjunction(
    List<String> names,
    String conjunction,
  ) {
    if (names.length == 1) return names.first;
    if (names.length == 2) return '${names[0]} $conjunction ${names[1]}';
    final leading = names.sublist(0, names.length - 1).join(', ');
    return '$leading, $conjunction ${names.last}';
  }

  /// Joins profile names with `"and"`:
  /// - `0` profiles -> [fallback]
  /// - `1` profile -> `'Geo'`
  /// - `2` profiles -> `'Geo and Mia'`
  /// - `3+` profiles -> `'Geo, Mia, and Leo'`
  static String joinAnd(
    List<KidProfile> profiles, {
    String fallback = 'your child',
  }) {
    final names = _cleanNames(profiles);
    if (names.isEmpty) return fallback;
    return _joinWithConjunction(names, 'and');
  }

  /// Joins profile names with `"or"`:
  /// - `0` profiles -> [fallback]
  /// - `1` profile -> `'Geo'`
  /// - `2` profiles -> `'Geo or Mia'`
  /// - `3+` profiles -> `'Geo, Mia, or Leo'`
  static String joinOr(
    List<KidProfile> profiles, {
    String fallback = 'your child',
  }) {
    final names = _cleanNames(profiles);
    if (names.isEmpty) return fallback;
    return _joinWithConjunction(names, 'or');
  }

  /// Possessive phrase for one or more children (e.g. `"Geo's"`,
  /// `"Geo and Mia's"`, or [fallback] when empty).
  static String possessive(
    List<KidProfile> profiles, {
    String fallback = "your child's",
  }) {
    final names = _cleanNames(profiles);
    if (names.isEmpty) return fallback;
    return "${_joinWithConjunction(names, 'and')}'s";
  }

  /// Subject + verb agreement helper: `"your child keeps"`, `"Geo keeps"`,
  /// `"Geo and Mia keep"`.
  static String subjectKeepsPlaying(List<KidProfile> profiles) {
    final names = _cleanNames(profiles);
    if (names.isEmpty) return 'your child keeps';
    if (names.length == 1) return '${names.first} keeps';
    return '${_joinWithConjunction(names, 'and')} keep';
  }

  /// Subject + verb agreement helper for `"uses"` / `"use"`.
  static String subjectUses(List<KidProfile> profiles) {
    final names = _cleanNames(profiles);
    if (names.isEmpty) return 'your child uses';
    if (names.length == 1) return '${names.first} uses';
    return '${_joinWithConjunction(names, 'and')} use';
  }

  /// Formats a list of target profile IDs into display names.
  static String namesForIds(
    List<String> profileIds,
    List<KidProfile> profiles, {
    String allLabel = 'All kids',
    String fallback = 'your child',
  }) {
    if (profiles.isEmpty) return fallback;
    if (profiles.length == 1) {
      final name = profiles.first.name.trim();
      return name.isEmpty ? fallback : name;
    }
    if (profileIds.isEmpty) return allLabel;
    final idSet = profileIds.toSet();
    final matched = [
      for (final p in profiles)
        if (idSet.contains(p.id)) p,
    ];
    if (matched.isEmpty || matched.length == profiles.length) {
      return allLabel;
    }
    return joinAnd(matched, fallback: allLabel);
  }
}
