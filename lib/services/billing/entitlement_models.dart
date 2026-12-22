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
    this.freeTrialDays,
    this.available = true,
  });

  final String packageId;
  final String productId;
  final SubscriptionTier tier;
  final BillingPeriod period;
  final String title;
  final String priceString;
  final String periodLabel;
  final String? savingsBadge;

  /// Length of the free trial the store offers this family, when it says so.
  final int? freeTrialDays;

  /// `false` when the store did not confirm this product, so it must not be
  /// sold: the price shown would only be a guess.
  final bool available;

  OfferingPackage copyWith({
    String? priceString,
    int? freeTrialDays,
    bool? available,
  }) {
    return OfferingPackage(
      packageId: packageId,
      productId: productId,
      tier: tier,
      period: period,
      title: title,
      priceString: priceString ?? this.priceString,
      periodLabel: periodLabel,
      savingsBadge: savingsBadge,
      freeTrialDays: freeTrialDays ?? this.freeTrialDays,
      available: available ?? this.available,
    );
  }

  static OfferingPackage? forProductId(String productId) {
    for (final pkg in defaultOfferings) {
      if (pkg.productId == productId) return pkg;
    }
    return null;
  }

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
    this.trialEndsAt,
    this.pendingProductId,
    this.pendingSince,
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

  /// End of the free trial, when the current period is one.
  final DateTime? trialEndsAt;

  /// A purchase the store has not finished yet (Ask to Buy, a slow payment).
  /// It unlocks nothing until the store confirms it.
  final String? pendingProductId;
  final DateTime? pendingSince;

  /// A pending purchase is shown for this long, then quietly forgotten.
  static const Duration pendingShownFor = Duration(days: 7);

  bool hasPendingPurchaseAt(DateTime now) {
    final since = pendingSince;
    if (pendingProductId == null || since == null) return false;
    return now.difference(since) < pendingShownFor;
  }

  bool isInTrialAt(DateTime now) {
    final end = trialEndsAt;
    return end != null && now.isBefore(end) && isActiveAt(now);
  }

  EntitlementStatus statusAt(DateTime now) {
    if (tier == SubscriptionTier.free) return EntitlementStatus.free;
    if (!isActiveAt(now)) return EntitlementStatus.expired;
    if (isInOfflineGraceAt(now)) return EntitlementStatus.offlineGrace;
    if (isInTrialAt(now)) return EntitlementStatus.trial;
    return EntitlementStatus.active;
  }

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
    DateTime? trialEndsAt,
    String? pendingProductId,
    DateTime? pendingSince,
    bool clearPending = false,
  }) {
    return EntitlementSnapshot(
      tier: tier ?? this.tier,
      productId: productId ?? this.productId,
      expiresAt: expiresAt ?? this.expiresAt,
      lastVerifiedAt: lastVerifiedAt ?? this.lastVerifiedAt,
      offlineGraceDays: offlineGraceDays ?? this.offlineGraceDays,
      trialEndsAt: trialEndsAt ?? this.trialEndsAt,
      pendingProductId:
          clearPending ? null : pendingProductId ?? this.pendingProductId,
      pendingSince: clearPending ? null : pendingSince ?? this.pendingSince,
    );
  }

  Map<String, dynamic> toJson() => {
        'schemaVersion': 1,
        'tier': tier.name,
        'productId': productId,
        'expiresAt': expiresAt?.toIso8601String(),
        'lastVerifiedAt': lastVerifiedAt.toIso8601String(),
        'offlineGraceDays': offlineGraceDays,
        'trialEndsAt': trialEndsAt?.toIso8601String(),
        'pendingProductId': pendingProductId,
        'pendingSince': pendingSince?.toIso8601String(),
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
      trialEndsAt: json['trialEndsAt'] != null
          ? DateTime.tryParse(json['trialEndsAt'].toString())
          : null,
      pendingProductId: json['pendingProductId']?.toString(),
      pendingSince: json['pendingSince'] != null
          ? DateTime.tryParse(json['pendingSince'].toString())
          : null,
    );
  }
}

/// Where a family's plan stands at a given moment.
enum EntitlementStatus {
  free,
  trial,
  active,
  offlineGrace,
  expired,
}

/// How a buy, restore or manage request ended. Every request ends in exactly
/// one of these; none of them throws at the screen.
enum BillingOutcomeStatus {
  purchased,
  restored,
  nothingToRestore,

  /// The store took the request but has not finished it (Ask to Buy, a slow
  /// payment). Nothing is unlocked yet.
  pending,
  cancelled,
  failed,
  storeUnavailable,

  /// The Parent Gate was not cleared, so the store was never contacted.
  gateRequired,
  manageOpened,
  manageInstructions,
}

class BillingOutcome {
  const BillingOutcome({
    required this.status,
    required this.snapshot,
    required this.message,
    this.errorCode,
  });

  final BillingOutcomeStatus status;
  final EntitlementSnapshot snapshot;

  /// Plain words for the grown-up. Never a raw error.
  final String message;

  /// Short technical code for logs and tests; never shown as the message.
  final String? errorCode;

  bool get isSuccess =>
      status == BillingOutcomeStatus.purchased ||
      status == BillingOutcomeStatus.restored ||
      status == BillingOutcomeStatus.manageOpened;

  bool get isProblem =>
      status == BillingOutcomeStatus.failed ||
      status == BillingOutcomeStatus.storeUnavailable ||
      status == BillingOutcomeStatus.gateRequired;
}

enum BillingErrorKind {
  cancelled,
  pending,
  storeUnavailable,
  productUnavailable,
  failed,
}

/// Raised by a [BillingProvider] when a store request does not end in a plan.
class BillingException implements Exception {
  const BillingException(this.kind, {this.code});

  final BillingErrorKind kind;
  final String? code;

  @override
  String toString() => 'BillingException(${kind.name}${code == null ? '' : ', $code'})';
}
