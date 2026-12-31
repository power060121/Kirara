import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// 一条下载历史：一次成功下载的推文及其落地文件。
class HistoryEntry {
  final String tweetId;
  final String tweetUrl;
  final String authorHandle;
  final String text;
  final DateTime savedAt;
  final String directory;
  final List<String> files;

  const HistoryEntry({
    required this.tweetId,
    required this.tweetUrl,
    required this.authorHandle,
    required this.text,
    required this.savedAt,
    required this.directory,
    required this.files,
  });

  String get timeLabel {
    String two(int v) => v.toString().padLeft(2, '0');
    final t = savedAt;
    return '${t.year}-${two(t.month)}-${two(t.day)} ${two(t.hour)}:${two(t.minute)}';
  }

  Map<String, dynamic> toJson() => {
        'tweetId': tweetId,
        'tweetUrl': tweetUrl,
        'authorHandle': authorHandle,
        'text': text,
        'savedAt': savedAt.toIso8601String(),
        'directory': directory,
        'files': files,
      };

  factory HistoryEntry.fromJson(Map<String, dynamic> json) => HistoryEntry(
        tweetId: json['tweetId']?.toString() ?? '',
        tweetUrl: json['tweetUrl']?.toString() ?? '',
        authorHandle: json['authorHandle']?.toString() ?? '',
        text: json['text']?.toString() ?? '',
        savedAt: DateTime.tryParse(json['savedAt']?.toString() ?? '') ?? DateTime.now(),
        directory: json['directory']?.toString() ?? '',
        files: (json['files'] as List? ?? const [])
            .map((e) => e.toString())
            .where((e) => e.isNotEmpty)
            .toList(),
      );
}

/// 下载历史的本地 JSON 持久化（应用支持目录下的 history.json）。
class HistoryStore {
  static const String fileName = 'history.json';
  static const int maxEntries = 300;

  /// 供单元测试注入临时目录；为空时使用应用支持目录。
  final String? baseDir;

  const HistoryStore({this.baseDir});

  Future<File> _file() async {
    final dir = baseDir ?? (await getApplicationSupportDirectory()).path;
    return File(p.join(dir, fileName));
  }

  Future<List<HistoryEntry>> load() async {
    try {
      final f = await _file();
      if (!f.existsSync()) return const [];
      final raw = jsonDecode(await f.readAsString());
      final list = raw is Map<String, dynamic> ? raw['entries'] : raw;
      if (list is! List) return const [];
      return list
          .whereType<Map>()
          .map((e) => HistoryEntry.fromJson(Map<String, dynamic>.from(e)))
          .where((e) => e.tweetId.isNotEmpty)
          .toList();
    } catch (_) {
      return const [];
    }
  }

  Future<void> save(List<HistoryEntry> entries) async {
    try {
      final f = await _file();
      f.parent.createSync(recursive: true);
      final trimmed = entries.take(maxEntries).toList();
      await f.writeAsString(
        jsonEncode({'version': 1, 'entries': trimmed.map((e) => e.toJson()).toList()}),
      );
    } catch (_) {}
  }

  /// 新增/更新一条记录（同一推文只保留最新一条），返回新列表（最新的在最前）。
  Future<List<HistoryEntry>> upsert(HistoryEntry entry) async {
    final current = await load();
    final next = <HistoryEntry>[
      entry,
      ...current.where((e) => e.tweetId != entry.tweetId),
    ].take(maxEntries).toList();
    await save(next);
    return next;
  }

  /// 删除指定推文的记录。
  Future<List<HistoryEntry>> remove(String tweetId) async {
    final current = await load();
    final next = current.where((e) => e.tweetId != tweetId).toList();
    await save(next);
    return next;
  }

  Future<void> clear() => save(const []);
}

/// 遍历条目文件名的辅助：把绝对路径列表转成文件名列表。
List<String> baseNamesOf(Iterable<String> paths) =>
    paths.map((e) => p.basename(e)).where((e) => e.isNotEmpty).toList();
