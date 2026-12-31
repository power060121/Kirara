import 'dart:async';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

import 'models.dart';

class DownloadException implements Exception {
  final String message;
  const DownloadException(this.message);
  @override
  String toString() => message;
}

/// 流式下载管理器：
/// - 直接流式写入 `*.part` 临时文件，完成后原子重命名，避免半成品污染目录
/// - 校验 0 字节 / HTML 错误页 / 内容长度不足，杜绝「能解析但下载 0 字节」
/// - 支持并发数、取消、重试以及 host 重写（供本地 Mock CDN 集成测试使用）
class DownloadManager {
  final http.Client _client;
  final Map<String, String> hostRewrites;
  final int maxRetries;

  DownloadManager({
    http.Client? client,
    this.hostRewrites = const {},
    this.maxRetries = 2,
  }) : _client = client ?? http.Client();

  void close() => _client.close();

  Uri _resolve(Uri uri) {
    final mapped = hostRewrites[uri.host.toLowerCase()];
    if (mapped == null) return uri;
    final target = Uri.parse(mapped);
    return uri.replace(host: target.host, port: target.port, scheme: target.scheme);
  }

  /// 并发下载全部任务；返回与输入顺序一致的任务快照列表。
  Future<List<DownloadTask>> downloadAll(
    List<DownloadJob> jobs, {
    int concurrency = 2,
    void Function(DownloadTask task)? onUpdate,
    bool Function()? shouldCancel,
  }) async {
    final tasks = jobs.map((j) => DownloadTask(j)).toList();
    if (tasks.isEmpty) return tasks;

    final queue = List<int>.generate(tasks.length, (i) => i);
    final workers = <Future<void>>[];
    final workerCount = concurrency.clamp(1, 6);

    for (var i = 0; i < workerCount; i++) {
      workers.add(Future<void>(() async {
        while (queue.isNotEmpty) {
          if (shouldCancel?.call() ?? false) {
            for (final t in tasks) {
              if (t.status == DownloadStatus.queued) {
                t.status = DownloadStatus.canceled;
                onUpdate?.call(t);
              }
            }
            return;
          }
          final idx = queue.removeAt(0);
          final task = tasks[idx];
          await _runTask(task, onUpdate, shouldCancel);
        }
      }));
    }
    await Future.wait(workers);
    return tasks;
  }

  Future<void> _runTask(
    DownloadTask task,
    void Function(DownloadTask)? onUpdate,
    bool Function()? shouldCancel,
  ) async {
    final job = task.job;
    final file = File(job.targetPath);
    final part = File('${job.targetPath}.part');
    task.status = DownloadStatus.downloading;
    onUpdate?.call(task);

    try {
      await file.parent.create(recursive: true);
      if (part.existsSync()) await part.delete();

      Exception? lastError;
      for (var attempt = 0; attempt <= maxRetries; attempt++) {
        if (shouldCancel?.call() ?? false) {
          task.status = DownloadStatus.canceled;
          onUpdate?.call(task);
          return;
        }
        try {
          await _downloadOnce(job, part, task, onUpdate, shouldCancel);
          if (part.existsSync()) {
            if (file.existsSync()) await file.delete();
            await part.rename(job.targetPath);
          }
          task.status = DownloadStatus.done;
          onUpdate?.call(task);
          return;
        } on DownloadException catch (e) {
          if (e.message == 'CANCELED') {
            if (part.existsSync()) await part.delete();
            task.status = DownloadStatus.canceled;
            onUpdate?.call(task);
            return;
          }
          lastError = e;
          // 4xx 通常不可重试
          if (e.toString().contains('HTTP 4')) break;
          if (part.existsSync()) await part.delete();
          task.received = 0;
          task.total = null;
          onUpdate?.call(task);
        }
      }
      if (part.existsSync()) await part.delete();
      if (shouldCancel?.call() ?? false) {
        task.status = DownloadStatus.canceled;
        onUpdate?.call(task);
        return;
      }
      task.status = DownloadStatus.failed;
      task.error = lastError?.toString() ?? '未知下载错误';
      onUpdate?.call(task);
    } catch (e) {
      if (part.existsSync()) await part.delete();
      task.status = DownloadStatus.failed;
      task.error = e.toString();
      onUpdate?.call(task);
    }
  }

  Future<void> _downloadOnce(
    DownloadJob job,
    File part,
    DownloadTask task,
    void Function(DownloadTask)? onUpdate,
    bool Function()? shouldCancel,
  ) async {
    final uri = _resolve(Uri.parse(job.asset.url));
    final request = http.Request('GET', uri);
    request.headers.addAll({
      'User-Agent': 'Mozilla/5.0 (compatible; XMediaDownloader/1.0)',
      'Accept': '*/*',
    });

    final response = await _client.send(request).timeout(const Duration(seconds: 90));
    if (response.statusCode != 200) {
      throw DownloadException('HTTP ${response.statusCode} ${response.reasonPhrase}');
    }

    final contentType = response.headers['content-type']?.toLowerCase() ?? '';
    final expected = int.tryParse(response.headers['content-length'] ?? '');
    task.total = expected;
    task.received = 0;

    final sink = part.openWrite();
    var closed = false;
    try {
      await for (final chunk in response.stream) {
        if (shouldCancel?.call() ?? false) {
          await sink.close();
          closed = true;
          throw DownloadException('CANCELED');
        }
        sink.add(chunk);
        task.received += chunk.length;
        onUpdate?.call(task);
      }
      await sink.close();
      closed = true;
    } finally {
      if (!closed) await sink.close().catchError((_) {});
    }

    final size = part.existsSync() ? part.statSync().size : 0;
    if (size == 0) {
      throw DownloadException('下载结果为空（0 字节）：${job.asset.url}');
    }
    if (contentType.contains('text/html') || contentType.contains('application/json')) {
      throw DownloadException('收到错误页面而非媒体文件（Content-Type: $contentType）');
    }
    if (expected != null && expected > 0 && size < expected) {
      throw DownloadException('文件不完整：期望 $expected 字节，实际 $size 字节');
    }
    // 扩展名是图片/视频但内容明显是文本，兜底拦截
    if (size < 64 && (job.asset.extension == 'mp4')) {
      throw DownloadException('视频文件异常过小（$size 字节）');
    }
  }
}

/// 根据推文与目录生成一批 DownloadJob。
List<DownloadJob> buildJobs(
  ParsedTweet tweet,
  String outputDirectory, {
  bool subfolderPerTweet = false,
}) {
  final dir = subfolderPerTweet
      ? p.join(outputDirectory, 'tweet_${tweet.id}')
      : outputDirectory;
  return [
    for (var i = 0; i < tweet.media.length; i++)
      DownloadJob(
        tweetId: tweet.id,
        index: i + 1,
        asset: tweet.media[i],
        targetPath: p.join(dir, tweet.media[i].fileName(tweet.id, i + 1)),
      ),
  ];
}
