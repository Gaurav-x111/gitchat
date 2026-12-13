// apps/client/lib/core/constants.dart
/// Centralized constants for the Gitchat app
library;

class AppConstants {
  // API Endpoints
  static const String cloudflareWorkerBaseUrl = String.fromEnvironment(
    'CLOUDFLARE_WORKER_URL',
    defaultValue: 'https://gitchat-server.080bei018.workers.dev',
  );
  
  static const String githubOAuthUrl = 'https://github.com/login/oauth/authorize';
  static const String githubClientId = String.fromEnvironment(
    'GITHUB_CLIENT_ID',
    defaultValue: 'Ov23liJJuxiNyEPOzard',
  );
  
  static const String githubScope = 'read:user user:email repo';
  
  // OAuth Callback URL (configured in GitHub OAuth App settings)
  static const String oauthCallbackUrlScheme = 'gitchat';
  static const String oauthCallbackUrlHost = 'oauth2redirect';
  static const String oauthCallbackUrl = 'gitchat://oauth2redirect';
  
  // Database
  static const String localDbName = 'gitchat.db';
  static const int localDbVersion = 1;
  
  // iroh
  static const String irohNodeIdKey = 'iroh_node_id';
  static const String irohSecretKeyKey = 'iroh_secret_key';
  static const String userPublicKeyKey = 'user_public_key';
  
  // Backup
  static const String githubBackupRepoKey = 'github_backup_repo';
  static const String githubBackupFormatKey = 'github_backup_format'; // 'md' or 'json'
  
  // UI
  static const double maxImageSizeKb = 200;
  static const int maxVideoSizeMb = 50;
  static const int maxFileSizeMb = 100;
  
  // Timing
  static const Duration messagePollInterval = Duration(seconds: 30);
  static const Duration typingTimeout = Duration(seconds: 3);
  
  // Keys for SharedPreferences
  static const String isLoggedInKey = 'is_logged_in';
  static const String currentUserKey = 'current_user';
  static const String accessTokenKey = 'access_token';
  static const String themeModeKey = 'theme_mode';
  /// Login-screen "Server URL" override (persisted custom API base URL).
  static const String serverUrlOverrideKey = 'server_url_override';
}

// Theme constants matching GitHub Dark Dimmed / Linear aesthetic
class ThemeConstants {
  // Dark Mode (Default) - GitHub Dark Dimmed
  static const int darkBackground = 0xFF0D1117;
  static const int darkSurface = 0xFF161B22;
  static const int darkSurfaceVariant = 0xFF21262D;
  static const int darkBorder = 0xFF30363D;
  static const int darkBorderMuted = 0xFF21262D;
  static const int darkPrimary = 0xFF58A6FF;
  static const int darkPrimaryContainer = 0xFF1F3A5F;
  static const int darkOnPrimary = 0xFF0D1117;
  static const int darkOnSurface = 0xFFE6EDF3;
  static const int darkOnSurfaceVariant = 0xFF8B949E;
  static const int darkSuccess = 0xFF3FB950;
  static const int darkError = 0xFFF85149;
  static const int darkWarning = 0xFFD29922;
  static const int darkOverlay = 0xBF0D1117;
  
  // Light Mode - Clean minimalist
  static const int lightBackground = 0xFFFFFFFF;
  static const int lightSurface = 0xFFF6F8FA;
  static const int lightSurfaceVariant = 0xFFEEF1F5;
  static const int lightBorder = 0xFFD0D7DE;
  static const int lightBorderMuted = 0xFFE1E4E8;
  static const int lightPrimary = 0xFF0969DA;
  static const int lightPrimaryContainer = 0xFFD0E4FF;
  static const int lightOnPrimary = 0xFFFFFFFF;
  static const int lightOnSurface = 0xFF1F2328;
  static const int lightOnSurfaceVariant = 0xFF656D76;
  static const int lightSuccess = 0xFF2DA44E;
  static const int lightError = 0xFFCF222E;
  static const int lightWarning = 0xFF9A6700;
  static const int lightOverlay = 0xBF1F2328;
  
  // Shared
  static const double borderRadiusSmall = 6.0;
  static const double borderRadiusMedium = 12.0;
  static const double borderRadiusLarge = 16.0;
  static const double spacingXs = 4.0;
  static const double spacingSm = 8.0;
  static const double spacingMd = 16.0;
  static const double spacingLg = 24.0;
  static const double spacingXl = 32.0;
  
  static const Duration animationFast = Duration(milliseconds: 150);
  static const Duration animationMedium = Duration(milliseconds: 250);
  static const Duration animationSlow = Duration(milliseconds: 350);
}