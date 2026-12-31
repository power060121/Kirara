import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

/// 检查更新失败（网络不可达、仓库未配置、接口异常等）。
class UpdateException implements Exception {
  final String message;
  final int? statusCode;

  const UpdateException(this.message, {this.statusCode});

  @override
  String toString() => message;
}

/// Release 里的一个附件（APK / EXE / ZIP）。
class ReleaseAsset {
  final String name;
  final String downloadUrl;
  final int size;
  final String contentType;

  const ReleaseAsset({
    required this.name,
    required this.downloadUrl,
    this.size = 0,
    this.contentType = '',
  });

  factory ReleaseAsset.fromJson(Map<String, dynamic> json) {
    return ReleaseAsset(
      name: (json['name'] ?? '').toString(),
      downloadUrl: (json['browser_download_url'] ?? '').toString(),
      size: json['size'] is num ? (json['size'] as num).toInt() : 0,
      contentType: (json['content_type'] ?? '').toString(),
    );
  }
}

/// GitHub Release 解析结果。
class AppRelease {
  /// 归一化版本号（去掉前导 v 与 +build 元数据），例如 `1.2.0`。
  final String version;
  final String tagName;
  final String title;
  final String notes;
  final String htmlUrl;
  final DateTime? publishedAt;
  final List<ReleaseAsset> assets;

  const AppRelease({
    required this.version,
    required this.tagName,
    this.title = '',
    this.notes = '',
    this.htmlUrl = '',
    this.publishedAt,
    this.assets = const [],
  });

  factory AppRelease.fromJson(Map<String, dynamic> json) {
    final tag = (json['tag_name'] ?? '').toString();
    final rawAssets = json['assets'];
    return AppRelease(
      version: normalizeVersion(tag),
      tagName: tag,
      title: (json['name'] ?? '').toString(),
      notes: (json['body'] ?? '').toString(),
      htmlUrl: (json['html_url'] ?? '').toString(),
      publishedAt: DateTime.tryParse((json['published_at'] ?? '').toString()),
      assets: rawAssets is List
          ? rawAssets
              .whereType<Map>()
              .map((e) => ReleaseAsset.fromJson(Map<String, dynamic>.from(e)))
              .where((a) => a.name.isNotEmpty && a.downloadUrl.isNotEmpty)
              .toList(growable: false)
          : const [],
    );
  }

  /// 按平台挑选安装包：Android 取 `.apk`；桌面优先 `.exe`，其次 `.zip`。
  ReleaseAsset? assetFor({required bool android}) {
    ReleaseAsset? pick(List<String> suffixes) {
      for (final suffix in suffixes) {
        for (final a in assets) {
          if (a.name.toLowerCase().endsWith(suffix)) return a;
        }
      }
      return null;
    }

    if (android) return pick(const ['.apk']);
    return pick(const ['.exe', '.zip']);
  }
}

/// 归一化版本号：`v1.2.0+3` → `1.2.0`；`V1.2` → `1.2.0`。
String normalizeVersion(String raw) {
  var v = raw.trim();
  if (v.startsWith('v') || v.startsWith('V')) v = v.substring(1);
  final plus = v.indexOf('+');
  if (plus >= 0) v = v.substring(0, plus);
  final dash = v.indexOf('-');
  if (dash >= 0) v = v.substring(0, dash);
  final parts = v.split('.').where((e) => e.isNotEmpty).toList();
  final nums = <int>[
    for (var i = 0; i < 3; i++) i < parts.length ? (int.tryParse(parts[i]) ?? 0) : 0,
  ];
  return nums.join('.');
}

/// 比较两个版本号，返回负数 / 0 / 正数。支持前导 v、+build、-prerelease（预发布版低于正式版）。
int compareVersions(String a, String b) {
  (List<int>, String) parse(String raw) {
    var s = raw.trim();
    if (s.startsWith('v') || s.startsWith('V')) s = s.substring(1);
    final plus = s.indexOf('+');
    if (plus >= 0) s = s.substring(0, plus);
    final dash = s.indexOf('-');
    final pre = dash >= 0 ? s.substring(dash + 1) : '';
    final core = dash >= 0 ? s.substring(0, dash) : s;
    final nums = <int>[for (final part in core.split('.')) int.tryParse(part.trim()) ?? 0];
    while (nums.length < 3) {
      nums.add(0);
    }
    return (nums, pre);
  }

  final (na, preA) = parse(a);
  final (nb, preB) = parse(b);
  for (var i = 0; i < 3; i++) {
    if (na[i] != nb[i]) return na[i].compareTo(nb[i]);
  }
  if (preA == preB) return 0;
  if (preA.isEmpty) return 1; // 正式版 > 预发布版
  if (preB.isEmpty) return -1;
  return preA.compareTo(preB);
}

/// 检查 GitHub Releases 是否有新版本。
class UpdateChecker {
  final String repo;
  final String baseUrl;
  final String currentVersion;
  final Duration timeout;
  final http.Client _client;

  UpdateChecker({
    required String repo,
    required this.currentVersion,
    this.baseUrl = 'https://api.github.com',
    this.timeout = const Duration(seconds: 10),
    http.Client? client,
  })  : repo = repo.trim(),
        _client = client ?? http.Client();

  bool get isConfigured => RegExp(r'^[\w.-]+/[\w.-]+$').hasMatch(repo);

  /// 拉取最新 Release；仓库尚未发布任何 Release（404）时返回 null。
  Future<AppRelease?> fetchLatest() async {
    if (!isConfigured) {
      throw const UpdateException('未配置更新仓库（编译时传入 --dart-define=GITHUB_REPO=用户名/仓库名）');
    }
    final base = baseUrl.replaceAll(RegExp(r'/+$'), '');
    final uri = Uri.parse('$base/repos/$repo/releases/latest');
    http.Response resp;
    try {
      resp = await _client.get(uri, headers: const {
        'Accept': 'application/vnd.github+json',
        'User-Agent': 'XMediaDownloader',
      }).timeout(timeout);
    } on TimeoutException {
      throw const UpdateException('检查更新超时，请稍后重试');
    } catch (e) {
      throw UpdateException('无法连接更新服务：$e');
    }
    if (resp.statusCode == 404) return null;
    if (resp.statusCode == 403 || resp.statusCode == 429) {
      throw UpdateException('更新服务限流（HTTP ${resp.statusCode}），请稍后再试', statusCode: resp.statusCode);
    }
    if (resp.statusCode != 200) {
      throw UpdateException('更新服务返回异常（HTTP ${resp.statusCode}）', statusCode: resp.statusCode);
    }
    try {
      final data = jsonDecode(utf8.decode(resp.bodyBytes));
      if (data is! Map<String, dynamic>) throw const FormatException('unexpected root');
      final release = AppRelease.fromJson(data);
      if (release.tagName.isEmpty) throw const FormatException('missing tag_name');
      return release;
    } catch (_) {
      throw const UpdateException('更新信息格式异常');
    }
  }

  bool isNewer(AppRelease release) => compareVersions(release.version, currentVersion) > 0;

  void close() => _client.close();
}
