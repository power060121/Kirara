/// 编译期注入的应用配置（通过 --dart-define 传入）：
///   flutter build apk --dart-define=GITHUB_REPO=owner/repo --dart-define=APP_VERSION=1.2.0
class AppConfig {
  /// GitHub 仓库 `owner/repo`，用于从 Releases 检查更新；为空时关闭更新检查。
  static const String githubRepo = String.fromEnvironment('GITHUB_REPO', defaultValue: '');

  /// 当前应用版本（不含前导 v，与 pubspec.yaml 的 version 保持一致）。
  static const String appVersion = String.fromEnvironment('APP_VERSION', defaultValue: '1.0.0');

  /// GitHub API 基地址；网络受限时可改为镜像/反代地址（--dart-define=UPDATE_API_BASE=...）。
  static const String updateApiBase = String.fromEnvironment(
    'UPDATE_API_BASE',
    defaultValue: 'https://api.github.com',
  );

  static final RegExp _repoPattern = RegExp(r'^[\w.-]+/[\w.-]+$');

  static bool get hasUpdateRepo => _repoPattern.hasMatch(githubRepo.trim());

  /// 发布页地址（浏览器兜底下载入口）。
  static String get releasesPageUrl =>
      hasUpdateRepo ? 'https://github.com/${githubRepo.trim()}/releases/latest' : '';
}
