import 'dart:async';

import 'package:flutter/foundation.dart';

import '../core/models.dart';

/// 下载任务看板：独立于首页输入状态的实时进度模型。
///
/// 首页的「清空」只清空输入框与解析预览，不会动这里；因此下载过程中清空输入后，
/// 仍能从首页进度区或「下载任务」页看到实时进度、取消下载、查看失败原因。
class DownloadTaskBoard extends ChangeNotifier {
  DownloadTaskBoard({this.throttle = const Duration(milliseconds: 80)});

  /// 进度刷新节流间隔：高频回调在间隔内合并通知，避免整页高频重建。
  final Duration throttle;

  final List<DownloadTask> _tasks = <DownloadTask>[];
  final Map<String, int> _indexByPath = <String, int>{};
  bool _downloading = false;
  bool _cancelRequested = false;
  String _phase = '';
  String _summary = '';
  DateTime _lastNotify = DateTime.fromMillisecondsSinceEpoch(0);
  Timer? _pendingNotify;
  bool _disposed = false;

  /// 当前任务快照（按加入顺序）。
  List<DownloadTask> get tasks => List.unmodifiable(_tasks);

  bool get hasTasks => _tasks.isNotEmpty;

  /// 是否有下载/保存流程正在执行。
  bool get isDownloading => _downloading;

  /// 用户是否已点过「取消下载」。
  bool get cancelRequested => _cancelRequested;

  /// 下载之外的阶段提示（例如 Android 端「正在保存到…」）。
  String get phase => _phase;

  /// 流程结束后的总结文案（成功/失败/保存位置等）。
  String get summary => _summary;

  int get total => _tasks.length;

  int get doneCount => _count(DownloadStatus.done);

  int get failedCount => _count(DownloadStatus.failed);

  int get canceledCount => _count(DownloadStatus.canceled);

  int get activeCount => _count(DownloadStatus.queued) + _count(DownloadStatus.downloading);

  /// 已进入终态（完成/失败/取消）的任务数。
  int get finishedCount => total - activeCount;

  /// 应用栏角标：下载中显示未完成任务数，空闲时显示任务总数。
  int get badgeCount => _downloading ? activeCount : total;

  int _count(DownloadStatus status) => _tasks.where((t) => t.status == status).length;

  /// 总进度（0..1）。有正在下载但大小未知的任务、或没有可参考的大小时返回 null（显示不定进度）。
  double? get progress {
    if (_tasks.isEmpty) return 0;
    var received = 0;
    var known = 0;
    var unknown = false;
    for (final t in _tasks) {
      switch (t.status) {
        case DownloadStatus.done:
          received += t.received;
          known += (t.total != null && t.total! > 0) ? t.total! : t.received;
        case DownloadStatus.failed:
        case DownloadStatus.canceled:
          // 失败/取消的任务不参与总进度，由计数单独呈现
          break;
        case DownloadStatus.queued:
          if (t.total != null && t.total! > 0) known += t.total!;
        case DownloadStatus.downloading:
          received += t.received;
          if (t.total != null && t.total! > 0) {
            known += t.total!;
          } else {
            unknown = true;
          }
      }
    }
    if (unknown || known == 0) return null;
    return (received / known).clamp(0.0, 1.0);
  }

  /// 开始一批新任务：列表替换为排队中的任务，并进入下载中状态。
  void begin(List<DownloadJob> jobs) {
    _pendingNotify?.cancel();
    _pendingNotify = null;
    _tasks
      ..clear()
      ..addAll(jobs.map((j) => DownloadTask(j)));
    _reindex();
    _downloading = true;
    _cancelRequested = false;
    _phase = '';
    _summary = '';
    _lastNotify = DateTime.fromMillisecondsSinceEpoch(0);
    _notify(force: true);
  }

  /// 下载管理器回调：用最新的任务对象替换看板中的同路径任务。
  void update(DownloadTask task) {
    final idx = _indexByPath[task.job.targetPath];
    if (idx == null || idx < 0 || idx >= _tasks.length) return;
    _tasks[idx] = task;
    final terminal = task.status == DownloadStatus.done ||
        task.status == DownloadStatus.failed ||
        task.status == DownloadStatus.canceled;
    _notify(force: terminal);
  }

  /// 更新阶段提示（如 Android 导出暂存文件到用户目录）。
  void setPhase(String value) {
    if (_phase == value) return;
    _phase = value;
    _notify(force: true);
  }

  /// 请求取消当前下载（由下载管理器在下一个检查点生效）。
  void requestCancel() {
    if (!_downloading || _cancelRequested) return;
    _cancelRequested = true;
    _notify(force: true);
  }

  /// 下载与导出全部结束：用最终快照替换列表并记录总结。
  void finish(List<DownloadTask> results, {required String summary}) {
    _pendingNotify?.cancel();
    _pendingNotify = null;
    _tasks
      ..clear()
      ..addAll(results);
    _reindex();
    _downloading = false;
    _phase = '';
    _summary = summary;
    _lastNotify = DateTime.fromMillisecondsSinceEpoch(0);
    _notify(force: true);
  }

  /// 清空任务列表。下载进行中时拒绝清空（返回 false），避免进度「凭空消失」。
  bool clearIfIdle() {
    if (_downloading) return false;
    if (_tasks.isEmpty && _summary.isEmpty) return true;
    _pendingNotify?.cancel();
    _pendingNotify = null;
    _tasks.clear();
    _indexByPath.clear();
    _summary = '';
    _phase = '';
    _notify(force: true);
    return true;
  }

  void _reindex() {
    _indexByPath
      ..clear()
      ..addEntries([
        for (var i = 0; i < _tasks.length; i++) MapEntry(_tasks[i].job.targetPath, i),
      ]);
  }

  void _notify({bool force = false}) {
    if (_disposed) return;
    if (force) {
      _pendingNotify?.cancel();
      _pendingNotify = null;
      _lastNotify = DateTime.now();
      notifyListeners();
      return;
    }
    final elapsed = DateTime.now().difference(_lastNotify).inMilliseconds;
    final window = throttle.inMilliseconds;
    if (elapsed >= window) {
      _lastNotify = DateTime.now();
      notifyListeners();
      return;
    }
    // 节流窗口内只安排一次尾部通知，保证最后一个进度不会丢
    _pendingNotify ??= Timer(Duration(milliseconds: window - elapsed), () {
      _pendingNotify = null;
      if (_disposed) return;
      _lastNotify = DateTime.now();
      notifyListeners();
    });
  }

  @override
  void dispose() {
    _disposed = true;
    _pendingNotify?.cancel();
    _pendingNotify = null;
    super.dispose();
  }
}
