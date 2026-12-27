import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

/// Least-privilege scope descriptions displayed to parents & contributors
/// before starting Google OAuth sign-in.
class GoogleDriveOAuthScopeNote {
  const GoogleDriveOAuthScopeNote({
    required this.scope,
    required this.title,
    required this.description,
  });

  final String scope;
  final String title;
  final String description;
}

/// Public OAuth 2.0 PKCE configuration for Google Drive Family Cloud Sync.
///
/// Uses native system auth sessions (`ASWebAuthenticationSession` on iOS and
/// system browser / Custom Tabs on Android) via PKCE (RFC 7636) with zero
/// client secrets and zero third-party tracking SDKs.
class GoogleDriveOAuthConfig {
  const GoogleDriveOAuthConfig({
    this.clientId = defaultClientId,
    this.redirectUri = defaultRedirectUri,
    this.scopes = defaultScopes,
    this.authorizationEndpoint = defaultAuthorizationEndpoint,
    this.tokenEndpoint = defaultTokenEndpoint,
    this.userInfoEndpoint = defaultUserInfoEndpoint,
    this.revokeEndpoint = defaultRevokeEndpoint,
  });

  /// Passed at build time via `--dart-define=YTS_GOOGLE_OAUTH_CLIENT_ID=...`.
  /// Public mobile OAuth client ID (no client secret is ever embedded in app).
  static const String defaultClientId = String.fromEnvironment(
    'YTS_GOOGLE_OAUTH_CLIENT_ID',
    defaultValue: '',
  );

  /// Redirect URI registered in AndroidManifest / Info.plist.
  static const String defaultRedirectUri = String.fromEnvironment(
    'YTS_GOOGLE_OAUTH_REDIRECT_URI',
    defaultValue: 'yourtinysyllabus://oauth',
  );

  static const List<String> defaultScopes = [
    'https://www.googleapis.com/auth/drive.file',
    'openid',
    'email',
  ];

  static const List<GoogleDriveOAuthScopeNote> scopeNotes = [
    GoogleDriveOAuthScopeNote(
      scope: 'https://www.googleapis.com/auth/drive.file',
      title: 'App-Created & Shared Family Folders Only (drive.file)',
      description:
          'Creates and syncs only your Your Tiny Syllabus family folder and per-child subfolders (and folders shared with you via Your Tiny Syllabus). Cannot read or modify any other files in your Google Drive.',
    ),
    GoogleDriveOAuthScopeNote(
      scope: 'openid email',
      title: 'Google Account Email (openid, email)',
      description:
          'Shows which Google account is signed in and matches invite-only child folders shared with your email. Stored strictly on this device — never sent to our servers.',
    ),
  ];

  static const String defaultAuthorizationEndpoint =
      'https://accounts.google.com/o/oauth2/v2/auth';
  static const String defaultTokenEndpoint =
      'https://oauth2.googleapis.com/token';
  static const String defaultUserInfoEndpoint =
      'https://www.googleapis.com/oauth2/v3/userinfo';
  static const String defaultRevokeEndpoint =
      'https://oauth2.googleapis.com/revoke';

  final String clientId;
  final String redirectUri;
  final List<String> scopes;
  final String authorizationEndpoint;
  final String tokenEndpoint;
  final String userInfoEndpoint;
  final String revokeEndpoint;

  bool get isConfigured => clientId.trim().isNotEmpty;

  String get callbackScheme {
    final uri = Uri.tryParse(redirectUri.trim());
    if (uri != null && uri.scheme.isNotEmpty) return uri.scheme;
    return 'yourtinysyllabus';
  }
}

/// Active Google OAuth session returned after PKCE sign-in or token refresh.
class GoogleOAuthSession {
  const GoogleOAuthSession({
    required this.email,
    required this.accessToken,
    this.refreshToken = '',
    this.expiresAt,
    this.scopes = GoogleDriveOAuthConfig.defaultScopes,
  });

  final String email;
  final String accessToken;
  final String refreshToken;
  final DateTime? expiresAt;
  final List<String> scopes;

