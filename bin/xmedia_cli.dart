import 'dart:convert';
import 'dart:io';

import 'package:xmedia_downloader/core/download_manager.dart';
import 'package:xmedia_downloader/core/fxtwitter_client.dart';
import 'package:xmedia_downloader/core/models.dart';
import 'package:xmedia_downloader/core/url_parser.dart';

/// Windows 最小可运行 Demo（纯 Dart，可用 `dart compile exe` 直接产出单文件 exe）。
/// 与 Flutter App 共用 lib/core 下全部解析与下载逻辑。
Future<void> main(List<String> args) async {
  final urls = <String>[];
  var outputDir = 'downloads';
  var apiBase = 'https://api.fxtwitter.com';
  var concurrency = 2;
  var dryRun = false;
  var asJson = false;
  final hostMaps = <String, String>{};

  for (var i = 0; i < args.length; i++) {
    final arg = args[i];
    switch (arg) {
      case '-u':
      case '--url':
        if (i + 1 < args.length) urls.add(args[++i]);
      case '-f':
      case '--file':
        if (i + 1 < args.length) {
          final f = File(args[++i]);
          if (f.existsSync()) {
            urls.addAll(f.readAsLinesSync());
          } else {
            stderr.writeln('找不到链接文件: ${f.path}');
            exitCode = 2;
            return;
          }
        }
      case '-d':
      case '--dir':
        if (i + 1 < args.length) outputDir = args[++i];
      case '--api-base':
        if (i + 1 < args.length) apiBase = args[++i];
      case '--host-map':
        if (i + 1 < args.length) {
          final pair = args[++i];
          final idx = pair.indexOf('=');
          if (idx > 0) hostMaps[pair.substring(0, idx).toLowerCase()] = pair.substring(idx + 1);
        }
      case '-c':
      case '--concurrency':
        if (i + 1 < args.length) concurrency = int.tryParse(args[++i]) ?? 2;
      case '--dry-run':
        dryRun = true;
      case '--json':
        asJson = true;
      case '-h':
      case '--help':
        _printHelp();
        return;
      default:
        if (!arg.startsWith('-')) urls.add(arg);
    }
  }

  final ids = TweetUrlParser.extractAll(urls);
  if (ids.isEmpty) {
    stderr.writeln('未识别到有效推文链接。使用 --help 查看用法。');
    exitCode = 2;
    return;
  }

  final api = FxTwitterClient(baseUrl: apiBase);
  final downloader = DownloadManager(hostRewrites: hostMaps);
  final report = <Map<String, dynamic>>[];

  try {
    // 解析阶段并发执行（每条推文内部还会三路并发请求解析源），避免串行累加耗时
    if (!asJson) stdout.writeln('解析 ${ids.length} 条推文...');
    final fetched = await _parseAll(api, ids);

    for (var i = 0; i < ids.length; i++) {
      final id = ids[i];
      final item = fetched[i];
      if (!asJson) stdout.writeln('\n[解析] https://x.com/i/status/$id');
      if (item is! ParsedTweet) {
        stderr.writeln('  解析失败: $item');
        report.add({'id': id, 'error': item.toString()});
        continue;
      }
      final tweet = item;
      if (!asJson) {
        stdout.writeln('  @${tweet.authorHandle}: ${tweet.text.replaceAll('\n', ' ')}');
        stdout.writeln('  媒体数量: ${tweet.media.length}');
      }
      if (tweet.media.isEmpty) {
        report.add({'id': id, 'media': 0, 'error': '该推文没有可下载媒体'});
        continue;
      }
      if (dryRun) {
        for (final m in tweet.media) {
          stdout.writeln('  [DRY] ${m.kind.name} ${m.url}');
        }
        report.add({'id': id, 'media': tweet.media.length, 'dryRun': true});
        continue;
      }

      final jobs = buildJobs(tweet, outputDir);
      final tasks = await downloader.downloadAll(
        jobs,
        concurrency: concurrency,
        onUpdate: (t) {
          if (asJson) return;
          if (t.status == DownloadStatus.downloading) {
            final pct = (t.progress * 100).toStringAsFixed(0).padLeft(3);
            stdout.write('\r  [下载] ${t.job.index}/${jobs.length} $pct%  ${t.received}/${t.total ?? '?'} B   ${t.job.jobName}');
          }
        },
      );
      if (!asJson) stdout.writeln();

      for (final t in tasks) {
        final size = t.status == DownloadStatus.done ? File(t.job.targetPath).lengthSync() : 0;
        if (!asJson) {
          final flag = t.status == DownloadStatus.done ? 'OK' : 'FAIL';
          stdout.writeln('  [$flag] ${t.job.targetPath} ($size bytes)${t.error == null ? '' : ' - ${t.error}'}');
        }
        report.add({
          'id': id,
          'author': tweet.authorHandle,
          'file': t.job.targetPath,
          'kind': t.job.asset.kind.name,
          'url': t.job.asset.url,
          'bytes': size,
          'status': t.status.name,
          'error': t.error,
        });
      }
    }
  } finally {
    api.close();
    downloader.close();
  }

  final failed = report.where((r) => r['status'] == 'failed' || r['error'] != null).length;
  if (asJson) {
    stdout.writeln(jsonEncode({'outputDir': outputDir, 'results': report, 'failed': failed}));
  } else {
    stdout.writeln('\n完成：共处理 ${ids.length} 条推文，失败项 $failed，输出目录：$outputDir');
  }
  if (failed > 0) exitCode = 1;
}

/// 并发解析全部链接，结果按输入顺序返回（成功为 ParsedTweet，失败为异常对象）。
Future<List<Object>> _parseAll(FxTwitterClient api, List<String> ids, {int concurrency = 4}) async {
  final results = List<Object>.filled(ids.length, '');
  var next = 0;

  Future<void> worker() async {
    while (true) {
      final i = next++;
      if (i >= ids.length) return;
      try {
        results[i] = await api.fetch(ids[i]);
      } catch (e) {
        results[i] = e;
      }
    }
  }

  final workers = ids.length < concurrency ? ids.length : concurrency;
  await Future.wait(List.generate(workers, (_) => worker()));
  return results;
}

extension on DownloadJob {
  String get jobName => asset.fileName(tweetId, index);
}

void _printHelp() {
  stdout.writeln('''
XMediaDownloader CLI — X/Twitter 推文媒体下载器（FxTwitter API + twimg 直连）

用法:
  xmedia [options] <URL|推文ID> [URL...]

选项:
  -u, --url <URL>        推文链接（可重复传入）
  -f, --file <PATH>      从文本文件逐行读取链接
  -d, --dir <PATH>       下载目录（默认 ./downloads）
  --api-base <URL>       自定义 FxTwitter API 基地址
  --host-map <HOST=URL>  重写媒体域名（测试/本地代理用，可重复）
  -c, --concurrency <N>  并发下载数（默认 2）
  --dry-run              仅解析并列出媒体直链，不写文件
  --json                 输出 JSON 结果
  -h, --help             显示帮助

示例:
  xmedia https://x.com/NASA/status/2094024294988701975
  xmedia -u https://x.com/NASA/status/2138009661886365950 -d ./media
''');
}
