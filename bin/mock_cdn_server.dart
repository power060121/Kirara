import 'dart:io';
import 'dart:typed_data';

/// 本地 Mock CDN + FxTwitter API，用于离线手动验收 CLI：
///   dart run bin/mock_cdn_server.dart
///   dart run bin/xmedia_cli.dart -u 2094024294988701975 \
///     --api-base http://127.0.0.1:8787 \
///     --host-map pbs.twimg.com=http://127.0.0.1:8787 \
///     --host-map video.twimg.com=http://127.0.0.1:8787 -d ./demo_out
Future<void> main(List<String> args) async {
  final port = args.isNotEmpty ? int.tryParse(args.first) ?? 8787 : 8787;
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, port);
  print('Mock CDN 已启动: http://127.0.0.1:${server.port}');

  await for (final req in server) {
    final path = req.uri.path;
    if (path.startsWith('/i/status/')) {
      final id = path.split('/').last;
      final file = id == '2094024294988701975' ? 'tweet_video.json' : 'tweet_photos.json';
      req.response.headers.contentType = ContentType.json;
      req.response.write(File('test/fixtures/$file').readAsStringSync());
      await req.response.close();
      continue;
    }
    final is4k = path.contains('3840x2160');
    final isOrig = req.uri.queryParameters['name'] == 'orig';
    final size = is4k ? 256 * 1024 : (isOrig ? 96 * 1024 : 8 * 1024);
    req.response.headers.contentType = ContentType(is4k ? 'video' : 'image', is4k ? 'mp4' : 'jpeg');
    req.response.contentLength = size;
    req.response.add(Uint8List.fromList(List.filled(size, is4k ? 0x56 : 0x49)));
    await req.response.close();
  }
}
