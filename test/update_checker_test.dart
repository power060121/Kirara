import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:xmedia_downloader/core/update_checker.dart';
import 'package:xmedia_downloader/core/update_installer.dart';

void main() {
  group('版本号工具', () {
    test('normalizeVersion 去掉前导 v / +build / 预发布后缀', () {
      expect(normalizeVersion('v1.2.3'), '1.2.3');
      expect(normalizeVersion('V1.2.0+5'), '1.2.0');
      expect(normalizeVersion('1.2.0-beta.1'), '1.2.0');
      expect(normalizeVersion('v2'), '2.0.0');
      expect(normalizeVersion(''), '0.0.0');
    });

    test('compareVersions 语义比较', () {
      expect(compareVersions('1.2.0', '1.1.9'), greaterThan(0));
      expect(compareVersions('v1.2.0', '1.2.0'), 0);
      expect(compareVersions('1.2.0+3', '1.2.0+9'), 0);
      expect(compareVersions('1.2.0', '1.10.0'), lessThan(0));
      expect(compareVersions('1.2.0-beta.1', '1.2.0'), lessThan(0));
      expect(compareVersions('1.2.0', '1.2.0-rc.1'), greaterThan(0));
      expect(compareVersions('2.0', '1.9.9'), greaterThan(0));
    });
  });

  group('AppRelease 解析', () {
    final json = {
      'tag_name': 'v1.3.0',
      'name': 'XMedia Downloader v1.3.0',
      'body': '## 更新内容\n- 修复保存目录\n- 提升解析速度',
      'html_url': 'https://github.com/example/XMediaDownloader/releases/tag/v1.3.0',
      'published_at': '2026-12-30T08:00:00Z',
      'assets': [
        {'name': 'XMediaDownloader-Windows-v1.3.0.zip', 'browser_download_url': 'https://example.com/win.zip', 'size': 100, 'content_type': 'application/zip'},
        {'name': 'XMediaDownloader-Android-v1.3.0.apk', 'browser_download_url': 'https://example.com/android.apk', 'size': 47000000, 'content_type': 'application/vnd.android.package-archive'},
        {'name': 'XMediaDownloader-Windows-v1.3.0.exe', 'browser_download_url': 'https://example.com/win.exe', 'size': 9000000, 'content_type': 'application/octet-stream'},
        {'name': '', 'browser_download_url': 'https://example.com/empty'},
      ],
    };

    test('解析字段与附件过滤', () {
      final release = AppRelease.fromJson(json);
      expect(release.version, '1.3.0');
      expect(release.tagName, 'v1.3.0');
      expect(release.notes, contains('修复保存目录'));
      expect(release.publishedAt, DateTime.utc(2026, 12, 30, 8));
      expect(release.assets.length, 3);
    });

    test('按平台挑选安装包', () {
      final release = AppRelease.fromJson(json);
      expect(release.assetFor(android: true)!.name, endsWith('.apk'));
      expect(release.assetFor(android: true)!.downloadUrl, 'https://example.com/android.apk');
      expect(release.assetFor(android: false)!.name, endsWith('.exe'));
    });

    test('缺少对应附件时返回 null', () {
      final release = AppRelease.fromJson({
        'tag_name': 'v1.0.1',
        'assets': [
          {'name': 'notes.txt', 'browser_download_url': 'https://example.com/notes.txt'},
        ],
      });
      expect(release.assetFor(android: true), isNull);
      expect(release.assetFor(android: false), isNull);
    });
  });

  group('UpdateChecker 网络行为', () {
    late HttpServer server;
    late String base;
    var mode = 'ok';

    setUpAll(() async {
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      base = 'http://127.0.0.1:${server.port}';
      server.listen((req) async {
        if (req.uri.path != '/repos/example/XMediaDownloader/releases/latest') {
          req.response.statusCode = 404;
          await req.response.close();
          return;
        }
        switch (mode) {
          case 'ok':
            req.response.statusCode = 200;
            req.response.headers.contentType = ContentType.json;
            req.response.write(jsonEncode({
              'tag_name': 'v1.4.0',
              'body': '修复若干问题',
              'html_url': 'https://github.com/example/XMediaDownloader/releases/tag/v1.4.0',
              'assets': [
                {'name': 'XMediaDownloader-Android-v1.4.0.apk', 'browser_download_url': 'https://example.com/a.apk'},
              ],
            }));
          case 'none':
            req.response.statusCode = 404;
          case 'limited':
            req.response.statusCode = 403;
            req.response.write('{"message":"rate limit"}');
          case 'broken':
            req.response.statusCode = 200;
            req.response.write('not json');
        }
        await req.response.close();
      });
    });

    tearDownAll(() async {
      await server.close(force: true);
    });

    test('返回新版本并判断是否更新', () async {
      mode = 'ok';
      final checker = UpdateChecker(repo: 'example/XMediaDownloader', baseUrl: base, currentVersion: '1.0.0');
      addTearDown(checker.close);
      final release = await checker.fetchLatest();
      expect(release, isNotNull);
      expect(release!.version, '1.4.0');
      expect(checker.isNewer(release), isTrue);
      expect(release.assetFor(android: true)!.name, contains('Android'));
    });

    test('当前版本等于/高于最新版本时不算更新', () async {
      mode = 'ok';
      final same = UpdateChecker(repo: 'example/XMediaDownloader', baseUrl: base, currentVersion: '1.4.0');
      addTearDown(same.close);
      expect(same.isNewer((await same.fetchLatest())!), isFalse);
      final newer = UpdateChecker(repo: 'example/XMediaDownloader', baseUrl: base, currentVersion: '2.0.0');
      addTearDown(newer.close);
      expect(newer.isNewer((await newer.fetchLatest())!), isFalse);
    });

    test('仓库无 Release（404）返回 null', () async {
      mode = 'none';
      final checker = UpdateChecker(repo: 'example/XMediaDownloader', baseUrl: base, currentVersion: '1.0.0');
      addTearDown(checker.close);
      expect(await checker.fetchLatest(), isNull);
    });

    test('限流 403 抛出 UpdateException', () async {
      mode = 'limited';
      final checker = UpdateChecker(repo: 'example/XMediaDownloader', baseUrl: base, currentVersion: '1.0.0');
      addTearDown(checker.close);
      await expectLater(
        checker.fetchLatest(),
        throwsA(isA<UpdateException>().having((e) => e.statusCode, 'statusCode', 403)),
      );
    });

    test('响应不是 JSON 抛出 UpdateException', () async {
      mode = 'broken';
      final checker = UpdateChecker(repo: 'example/XMediaDownloader', baseUrl: base, currentVersion: '1.0.0');
      addTearDown(checker.close);
      await expectLater(checker.fetchLatest(), throwsA(isA<UpdateException>()));
    });

    test('仓库未配置时抛出明确错误', () async {
      final checker = UpdateChecker(repo: '', baseUrl: base, currentVersion: '1.0.0');
      addTearDown(checker.close);
      expect(checker.isConfigured, isFalse);
      await expectLater(checker.fetchLatest(), throwsA(isA<UpdateException>()));
    });
  });

  group('downloadUpdateFile 更新包下载', () {
    late HttpServer server;
    late String base;
    var mode = 'apk';
    final tmpDir = Directory.systemTemp.createTempSync('xmedia_update_test_');

    setUpAll(() async {
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      base = 'http://127.0.0.1:${server.port}';
      server.listen((req) async {
        switch (mode) {
          case 'apk':
            const size = 96 * 1024;
            req.response.headers.contentType = ContentType('application', 'vnd.android.package-archive');
            req.response.contentLength = size;
            req.response.add(Uint8List.fromList(List.filled(size, 0x4B)));
          case 'empty':
            req.response.contentLength = 0;
          case 'html':
            req.response.headers.contentType = ContentType.html;
            req.response.write('<html>blocked</html>');
          case 'denied':
            req.response.statusCode = 403;
          case 'truncated':
            req.response.headers.contentType = ContentType.binary;
            req.response.contentLength = 1024 * 1024;
            req.response.add(Uint8List.fromList(List.filled(1024, 0x41)));
        }
        try {
          await req.response.close();
        } catch (_) {}
      });
    });

    tearDownAll(() async {
      await server.close(force: true);
      if (tmpDir.existsSync()) tmpDir.deleteSync(recursive: true);
    });

    test('完整下载并上报进度，落盘大小一致', () async {
      mode = 'apk';
      final dest = '${tmpDir.path}/ok.apk';
      final progress = <double?>[];
      final file = await downloadUpdateFile(
        url: '$base/app.apk',
        destPath: dest,
        onProgress: progress.add,
      );
      expect(file.path, dest);
      expect(file.lengthSync(), 96 * 1024);
      expect(File('$dest.part').existsSync(), isFalse);
      expect(progress, isNotEmpty);
      expect(progress.last, 1.0);
    });

    test('0 字节响应被拒绝且不留下文件', () async {
      mode = 'empty';
      final dest = '${tmpDir.path}/empty.apk';
      await expectLater(
        downloadUpdateFile(url: '$base/empty.apk', destPath: dest, onProgress: (_) {}),
        throwsA(isA<Exception>()),
      );
      expect(File(dest).existsSync(), isFalse);
      expect(File('$dest.part').existsSync(), isFalse);
    });

    test('HTML 错误页被拒绝', () async {
      mode = 'html';
      final dest = '${tmpDir.path}/html.apk';
      await expectLater(
        downloadUpdateFile(url: '$base/html.apk', destPath: dest, onProgress: (_) {}),
        throwsA(isA<Exception>()),
      );
      expect(File(dest).existsSync(), isFalse);
    });

    test('HTTP 403 报错', () async {
      mode = 'denied';
      await expectLater(
        downloadUpdateFile(url: '$base/denied.apk', destPath: '${tmpDir.path}/denied.apk', onProgress: (_) {}),
        throwsA(isA<Exception>()),
      );
    });

    test('内容长度不足（连接中断）不会留下半成品', () async {
      mode = 'truncated';
      final dest = '${tmpDir.path}/truncated.apk';
      await expectLater(
        downloadUpdateFile(url: '$base/truncated.apk', destPath: dest, onProgress: (_) {}),
        throwsA(isA<Exception>()),
      );
      expect(File(dest).existsSync(), isFalse);
      expect(File('$dest.part').existsSync(), isFalse);
    });
  });
}
