import 'dart:io';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:xmedia_downloader/core/download_manager.dart';
import 'package:xmedia_downloader/core/fxtwitter_client.dart';
import 'package:xmedia_downloader/core/models.dart';
import 'package:xmedia_downloader/core/url_parser.dart';

/// 端到端离线集成测试：
/// 真实 FxTwitter v1 JSON fixture + 本地 HTTP Mock CDN，验证「解析 → 选最高码率/原图 → 流式落盘 → 非 0 字节校验」。
/// 本沙箱代理屏蔽 twimg CDN，因此用本地流式服务替代，保证下载引擎逻辑被真实验证。
void main() {
  late HttpServer server;
  late String base;
  final tmpDir = Directory.systemTemp.createTempSync('xmedia_test_');

  setUpAll(() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    base = 'http://127.0.0.1:${server.port}';
    server.listen((req) async {
      final path = req.uri.path;
      if (path.startsWith('/i/status/')) {
        final id = path.split('/').last;
        final file = id == '2094024294988701975' ? 'tweet_video.json' : 'tweet_photos.json';
        req.response.headers.contentType = ContentType.json;
        req.response.write(File('test/fixtures/$file').readAsStringSync());
        await req.response.close();
        return;
      }
      if (path.contains('/empty')) {
        await req.response.close();
        return;
      }
      if (path.contains('/error.html')) {
        req.response.headers.contentType = ContentType.html;
        req.response.write('<html>403 Forbidden</html>');
        await req.response.close();
        return;
      }
      // 模拟原图/压缩图差异：带 name=orig 的返回更大文件
      final isOrig = req.uri.queryParameters['name'] == 'orig';
      final is4k = path.contains('3840x2160');
      final size = is4k ? 128 * 1024 : (isOrig ? 64 * 1024 : 4 * 1024);
      final byte = is4k ? 0x56 : (isOrig ? 0x49 : 0x50);
      req.response.headers.contentType = ContentType(is4k ? 'video' : 'image', is4k ? 'mp4' : 'jpeg');
      req.response.contentLength = size;
      req.response.add(Uint8List.fromList(List.filled(size, byte)));
      await req.response.close();
    });
  });

  tearDownAll(() async {
    await server.close(force: true);
    if (tmpDir.existsSync()) tmpDir.deleteSync(recursive: true);
  });

  test('视频推文：解析并下载最高码率 mp4（非 0 字节）', () async {
    final url = 'https://x.com/NASA/status/2094024294988701975';
    final id = TweetUrlParser.extractStatusId(url)!;
    final api = FxTwitterClient(baseUrl: base);
    final downloader = DownloadManager(hostRewrites: {
      'video.twimg.com': base,
      'pbs.twimg.com': base,
    });
    addTearDown(() {
      api.close();
      downloader.close();
    });

    final tweet = await api.fetch(id);
    expect(tweet.media.length, 1);
    expect(tweet.media.first.url, contains('3840x2160'));

    final jobs = buildJobs(tweet, tmpDir.path);
    final updates = <DownloadStatus>[];
    final tasks = await downloader.downloadAll(jobs, onUpdate: (t) => updates.add(t.status));
    expect(tasks.single.status, DownloadStatus.done);
    expect(updates.contains(DownloadStatus.downloading), isTrue);

    final file = File(jobs.single.targetPath);
    expect(file.existsSync(), isTrue);
    expect(file.lengthSync(), 128 * 1024);
    expect(file.readAsBytesSync().first, 0x56);
    expect(File('${jobs.single.targetPath}.part').existsSync(), isFalse);
  });

  test('图片推文：全部媒体使用原图参数并完整落盘', () async {
    final api = FxTwitterClient(baseUrl: base);
    final downloader = DownloadManager(hostRewrites: {
      'pbs.twimg.com': base,
      'video.twimg.com': base,
    });
    addTearDown(() {
      api.close();
      downloader.close();
    });

    final tweet = await api.fetch('2138009661886365950');
    expect(tweet.media.length, 2);
    expect(tweet.media.every((m) => m.url.contains('name=orig')), isTrue);

    final jobs = buildJobs(tweet, tmpDir.path, subfolderPerTweet: true);
    final tasks = await downloader.downloadAll(jobs);
    expect(tasks.every((t) => t.status == DownloadStatus.done), isTrue);
    for (final j in jobs) {
      expect(File(j.targetPath).lengthSync(), 64 * 1024);
    }
  });

  test('0 字节与 HTML 错误页被拦截，不会产生空文件', () async {
    final downloader = DownloadManager(hostRewrites: {'pbs.twimg.com': base});
    addTearDown(downloader.close);
    final assetList = [
      const MediaAsset(id: 'e1', kind: MediaKind.photo, url: 'https://pbs.twimg.com/empty'),
      const MediaAsset(id: 'e2', kind: MediaKind.photo, url: 'https://pbs.twimg.com/error.html'),
    ];
    final jobs = [
      for (var i = 0; i < assetList.length; i++)
        DownloadJob(tweetId: '1', index: i + 1, asset: assetList[i], targetPath: '${tmpDir.path}/err_$i.jpg'),
    ];
    final tasks = await downloader.downloadAll(jobs);
    expect(tasks.every((t) => t.status == DownloadStatus.failed), isTrue);
    expect(File(jobs[0].targetPath).existsSync(), isFalse);
    expect(File(jobs[1].targetPath).existsSync(), isFalse);
  });
}