  bool isExpired({DateTime? now, Duration skew = const Duration(minutes: 2)}) {
    final exp = expiresAt;
    if (exp == null) return false;
    final check = (now ?? DateTime.now().toUtc()).add(skew);
    return !check.isBefore(exp);
  }

  GoogleOAuthSession copyWith({
    String? email,
    String? accessToken,
    String? refreshToken,
    DateTime? expiresAt,
    List<String>? scopes,
  }) {
    return GoogleOAuthSession(
      email: email ?? this.email,
      accessToken: accessToken ?? this.accessToken,
      refreshToken: refreshToken ?? this.refreshToken,
      expiresAt: expiresAt ?? this.expiresAt,
      scopes: scopes ?? this.scopes,
    );
  }

  /// Never prints access or refresh tokens to logs.
  @override
  String toString() =>
      'GoogleOAuthSession(email: $email, expiresAt: $expiresAt, scopes: ${scopes.length})';
}

/// Result returned from the native system browser authorization session.
class GoogleOAuthAuthCodeResult {
  const GoogleOAuthAuthCodeResult({
    required this.authorizationCode,
    required this.state,
  });

  final String authorizationCode;
  final String state;
}

/// User-facing exception thrown when OAuth sign-in cannot complete.
class GoogleOAuthException implements Exception {
  const GoogleOAuthException(this.message, {this.cancelled = false});

  final String message;
  final bool cancelled;

  @override
  String toString() => message;
}

/// Platform seam that launches the system OAuth sheet (`ASWebAuthenticationSession`
/// on iOS, system browser / Custom Tabs on Android) and captures the redirect URI.
abstract class GoogleDriveOAuthAuthorizer {
  Future<GoogleOAuthAuthCodeResult> authorize(
    Uri authorizationUri, {
    required String callbackScheme,
  });
}

/// Default platform authorizer backed by `com.striatumos.yourtinysyllabus/oauth`.
class PlatformGoogleOAuthAuthorizer implements GoogleDriveOAuthAuthorizer {
  const PlatformGoogleOAuthAuthorizer({
    MethodChannel? channel,
  }) : _channel = channel ?? defaultChannel;

  static const MethodChannel defaultChannel = MethodChannel(
    'com.striatumos.yourtinysyllabus/oauth',
  );

  final MethodChannel _channel;

  @override
  Future<GoogleOAuthAuthCodeResult> authorize(
    Uri authorizationUri, {
    required String callbackScheme,
  }) async {
    try {
      final callbackUrl = await _channel.invokeMethod<String>(
        'startAuthSession',
        <String, dynamic>{
          'url': authorizationUri.toString(),
          'callbackScheme': callbackScheme,
        },
      );
      if (callbackUrl == null || callbackUrl.trim().isEmpty) {
        throw const GoogleOAuthException(
          'Google sign-in was cancelled.',
          cancelled: true,
        );
      }
      return parseCallbackUri(Uri.parse(callbackUrl));
    } on PlatformException catch (err) {
      final isCancelled = err.code == 'CANCELLED' ||
          err.code == 'CANCELED' ||
          (err.message?.toLowerCase().contains('cancel') ?? false);
      throw GoogleOAuthException(
        isCancelled
            ? 'Google sign-in was cancelled.'
            : (err.message ?? 'Google sign-in failed on this device.'),
        cancelled: isCancelled,
      );
    } on MissingPluginException {
      throw const GoogleOAuthException(
        'Google OAuth sign-in requires an iOS or Android device build.',
      );
    }
  }

  /// Parses the OAuth redirect callback URI and extracts `code` and `state`.
  static GoogleOAuthAuthCodeResult parseCallbackUri(Uri callbackUri) {
    final error = callbackUri.queryParameters['error'];
    if (error != null && error.isNotEmpty) {
      final desc = callbackUri.queryParameters['error_description'];
      final cancelled = error == 'access_denied';
      throw GoogleOAuthException(
        cancelled
            ? 'Google sign-in was cancelled.'
            : 'Google sign-in error: ${desc ?? error}',
        cancelled: cancelled,
      );
    }
    final code = (callbackUri.queryParameters['code'] ?? '').trim();
    final state = (callbackUri.queryParameters['state'] ?? '').trim();
    if (code.isEmpty) {
      throw const GoogleOAuthException(
        'Google sign-in callback did not include an authorization code.',
      );
    }
    return GoogleOAuthAuthCodeResult(authorizationCode: code, state: state);
  }
}

