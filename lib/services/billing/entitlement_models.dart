enum SubscriptionTier {
  free,
  core,
  familyPro,
}

enum BillingPeriod {
  monthly,
  annual,
}

/// A purchasable subscription package displayed in the locked 2-tier paywall.
class OfferingPackage {
  const OfferingPackage({
    required this.packageId,
    required this.productId,
    required this.tier,
    required this.period,
    required this.title,
    required this.priceString,
    required this.periodLabel,
    this.savingsBadge,
  });

  final String packageId;
  final String productId;
  final SubscriptionTier tier;
  final BillingPeriod period;
  final String title;
  final String priceString;
  final String periodLabel;
  final String? savingsBadge;

  static const List<OfferingPackage> defaultOfferings = [
    OfferingPackage(
      packageId: 'core_monthly',
      productId: 'yts_core_monthly',
      tier: SubscriptionTier.core,
      period: BillingPeriod.monthly,
      title: 'Core',
      priceString: r'$2.99',
      periodLabel: '/ month',
    ),
    OfferingPackage(
      packageId: 'core_annual',
      productId: 'yts_core_annual',
      tier: SubscriptionTier.core,
      period: BillingPeriod.annual,
      title: 'Core',
      priceString: r'$24.99',
      periodLabel: '/ year',
      savingsBadge: 'Save 30%',
    ),
    OfferingPackage(
      packageId: 'family_pro_monthly',
      productId: 'yts_family_pro_monthly',
      tier: SubscriptionTier.familyPro,
      period: BillingPeriod.monthly,
      title: 'Family Pro',
      priceString: r'$4.99',
      periodLabel: '/ month',
    ),
    OfferingPackage(
      packageId: 'family_pro_annual',
      productId: 'yts_family_pro_annual',
      tier: SubscriptionTier.familyPro,
      period: BillingPeriod.annual,
      title: 'Family Pro',
      priceString: r'$39.99',
      periodLabel: '/ year',
      savingsBadge: 'Best Value · Save 33%',
    ),
  ];
}

/// Cached subscription entitlement with offline grace period support so
/// families on airplanes or offline tablets never lose access unexpectedly.
class EntitlementSnapshot {
  const EntitlementSnapshot({
    this.tier = SubscriptionTier.free,
    this.productId,
    this.expiresAt,
    required this.lastVerifiedAt,
    this.offlineGraceDays = 7,
  });

  factory EntitlementSnapshot.free({DateTime? now}) => EntitlementSnapshot(
        tier: SubscriptionTier.free,
        lastVerifiedAt: now ?? DateTime.now(),
      );

  final SubscriptionTier tier;
  final String? productId;
  final DateTime? expiresAt;
  final DateTime lastVerifiedAt;
  final int offlineGraceDays;

  /// Returns `true` if the subscription is currently valid (either unexpired or
  /// within the [offlineGraceDays] window since [expiresAt] and [lastVerifiedAt]).
  bool isActiveAt(DateTime now) {
    if (tier == SubscriptionTier.free) return false;
    final exp = expiresAt;
    if (exp == null) return true;
    if (!now.isAfter(exp)) return true;

    final graceDeadline = exp.add(Duration(days: offlineGraceDays));
    final verifyDeadline = lastVerifiedAt.add(Duration(days: offlineGraceDays));
    return !now.isAfter(graceDeadline) && !now.isAfter(verifyDeadline);
  }

  /// Returns `true` when the entitlement is past [expiresAt] but still honored
  /// thanks to the offline grace period.
  bool isInOfflineGraceAt(DateTime now) {
    if (tier == SubscriptionTier.free) return false;
    final exp = expiresAt;
    if (exp == null) return false;
    return now.isAfter(exp) && isActiveAt(now);
  }

  SubscriptionTier effectiveTierAt(DateTime now) {
    return isActiveAt(now) ? tier : SubscriptionTier.free;
  }

  bool hasCoreAt(DateTime now) {
    final eff = effectiveTierAt(now);
    return eff == SubscriptionTier.core || eff == SubscriptionTier.familyPro;
  }

  bool hasFamilyProAt(DateTime now) {
    return effectiveTierAt(now) == SubscriptionTier.familyPro;
  }

  EntitlementSnapshot copyWith({
    SubscriptionTier? tier,
    String? productId,
    DateTime? expiresAt,
    DateTime? lastVerifiedAt,
    int? offlineGraceDays,
  }) {
    return EntitlementSnapshot(
      tier: tier ?? this.tier,
      productId: productId ?? this.productId,
      expiresAt: expiresAt ?? this.expiresAt,
      lastVerifiedAt: lastVerifiedAt ?? this.lastVerifiedAt,
      offlineGraceDays: offlineGraceDays ?? this.offlineGraceDays,
    );
  }

  Map<String, dynamic> toJson() => {
        'schemaVersion': 1,
        'tier': tier.name,
        'productId': productId,
        'expiresAt': expiresAt?.toIso8601String(),
        'lastVerifiedAt': lastVerifiedAt.toIso8601String(),
        'offlineGraceDays': offlineGraceDays,
      };

  factory EntitlementSnapshot.fromJson(Map<String, dynamic> json) {
    final tier = SubscriptionTier.values.firstWhere(
      (t) => t.name == json['tier']?.toString(),
      orElse: () => SubscriptionTier.free,
    );
    return EntitlementSnapshot(
      tier: tier,
      productId: json['productId']?.toString(),
      expiresAt: json['expiresAt'] != null
          ? DateTime.tryParse(json['expiresAt'].toString())
          : null,
      lastVerifiedAt:
          DateTime.tryParse((json['lastVerifiedAt'] ?? '').toString()) ??
              DateTime.now(),
      offlineGraceDays: (json['offlineGraceDays'] as num?)?.toInt() ?? 7,
    );
  }
}
