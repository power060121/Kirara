import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../core/app_config.dart';
import '../core/download_history.dart';
import '../core/download_manager.dart';
import '../core/fxtwitter_client.dart';
import '../core/models.dart';
import '../core/update_checker.dart';
import '../core/update_installer.dart';
import '../core/url_parser.dart';
import '../services/platform_storage.dart';
import '../services/platform_system.dart';
import 'history_page.dart';
import 'update_dialog.dart';

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  final _controller = TextEditingController();
  final _api = FxTwitterClient();
  final _downloader = DownloadManager();

  String _outputDir = '';
  String? _treeUri; // Android：用户经系统选择器授权的 SAF 目录树；null 表示默认 MediaStore 下载目录
  bool _parsing = false;
  bool _downloading = false;
  bool _cancelRequested = false;
  String _message = '粘贴一条或多条公开推文链接，点击「解析媒体」；随后一键下载原图与最高码率视频。';
  final List<ParsedTweet> _tweets = [];
  final List<DownloadTask> _tasks = [];
  int _recognizedCount = 0;
  int _mergedDuplicateCount = 0;
  DateTime _lastUiUpdate = DateTime.fromMillisecondsSinceEpoch(0);

  // 解析预览勾选状态：key 为 "<tweetId>#<mediaIndex>"
  final Set<String> _selected = {};
  final Set<String> _seenTweetIds = {};
  // 下载历史
  final HistoryStore _historyStore = const HistoryStore();
  List<HistoryEntry> _history = const [];

  String _mediaKey(String tweetId, int index) => '$tweetId#$index';

  int get _totalMediaCount => _tweets.fold<int>(0, (sum, t) => sum + t.media.length);

  int get _selectedCount {
    var n = 0;
    for (final t in _tweets) {
      for (var i = 0; i < t.media.length; i++) {
        if (_selected.contains(_mediaKey(t.id, i))) n++;
      }
    }
    return n;
  }

  late final UpdateChecker? _updater = AppConfig.hasUpdateRepo
      ? UpdateChecker(
          repo: AppConfig.githubRepo,
          baseUrl: AppConfig.updateApiBase,
          currentVersion: AppConfig.appVersion,
        )
      : null;
  bool _checkingUpdate = false;
  AppRelease? _pendingUpdate;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_onTextChanged);
    _initSaveLocation();
    _loadHistory();
    // 启动后静默检查更新：有新版本才在页面顶部显示提示条，失败不打扰用户
    WidgetsBinding.instance.addPostFrameCallback((_) => _checkForUpdates(silent: true));
  }

  Future<void> _loadHistory() async {
    final list = await _historyStore.load();
    if (!mounted) return;
    setState(() => _history = list);
  }

  Future<void> _openHistory() async {
    final url = await Navigator.of(context).push<String>(
      MaterialPageRoute(builder: (_) => HistoryPage(store: _historyStore)),
    );
    if (!mounted) return;
    await _loadHistory();
    if (url != null && url.isNotEmpty && mounted) {
      // 从历史「再次解析」：回填链接并直接解析
      _controller.text = url;
      _controller.selection = TextSelection.collapsed(offset: url.length);
      _parse();
    }
  }

  // ---------------------------------------------------------------------------
  // 应用内更新（GitHub Releases）
  // ---------------------------------------------------------------------------

  void _showSnack(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _checkForUpdates({bool silent = false}) async {
    final updater = _updater;
    if (updater == null) {
      if (!silent) {
        _showSnack('未配置更新仓库：编译时传入 --dart-define=GITHUB_REPO=用户名/仓库名 后即可检查更新');
      }
      return;
    }
    if (_checkingUpdate) return;
    setState(() => _checkingUpdate = true);
    try {
      final release = await updater.fetchLatest();
      if (!mounted) return;
      if (release == null) {
        if (!silent) _showSnack('仓库尚未发布任何版本');
      } else if (updater.isNewer(release)) {
        setState(() => _pendingUpdate = release);
        if (!silent) await _openUpdateDialog(release);
      } else if (!silent) {
        _showSnack('当前已是最新版本 v${AppConfig.appVersion}');
      }
    } on UpdateException catch (e) {
      if (!silent) _showSnack('检查更新失败：${e.message}');
    } catch (e) {
      if (!silent) _showSnack('检查更新失败：$e');
    } finally {
      if (mounted) setState(() => _checkingUpdate = false);
    }
  }

  Future<void> _openUpdateDialog(AppRelease release) async {
    final isNewer = _updater?.isNewer(release) ?? false;
    await showDialog<void>(
      context: context,
      builder: (_) => UpdateDialog(
        release: release,
        currentVersion: AppConfig.appVersion,
        isNewer: isNewer,
        releasesPageUrl: AppConfig.releasesPageUrl,
        androidInstaller: Platform.isAndroid && isNewer
            ? (onProgress) => _downloadAndInstallAndroidUpdate(release, onProgress)
            : null,
      ),
    );
  }

  /// 下载最新 APK 并调起系统安装器；返回 null 表示成功，否则返回给用户看的错误文案。
  Future<String?> _downloadAndInstallAndroidUpdate(
    AppRelease release,
    void Function(double?) onProgress,
  ) async {
    final asset = release.assetFor(android: true);
    if (asset == null) {
      return '该版本未上传 Android 安装包（APK），请点「打开发布页」手动下载';
    }
    try {
      final tmp = await getTemporaryDirectory();
      final dest = p.join(tmp.path, 'update', 'xmedia-${release.version}.apk');
      final file = await downloadUpdateFile(
        url: asset.downloadUrl,
        destPath: dest,
        onProgress: onProgress,
      );
      try {
        await PlatformSystem.installApk(file.path);
      } on PlatformException catch (e) {
        if (e.code == 'need_permission') {
          return e.message ?? '请在系统设置中允许「安装未知应用」后重试';
        }
        return '无法调起安装器：${e.message ?? e.code}';
      }
      return null;
    } catch (e) {
      return '下载更新失败：$e';
    }
  }

  Future<void> _initSaveLocation() async {
    // Android 优先恢复上次授权的目录，否则用默认「下载/XMediaDownloader」
    final saved = await PlatformStorage.loadTreeSelection();
    final loc = saved ?? await PlatformStorage.defaultSaveLocation();
    if (!mounted) return;
    setState(() {
      _outputDir = loc.displayPath;
      _treeUri = loc.treeUri;
    });
  }

  /// 输入变化时实时统计能识别出的链接条数（支持黏连粘贴）。
  void _onTextChanged() {
    final all = TweetUrlParser.extractAllWithDuplicates([_controller.text]);
    final unique = all.toSet();
    final merged = all.length - unique.length;
    if ((unique.length != _recognizedCount || merged != _mergedDuplicateCount) && mounted) {
      setState(() {
        _recognizedCount = unique.length;
        _mergedDuplicateCount = merged;
      });
    }
  }

  @override
  void dispose() {
    _controller.removeListener(_onTextChanged);
    _controller.dispose();
    _api.close();
    _downloader.close();
    _updater?.close();
    super.dispose();
  }

  void _onTaskUpdate(DownloadTask task) {
    final now = DateTime.now();
    final important = task.status == DownloadStatus.done ||
        task.status == DownloadStatus.failed ||
        task.status == DownloadStatus.canceled;
    if (!important && now.difference(_lastUiUpdate).inMilliseconds < 80) return;
    _lastUiUpdate = now;
    if (mounted) {
      setState(() {
        final idx = _tasks.indexWhere((t) => t.job.targetPath == task.job.targetPath);
        if (idx >= 0) _tasks[idx] = task;
      });
    }
  }

  /// 同时解析的推文条数。每条推文内部还会并行请求 3 个解析源，因此总量不宜过大。
  static const int _parseConcurrency = 4;

  Future<void> _parse() async {
    final ids = TweetUrlParser.extractAll([_controller.text]);
    if (ids.isEmpty) {
      setState(() => _message = '未识别到有效推文链接，请检查是否包含 x.com/<用户>/status/<数字ID>。');
      return;
    }
    setState(() {
      _parsing = true;
      _tweets.clear();
      _tasks.clear();
      _selected.clear();
      _seenTweetIds.clear();
      _message = '正在解析 ${ids.length} 条推文（多条并发解析）...';
    });

    final stopwatch = Stopwatch()..start();
    final results = List<ParsedTweet?>.filled(ids.length, null);
    final errors = <String>[];
    var next = 0;
    var finished = 0;

    Future<void> worker() async {
      while (true) {
        final i = next++;
        if (i >= ids.length) return;
        try {
          results[i] = await _api.fetch(ids[i]);
        } catch (e) {
          errors.add('${ids[i]}（${_briefError(e)}）');
        }
        finished++;
        if (mounted) {
          setState(() {
            // 完成一条就按输入顺序展示一条，不必等全部解析结束
            _tweets
              ..clear()
              ..addAll(results.whereType<ParsedTweet>());
            // 新出现的推文默认勾选全部媒体
            for (final t in _tweets) {
              if (_seenTweetIds.add(t.id)) {
                for (var k = 0; k < t.media.length; k++) {
                  _selected.add(_mediaKey(t.id, k));
                }
              }
            }
            _message = '正在解析 $finished/${ids.length} 条...';
          });
        }
      }
    }

    final workers = ids.length < _parseConcurrency ? ids.length : _parseConcurrency;
    await Future.wait(List.generate(workers, (_) => worker()));
    if (!mounted) return;
    stopwatch.stop();
    final seconds = (stopwatch.elapsedMilliseconds / 1000).toStringAsFixed(1);
    setState(() {
      _parsing = false;
      _tweets
        ..clear()
        ..addAll(results.whereType<ParsedTweet>());
      final totalMedia = _tweets.fold<int>(0, (sum, t) => sum + t.media.length);
      _message = '解析完成：${_tweets.length} 条推文、$totalMedia 个媒体文件，耗时 $seconds 秒'
          '${errors.isEmpty ? '' : '；失败 ${errors.length} 条：${errors.join('；')}'}';
    });
  }

  /// 把异常压成一行短说明，便于在状态栏里逐条列出失败原因。
  String _briefError(Object e) {
    final raw = e is FxTwitterException ? '异常 [${e.code}] ${e.message}' : e.toString();
    final text = raw.replaceAll(RegExp(r'\s+'), ' ');
    return text.length > 56 ? '${text.substring(0, 56)}…' : text;
  }

  Future<void> _chooseDirectory() async {
    final picked = await PlatformStorage.pickDirectory();
    if (picked == null) return;
    await PlatformStorage.persistTreeSelection(picked);
    if (!mounted) return;
    setState(() {
      _outputDir = picked.displayPath;
      _treeUri = picked.treeUri;
      _message = '保存目录已切换为：${picked.displayPath}';
    });
  }

  Future<void> _downloadSelected() async {
    if (_tweets.isEmpty) {
      setState(() => _message = '请先解析至少一条推文。');
      return;
    }
    // 只收集用户勾选的媒体，生成对应的精简推文对象
    final selectedTweets = <ParsedTweet>[];
    for (final t in _tweets) {
      final media = <MediaAsset>[];
      for (var i = 0; i < t.media.length; i++) {
        if (_selected.contains(_mediaKey(t.id, i))) media.add(t.media[i]);
      }
      if (media.isNotEmpty) {
        selectedTweets.add(ParsedTweet(
          id: t.id,
          url: t.url,
          authorHandle: t.authorHandle,
          authorName: t.authorName,
          text: t.text,
          media: media,
        ));
      }
    }
    if (selectedTweets.isEmpty) {
      setState(() => _message = '还没有勾选任何媒体，点击预览图右上角即可勾选。');
      return;
    }
    if (_outputDir.trim().isEmpty) {
      setState(() => _message = '请先设置保存目录。');
      return;
    }

    // Android 分区存储：先下载到 App 专属暂存目录（免权限），完成后导出到目标目录
    final isAndroid = Platform.isAndroid;
    final String stagingDir;
    if (isAndroid) {
      stagingDir = await PlatformStorage.androidStagingDirectory();
    } else {
      stagingDir = _outputDir.trim();
    }

    final jobs = <DownloadJob>[];
    for (final tweet in selectedTweets) {
      jobs.addAll(buildJobs(tweet, stagingDir));
    }
    setState(() {
      _downloading = true;
      _cancelRequested = false;
      _tasks
        ..clear()
        ..addAll(jobs.map((j) => DownloadTask(j)));
      _message = '开始下载 ${jobs.length} 个媒体文件...';
    });

    final tasks = await _downloader.downloadAll(
      jobs,
      concurrency: 2,
      onUpdate: _onTaskUpdate,
      shouldCancel: () => _cancelRequested,
    );
    if (!mounted) return;

    // Android：把下载完成的暂存文件导出到用户目录（MediaStore 或所选 SAF 文件夹）
    final exportErrors = <String>[];
    final exportFailedNames = <String>{};
    if (isAndroid) {
      final doneTasks = tasks.where((t) => t.status == DownloadStatus.done).toList();
      final target = SaveLocation(displayPath: _outputDir, treeUri: _treeUri);
      for (var i = 0; i < doneTasks.length; i++) {
        final t = doneTasks[i];
        if (mounted) {
          setState(() => _message = '正在保存到 $_outputDir（${i + 1}/${doneTasks.length}）...');
        }
        final name = p.basename(t.job.targetPath);
        try {
          await PlatformStorage.exportOnAndroid(
            sourcePath: t.job.targetPath,
            fileName: name,
            target: target,
          );
          // 导出成功后清理暂存文件，避免占用双倍空间
          try {
            final f = File(t.job.targetPath);
            if (f.existsSync()) f.deleteSync();
          } catch (_) {}
        } catch (e) {
          exportErrors.add('$name：${_briefError(e)}');
          exportFailedNames.add(name);
        }
      }
    }

    // 写入下载历史：按推文归组，记录真正落盘成功的文件
    final doneTasks = tasks.where((t) => t.status == DownloadStatus.done).toList();
    final byTweet = <String, List<DownloadTask>>{};
    for (final t in doneTasks) {
      byTweet.putIfAbsent(t.job.tweetId, () => []).add(t);
    }
    var history = _history;
    for (final entry in byTweet.entries) {
      final files = entry.value
          .map((t) => p.basename(t.job.targetPath))
          .where((name) => !exportFailedNames.contains(name))
          .toList();
      if (files.isEmpty) continue;
      final meta = _tweets.where((t) => t.id == entry.key).firstOrNull;
      if (meta == null) continue;
      final rec = HistoryEntry(
        tweetId: meta.id,
        tweetUrl: 'https://x.com/${meta.authorHandle}/status/${meta.id}',
        authorHandle: meta.authorHandle,
        text: meta.text,
        savedAt: DateTime.now(),
        directory: _outputDir,
        files: files,
      );
      history = [
        rec,
        ...history.where((e) => e.tweetId != rec.tweetId),
      ].take(HistoryStore.maxEntries).toList();
    }
    await _historyStore.save(history);

    if (!mounted) return;
    final done = tasks.where((t) => t.status == DownloadStatus.done).length;
    final failed = tasks.where((t) => t.status == DownloadStatus.failed).length;
    setState(() {
      _downloading = false;
      _history = history;
      _tasks
        ..clear()
        ..addAll(tasks);
      if (isAndroid) {
        final saved = done - exportErrors.length;
        _message = '完成：下载成功 $done / ${tasks.length}，已保存 $saved 个到 $_outputDir'
            '${exportErrors.isEmpty ? '' : '；保存失败 ${exportErrors.length} 个：${exportErrors.join('；')}'}';
      } else {
        _message = '下载结束：成功 $done / ${tasks.length}，失败 $failed。保存目录：$_outputDir';
      }
    });
  }

  String _formatBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / 1024 / 1024).toStringAsFixed(2)} MB';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: const Text('XMedia Downloader'),
        centerTitle: false,
        actions: [
          IconButton(
            tooltip: '下载历史',
            onPressed: _openHistory,
            icon: const Icon(Icons.history),
          ),
          IconButton(
            tooltip: '检查更新',
            onPressed: _checkingUpdate ? null : () => _checkForUpdates(),
            icon: _checkingUpdate
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.system_update_alt),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Chip(
              label: Text(
                '${Platform.isIOS ? 'iOS' : (Platform.isAndroid ? 'Android' : 'Windows')} · v${AppConfig.appVersion}',
              ),
              visualDensity: VisualDensity.compact,
            ),
          ),
        ],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1040),
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (_pendingUpdate != null) ...[
                  _buildUpdateBanner(_pendingUpdate!, theme),
                  const SizedBox(height: 14),
                ],
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('1. 粘贴推文链接', style: theme.textTheme.titleMedium),
                        const SizedBox(height: 8),
                        TextField(
                          controller: _controller,
                          maxLines: 5,
                          minLines: 3,
                          keyboardType: TextInputType.url,
                          decoration: const InputDecoration(
                            hintText: '一行一条，也支持多条链接连续粘贴（无需换行），会按顺序自动识别',
                            border: OutlineInputBorder(),
                            isDense: true,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Row(
                          children: [
                            Icon(
                              _recognizedCount > 0 ? Icons.link : Icons.link_off,
                              size: 16,
                              color: _recognizedCount > 0
                                  ? theme.colorScheme.primary
                                  : theme.colorScheme.outline,
                            ),
                            const SizedBox(width: 6),
                            Text(
                              _recognizedCount > 0
                                  ? '已识别 $_recognizedCount 条推文'
                                      '${_mergedDuplicateCount > 0 ? '（另有 $_mergedDuplicateCount 条重复链接已合并）' : ''}'
                                  : '暂未识别到链接（粘贴 x.com/.../status/数字ID 即可）',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: _recognizedCount > 0
                                    ? theme.colorScheme.primary
                                    : theme.colorScheme.outline,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 10,
                          runSpacing: 8,
                          children: [
                            FilledButton.icon(
                              onPressed: _parsing ? null : _parse,
                              icon: const Icon(Icons.search),
                              label: Text(_parsing ? '解析中...' : '解析媒体'),
                            ),
                            OutlinedButton.icon(
                              onPressed: () async {
                                final data = await Clipboard.getData(Clipboard.kTextPlain);
                                final text = data?.text?.trim() ?? '';
                                if (text.isNotEmpty) {
                                  final existing = _controller.text.trim();
                                  _controller.text = existing.isEmpty ? text : '$existing\n$text';
                                  _controller.selection = TextSelection.collapsed(
                                    offset: _controller.text.length,
                                  );
                                }
                              },
                              icon: const Icon(Icons.content_paste),
                              label: const Text('从剪贴板粘贴'),
                            ),
                            TextButton.icon(
                              onPressed: () => setState(() {
                                _controller.clear();
                                _tweets.clear();
                                _tasks.clear();
                                _selected.clear();
                                _seenTweetIds.clear();
                              }),
                              icon: const Icon(Icons.clear),
                              label: const Text('清空'),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('2. 保存目录', style: theme.textTheme.titleMedium),
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                _outputDir.isEmpty ? '正在获取默认目录...' : _outputDir,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.bodySmall,
                              ),
                            ),
                            const SizedBox(width: 8),
                            if (!(Platform.isIOS))
                              OutlinedButton.icon(
                                onPressed: _chooseDirectory,
                                icon: const Icon(Icons.folder_open),
                                label: const Text('选择'),
                              ),
                          ],
                        ),
                        if (Platform.isIOS)
                          Padding(
                            padding: const EdgeInsets.only(top: 8),
                            child: Text(
                              'iOS 沙盒限制：文件保存在 App 文档目录，可通过系统「文件」App 导出。',
                              style: theme.textTheme.bodySmall,
                            ),
                          ),
                        if (Platform.isAndroid)
                          Padding(
                            padding: const EdgeInsets.only(top: 8),
                            child: Text(
                              _treeUri == null
                                  ? '默认保存到系统「下载/XMediaDownloader」；点「选择」可改为任意文件夹（下载完成后自动写入，无需额外权限）。'
                                  : '已授权文件夹，下载完成后自动写入该目录；点「选择」可重新指定。',
                              style: theme.textTheme.bodySmall,
                            ),
                          ),
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            FilledButton.icon(
                              onPressed: (_downloading || _selectedCount == 0) ? null : _downloadSelected,
                              icon: const Icon(Icons.download),
                              label: Text(_downloading ? '下载中...' : '下载选中（$_selectedCount）'),
                            ),
                            const SizedBox(width: 10),
                            if (_downloading)
                              OutlinedButton.icon(
                                onPressed: () => setState(() => _cancelRequested = true),
                                icon: const Icon(Icons.cancel),
                                label: const Text('取消'),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.5),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(_message, style: theme.textTheme.bodyMedium),
                ),
                const SizedBox(height: 14),
                if (_tasks.isNotEmpty) ...[
                  Text('下载进度', style: theme.textTheme.titleMedium),
                  const SizedBox(height: 8),
                  Card(
                    child: Column(
                      children: _tasks.map((t) => _buildTaskTile(t, theme)).toList(),
                    ),
                  ),
                  const SizedBox(height: 14),
                ],
                if (_tweets.isNotEmpty) ...[
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          '解析预览（${_tweets.length} 条推文 · 已选 $_selectedCount/$_totalMediaCount）',
                          style: theme.textTheme.titleMedium,
                        ),
                      ),
                      TextButton.icon(
                        onPressed: _totalMediaCount == 0
                            ? null
                            : () => setState(() {
                                  if (_selectedCount == _totalMediaCount) {
                                    _selected.clear();
                                  } else {
                                    for (final t in _tweets) {
                                      for (var i = 0; i < t.media.length; i++) {
                                        _selected.add(_mediaKey(t.id, i));
                                      }
                                    }
                                  }
                                }),
                        icon: Icon(
                          _totalMediaCount > 0 && _selectedCount == _totalMediaCount
                              ? Icons.deselect
                              : Icons.select_all,
                          size: 18,
                        ),
                        label: Text(_totalMediaCount > 0 && _selectedCount == _totalMediaCount ? '取消全选' : '全选'),
                      ),
                    ],
                  ),
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Text(
                      '点击缩略图勾选或取消，只会下载选中的媒体文件。',
                      style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.outline),
                    ),
                  ),
                  ..._tweets.map((t) => _buildTweetCard(t, theme)),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildUpdateBanner(AppRelease release, ThemeData theme) {
    final onColor = theme.colorScheme.onPrimaryContainer;
    return Material(
      color: theme.colorScheme.primaryContainer,
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        child: Row(
          children: [
            Icon(Icons.new_releases, color: onColor),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                '发现新版本 v${release.version}（当前 v${AppConfig.appVersion}）',
                style: theme.textTheme.bodyMedium?.copyWith(color: onColor),
              ),
            ),
            TextButton(
              onPressed: () => _openUpdateDialog(release),
              child: const Text('查看更新'),
            ),
            IconButton(
              tooltip: '忽略',
              onPressed: () => setState(() => _pendingUpdate = null),
              icon: Icon(Icons.close, color: onColor),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTaskTile(DownloadTask task, ThemeData theme) {
    final title = p.basename(task.job.targetPath);
    final subtitle = switch (task.status) {
      DownloadStatus.queued => '排队中',
      DownloadStatus.downloading => '${_formatBytes(task.received)} / ${task.total == null ? '未知' : _formatBytes(task.total!)}',
      DownloadStatus.done => '已完成 · ${_formatBytes(task.received)}',
      DownloadStatus.failed => '失败 · ${task.error}',
      DownloadStatus.canceled => '已取消',
    };
    return ListTile(
      dense: true,
      title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(subtitle, maxLines: 2, overflow: TextOverflow.ellipsis),
          if (task.status == DownloadStatus.downloading || task.status == DownloadStatus.queued)
            LinearProgressIndicator(value: task.status == DownloadStatus.downloading ? task.progress : 0),
        ],
      ),
      trailing: Icon(
        switch (task.status) {
          DownloadStatus.done => Icons.check_circle,
          DownloadStatus.failed => Icons.error,
          DownloadStatus.canceled => Icons.cancel,
          DownloadStatus.downloading || DownloadStatus.queued => Icons.downloading,
        },
        color: task.status == DownloadStatus.failed
            ? theme.colorScheme.error
            : (task.status == DownloadStatus.done ? Colors.green : null),
      ),
    );
  }

  /// 预览缩略图地址：图片用 small 变体省流量，视频用发布方缩略图。
  String _previewUrl(MediaAsset m) {
    if (m.kind == MediaKind.photo) {
      return m.url
          .replaceAll('name=orig', 'name=small')
          .replaceAll('name=large', 'name=small')
          .replaceAll('name=medium', 'name=small');
    }
    return m.thumbnailUrl ?? m.url;
  }

  String _mediaBadge(MediaAsset m) {
    final kind = switch (m.kind) {
      MediaKind.photo => '图片',
      MediaKind.video => '视频',
      MediaKind.gif => '动图',
    };
    final res = (m.width != null && m.height != null) ? ' ${m.width}×${m.height}' : '';
    final dur = m.duration != null ? ' · ${m.duration!.round()}s' : '';
    final bitrate = m.variants.isNotEmpty ? ' · ${(m.variants.first.bitrate / 1000).round()}kbps' : '';
    return '$kind$res$dur$bitrate';
  }

  Widget _buildTweetCard(ParsedTweet tweet, ThemeData theme) {
    final downloaded = _history.any((e) => e.tweetId == tweet.id);
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    '@${tweet.authorHandle} · ${tweet.id}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelLarge?.copyWith(color: theme.colorScheme.primary),
                  ),
                ),
                if (downloaded)
                  Chip(
                    visualDensity: VisualDensity.compact,
                    avatar: const Icon(Icons.check_circle, size: 15),
                    label: const Text('已下载'),
                  ),
              ],
            ),
            if (tweet.authorName.isNotEmpty)
              Text(
                tweet.authorName,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.outline),
              ),
            const SizedBox(height: 6),
            Text(tweet.text, maxLines: 3, overflow: TextOverflow.ellipsis),
            const SizedBox(height: 10),
            if (tweet.media.isEmpty)
              Text('该推文没有可下载的图片或视频', style: theme.textTheme.bodySmall)
            else
              Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [
                  for (var i = 0; i < tweet.media.length; i++)
                    _buildMediaTile(tweet, i, tweet.media[i], theme),
                ],
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildMediaTile(ParsedTweet tweet, int index, MediaAsset m, ThemeData theme) {
    final key = _mediaKey(tweet.id, index);
    final selected = _selected.contains(key);
    final scheme = theme.colorScheme;
    const size = 136.0;
    return Tooltip(
      message: m.url,
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: () => setState(() {
          if (!_selected.remove(key)) _selected.add(key);
        }),
        child: Container(
          width: size,
          height: size,
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: scheme.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: selected ? scheme.primary : scheme.outlineVariant,
              width: selected ? 3 : 1,
            ),
          ),
          child: Stack(
            fit: StackFit.expand,
            children: [
              Image.network(
                _previewUrl(m),
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => Center(
                  child: Icon(
                    m.kind == MediaKind.photo ? Icons.image_outlined : Icons.movie_outlined,
                    size: 32,
                    color: scheme.outline,
                  ),
                ),
                loadingBuilder: (_, child, progress) {
                  if (progress == null) return child;
                  final total = progress.expectedTotalBytes;
                  return Center(
                    child: SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        value: total != null && total > 0
                            ? progress.cumulativeBytesLoaded / total
                            : null,
                      ),
                    ),
                  );
                },
              ),
              Positioned(
                top: 4,
                right: 4,
                child: Container(
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.35),
                    shape: BoxShape.circle,
                  ),
                  child: Icon(
                    selected ? Icons.check_circle : Icons.radio_button_unchecked,
                    size: 24,
                    color: selected ? scheme.primary : Colors.white,
                  ),
                ),
              ),
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: Container(
                  color: Colors.black.withValues(alpha: 0.55),
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                  child: Text(
                    _mediaBadge(m),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.white, fontSize: 11),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
