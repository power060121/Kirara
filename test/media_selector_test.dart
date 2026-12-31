import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:http/http.dart' as http;
import 'package:xmedia_downloader/core/fxtwitter_client.dart';
import 'package:xmedia_downloader/core/media_selector.dart';
import 'package:xmedia_downloader/core/models.dart';

void main() {
  group('MediaSelector', () {
    test('图片自动补全 ?name=orig 原图参数', () {
      expect(
        MediaSelector.ensureOriginalPhoto('https://pbs.twimg.com/media/ABC.jpg'),
        'https://pbs.twimg.com/media/ABC.jpg?name=orig',
      );
      expect(
        MediaSelector.ensureOriginalPhoto('https://pbs.twimg.com/media/ABC.jpg?name=orig'),
        'https://pbs.twimg.com/media/ABC.jpg?name=orig',
      );
    });

    test('视频选择最高码率 mp4 且跳过 m3u8', () {
      final item = {
        'id': '1234567890123456',
        'type': 'video',
        'url': 'https://video.twimg.com/x/low.mp4',
        'formats': [
          {'url': 'https://video.twimg.com/x/playlist.m3u8', 'container': 'm3u8'},
          {'url': 'https://video.twimg.com/x/480.mp4', 'container': 'mp4', 'bitrate': 256000},
          {'url': 'https://video.twimg.com/x/2160.mp4', 'container': 'mp4', 'bitrate': 25128000},
        ],
      };
      final asset = MediaSelector.fromRaw(item)!;
      expect(asset.kind, MediaKind.video);
      expect(asset.url, 'https://video.twimg.com/x/2160.mp4');
      expect(asset.variants.length, 2);
      expect(asset.extension, 'mp4');
    });

    test('GIF 视作 mp4 下载，external 被忽略', () {
      final gif = MediaSelector.fromRaw({
        'id': 'gif1',
        'type': 'gif',
        'url': 'https://video.twimg.com/tweet_video/gif.mp4',
        'formats': [
          {'url': 'https://video.twimg.com/tweet_video/gif.mp4', 'container': 'mp4', 'bitrate': 0},
        ],
      })!;
      expect(gif.kind, MediaKind.gif);
      expect(gif.extension, 'mp4');
      expect(
        MediaSelector.fromRaw({'type': 'external', 'url': 'https://youtube.com/watch?v=1'}),
        isNull,
      );
    });

    test('文件名安全且按序号排序', () {
      final asset = MediaSelector.fromRaw({
        'id': '1892823104407920640',
        'type': 'photo',
        'url': 'https://pbs.twimg.com/media/ABC.jpg?name=orig',
      })!;
      expect(asset.fileName('2094024294988701975', 2),
          '2094024294988701975_02_img_189282310440.jpg');
    });
  });

  group('FxTwitterClient 响应解析', () {
    test('解析真实视频推文 fixture（v1）', () async {
      final body = _readFixture('tweet_video.json');
      final client = FxTwitterClient(client: _MockHttpClient(body));
      final tweet = await client.fetch('2094024294988701975');
      expect(tweet.authorHandle, 'NASA');
      expect(tweet.media.length, 1);
      expect(tweet.media.first.kind, MediaKind.video);
      expect(tweet.media.first.url, contains('3840x2160'));
      expect(tweet.media.first.variants.length, 3);
      client.close();
    });

    test('解析真实图片推文 fixture（v1）', () async {
      final body = _readFixture('tweet_photos.json');
      final client = FxTwitterClient(client: _MockHttpClient(body));
      final tweet = await client.fetch('2138009661886365950');
      expect(tweet.media.length, 2);
      expect(tweet.media.every((m) => m.url.contains('name=orig')), isTrue);
      client.close();
    });

    test('私有/不存在推文抛出明确错误', () async {
      final client = FxTwitterClient(
        client: _MockHttpClient({'code': 404, 'message': 'NOT_FOUND', 'tweet': null}),
      );
      expect(() => client.fetch('1'), throwsA(isA<FxTwitterException>()));
      client.close();
    });
  });
}

Map<String, dynamic> _readFixture(String name) => jsonDecode(
      File('test/fixtures/$name').readAsStringSync(),
    ) as Map<String, dynamic>;

class _MockHttpClient extends http.BaseClient {
  final Map<String, dynamic> body;
  _MockHttpClient(this.body);
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    return http.StreamedResponse(
      Stream.value(utf8.encode(jsonEncode(body))),
      200,
      headers: {'content-type': 'application/json'},
    );
  }
}