/// Standard Google OAuth 2.0 PKCE client for Family Cloud Sync.
class GoogleDriveOAuthService {
  GoogleDriveOAuthService({
    this.config = const GoogleDriveOAuthConfig(),
    GoogleDriveOAuthAuthorizer? authorizer,
    http.Client? httpClient,
    Random? random,
  })  : _authorizer = authorizer ?? const PlatformGoogleOAuthAuthorizer(),
        _httpClient = httpClient ?? http.Client(),
        _ownsClient = httpClient == null,
        _random = random ?? Random.secure();

  final GoogleDriveOAuthConfig config;
  final GoogleDriveOAuthAuthorizer _authorizer;
  final http.Client _httpClient;
  final bool _ownsClient;
  final Random _random;

  static const String _pkceChars =
      'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~';

  /// Generates a high-entropy RFC 7636 PKCE `code_verifier`.
  String generateCodeVerifier({int length = 64}) {
    final safeLen = length.clamp(43, 128);
    return List<String>.generate(
      safeLen,
      (_) => _pkceChars[_random.nextInt(_pkceChars.length)],
    ).join();
  }

  /// Computes RFC 7636 `S256` `code_challenge = BASE64URL(SHA256(verifier))`.
  static String computeCodeChallenge(String codeVerifier) {
    final digest = sha256.convert(utf8.encode(codeVerifier));
    return base64Url.encode(digest.bytes).replaceAll('=', '');
  }

  String _generateState() {
    final bytes = List<int>.generate(24, (_) => _random.nextInt(256));
    return base64Url.encode(bytes).replaceAll('=', '');
  }

  /// Builds the Google OAuth 2.0 PKCE authorization URI.
  Uri buildAuthorizationUri({
    required String codeChallenge,
    required String state,
    String? loginHint,
  }) {
    final base = Uri.parse(config.authorizationEndpoint);
    final params = <String, String>{
      'client_id': config.clientId.trim(),
      'redirect_uri': config.redirectUri.trim(),
      'response_type': 'code',
      'scope': config.scopes.join(' '),
      'code_challenge': codeChallenge,
      'code_challenge_method': 'S256',
      'state': state,
      'access_type': 'offline',
      'prompt': 'consent select_account',
      if (loginHint != null && loginHint.trim().isNotEmpty)
        'login_hint': loginHint.trim(),
    };
    return base.replace(queryParameters: params);
  }

  /// Runs interactive Google OAuth 2.0 PKCE sign-in and fetches the connected
  /// Google account email.
  Future<GoogleOAuthSession> signIn({String? loginHint}) async {
    if (!config.isConfigured) {
      throw const GoogleOAuthException(
        'Google OAuth client ID is not configured in this build. Pass --dart-define=YTS_GOOGLE_OAUTH_CLIENT_ID=<client-id> when building.',
      );
    }

    final verifier = generateCodeVerifier();
    final challenge = computeCodeChallenge(verifier);
    final expectedState = _generateState();
    final authUri = buildAuthorizationUri(
      codeChallenge: challenge,
      state: expectedState,
      loginHint: loginHint,
    );

    final authResult = await _authorizer.authorize(
      authUri,
      callbackScheme: config.callbackScheme,
    );
    if (authResult.state.isNotEmpty && authResult.state != expectedState) {
      throw const GoogleOAuthException(
        'Google sign-in state verification failed. Please try again.',
      );
    }

    final tokenRes = await _httpClient.post(
      Uri.parse(config.tokenEndpoint),
      headers: const {'Content-Type': 'application/x-www-form-urlencoded'},
      body: <String, String>{
        'client_id': config.clientId.trim(),
        'code': authResult.authorizationCode,
        'code_verifier': verifier,
        'grant_type': 'authorization_code',
        'redirect_uri': config.redirectUri.trim(),
      },
    );
    if (tokenRes.statusCode < 200 || tokenRes.statusCode >= 300) {
      throw GoogleOAuthException(
        'Google token exchange failed (${tokenRes.statusCode}). Please try signing in again.',
      );
    }

    final tokenJson = jsonDecode(tokenRes.body) as Map<String, dynamic>;
    final accessToken = (tokenJson['access_token'] ?? '').toString().trim();
    if (accessToken.isEmpty) {
      throw const GoogleOAuthException(
        'Google sign-in succeeded without returning an access token.',
      );
    }
    final refreshToken = (tokenJson['refresh_token'] ?? '').toString().trim();
    final expiresInSec = (tokenJson['expires_in'] as num?)?.toInt();
    final expiresAt = expiresInSec != null && expiresInSec > 0
        ? DateTime.now().toUtc().add(Duration(seconds: expiresInSec))
        : null;
    final rawScope = (tokenJson['scope'] ?? '').toString().trim();
    final scopes = rawScope.isNotEmpty
        ? rawScope.split(RegExp(r'\s+')).where((s) => s.isNotEmpty).toList()
        : List<String>.from(config.scopes);

    final email = await _fetchUserEmail(accessToken) ?? (loginHint ?? '');
    return GoogleOAuthSession(
      email: email,
      accessToken: accessToken,
      refreshToken: refreshToken,
      expiresAt: expiresAt,
      scopes: scopes,
    );
  }

  /// Refreshes an expired access token using the stored OAuth refresh token.
  Future<GoogleOAuthSession> refreshSession(GoogleOAuthSession current) async {
    if (!config.isConfigured || current.refreshToken.trim().isEmpty) {
      throw const GoogleOAuthException(
        'Sign in with Google again to refresh your Drive access.',
      );
    }
    final res = await _httpClient.post(
      Uri.parse(config.tokenEndpoint),
      headers: const {'Content-Type': 'application/x-www-form-urlencoded'},
      body: <String, String>{
        'client_id': config.clientId.trim(),
        'refresh_token': current.refreshToken.trim(),
        'grant_type': 'refresh_token',
      },
    );
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw GoogleOAuthException(
        'Could not refresh Google Drive session (${res.statusCode}). Please sign in again.',
      );
    }
    final json = jsonDecode(res.body) as Map<String, dynamic>;
    final nextAccess = (json['access_token'] ?? '').toString().trim();
    if (nextAccess.isEmpty) {
      throw const GoogleOAuthException(
        'Google refresh response did not include an access token.',
      );
    }
    final expiresInSec = (json['expires_in'] as num?)?.toInt();
    final expiresAt = expiresInSec != null && expiresInSec > 0
        ? DateTime.now().toUtc().add(Duration(seconds: expiresInSec))
        : null;
    return current.copyWith(
      accessToken: nextAccess,
      expiresAt: expiresAt,
    );
  }

  /// Best-effort token revocation on sign-out.
  Future<void> revokeToken(String token) async {
    final trimmed = token.trim();
    if (trimmed.isEmpty) return;
    try {
      await _httpClient.post(
        Uri.parse(config.revokeEndpoint),
        headers: const {'Content-Type': 'application/x-www-form-urlencoded'},
        body: <String, String>{'token': trimmed},
      );
    } catch (_) {}
  }

  Future<String?> _fetchUserEmail(String accessToken) async {
    try {
      final res = await _httpClient.get(
        Uri.parse(config.userInfoEndpoint),
        headers: <String, String>{
          'Authorization': 'Bearer $accessToken',
        },
      );
      if (res.statusCode >= 200 && res.statusCode < 300) {
        final decoded = jsonDecode(res.body);
        if (decoded is Map<String, dynamic>) {
          final email = (decoded['email'] ?? '').toString().trim();
          if (email.isNotEmpty) return email;
        }
      }
    } catch (_) {}
    return null;
  }

  void dispose() {
    if (_ownsClient) _httpClient.close();
  }
}
