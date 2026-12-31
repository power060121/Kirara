import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';
import 'package:xmedia_downloader/core/fxtwitter_client.dart';

http.Response _json(Map<String, dynamic> body, int status) => http.Response(
      jsonEncode(body),
      status,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );

void main() {
  test('v1 返回 404 时继续尝试 v2 并成功解析', () async {
    final paths = <String>[];
    final client = MockClient((req) async {
      paths.add(req.url.path);
      if (req.url.path.startsWith('/i/status/')) {
        return _json({'code': 404, 'message': 'NOT_FOUND', 'tweet': null}, 404);
      }
      return _json({
        'code': 200,
        'status': {
          'type': 'status',
          'id': '2136441174009463160',
          'url': 'https://x.com/uen_ura_/status/2136441174009463160',
          'text': '触手マットに一生勝てない',
          'author': {'screen_name': 'uen_ura_', 'name': 'uen_ura_'},
          'media': {
            'all': [
              {
                'type': 'video',
                'id': '2136441154468257794',
                'url': 'https://video.twimg.com/amplify_video/1/vid/avc1/720x1280/a.mp4?tag=29',
                'width': 720,
                'height': 1280,
                'formats': [
                  {
                    'url': 'https://video.twimg.com/amplify_video/1/vid/avc1/720x1280/a.mp4?tag=29',
                    'bitrate': 2176000,
                    'container': 'mp4',
                    'codec': 'h264',
                  },
                  {
                    'url': 'https://video.twimg.com/amplify_video/1/pl/playlist.m3u8',
                    'bitrate': 99999999,
                    'container': 'm3u8',
                  },
                ],
              },
            ],
          },
        },
      }, 200);
    });

    final api = FxTwitterClient(client: client);
    final tweet = await api.fetch('2136441174009463160');
    // 两个 FxTwitter 端点并发请求（顺序不固定），vx 也可能被同时请求
    expect(
      paths,
      containsAll(['/i/status/2136441174009463160', '/2/status/2136441174009463160']),
    );
    expect(tweet.authorHandle, 'uen_ura_');
    expect(tweet.media.single.kind.name, 'video');
    expect(tweet.media.single.url, contains('/720x1280/a.mp4'));
  });

  test('两个端点都返回 404 时重试一轮后抛出 404 异常（不静默返回空）', () async {
    var calls = 0;
    final client = MockClient((req) async {
      calls++;
      return _json({'code': 404, 'message': 'NOT_FOUND', 'tweet': null}, 404);
    });
    final api = FxTwitterClient(client: client);
    await expectLater(
      api.fetch('2134486610310037967'),
      throwsA(isA<FxTwitterException>().having((e) => e.code, 'code', 404)),
    );
    expect(calls, 5); // FxTwitter 2 端点 × 2 轮 + vxtwitter 兜底 1 次
  });

  test('FxTwitter 两端点都 404 时回退 vxtwitter 仍可解析出媒体', () async {
    final client = MockClient((req) async {
      if (req.url.host == 'api.vxtwitter.com') {
        return _json({
          'tweetID': '2136441174009463160',
          'tweetURL': 'https://twitter.com/uen_ura_/status/2136441174009463160',
          'text': '触手マットに一生勝てない',
          'user_screen_name': 'uen_ura_',
          'user_name': '上野🐼',
          'hasMedia': true,
          'media_extended': [
            {
              'type': 'video',
              'id_str': '2136441154468257794',
              'url': 'https://video.twimg.com/amplify_video/2136441154468257794/vid/avc1/720x960/yX.mp4',
              'size': {'width': 720, 'height': 960},
              'duration_millis': 8452,
              'thumbnail_url': 'https://pbs.twimg.com/amplify_video_thumb/1/img/a.jpg',
            },
          ],
        }, 200);
      }
      return _json({'code': 404, 'message': 'NOT_FOUND', 'tweet': null}, 404);
    });

    final api = FxTwitterClient(client: client);
    final tweet = await api.fetch('2136441174009463160');
    expect(tweet.authorHandle, 'uen_ura_');
    expect(tweet.media.single.kind.name, 'video');
    expect(tweet.media.single.url, contains('/720x960/yX.mp4'));
    expect(tweet.media.single.duration, closeTo(8.452, 0.001));
  });

  test('vxtwitter 图片媒体会补全 ?name=orig 原图参数', () async {
    final client = MockClient((req) async {
      if (req.url.host == 'api.vxtwitter.com') {
        return _json({
          'tweetID': '2138009661886365950',
          'text': 'photo',
          'user_screen_name': 'NASA',
          'hasMedia': true,
          'media_extended': [
            {
              'type': 'image',
              'id_str': '2137993491967774721',
              'url': 'https://pbs.twimg.com/media/HautwNzWEAEtHnG.jpg',
              'size': {'width': 2016, 'height': 1323},
            },
          ],
        }, 200);
      }
      return _json({'code': 404, 'message': 'NOT_FOUND'}, 404);
    });

    final api = FxTwitterClient(client: client);
    final tweet = await api.fetch('2138009661886365950');
    expect(tweet.media.single.kind.name, 'photo');
    expect(tweet.media.single.url, 'https://pbs.twimg.com/media/HautwNzWEAEtHnG.jpg?name=orig');
  });

  test('首轮 404 次轮 v2 成功时仍能拿到媒体（应对接口间歇性 tombstone）', () async {
    var v2Calls = 0;
    final client = MockClient((req) async {
      if (req.url.path.startsWith('/i/status/')) {
        return _json({'code': 404, 'message': 'NOT_FOUND'}, 404);
      }
      v2Calls++;
      if (v2Calls == 1) {
        return _json({
          'code': 404,
          'status': {
            'type': 'tombstone',
            'reason': 'unavailable',
            'message': 'This post is unavailable',
            'id': '2136441174009463160',
          },
        }, 404);
      }
      return _json({
        'code': 200,
        'status': {
          'type': 'status',
          'id': '2136441174009463160',
          'text': 'ok',
          'author': {'screen_name': 'uen_ura_'},
          'media': {
            'all': [
              {
                'type': 'video',
                'id': '1',
                'url': 'https://video.twimg.com/x.mp4',
                'formats': [
                  {'url': 'https://video.twimg.com/x.mp4', 'bitrate': 1000, 'container': 'mp4'},
                ],
              },
            ],
          },
        },
      }, 200);
    });
    final api = FxTwitterClient(client: client);
    final tweet = await api.fetch('2136441174009463160');
    expect(tweet.media.single.url, 'https://video.twimg.com/x.mp4');
    expect(v2Calls, 2);
  });

  test('三路并发竞速：vx 先返回时不再等待慢的 FxTwitter', () async {
    final client = MockClient((req) async {
      if (req.url.host == 'api.vxtwitter.com') {
        return _json({
          'tweetID': '2136441174009463160',
          'user_screen_name': 'uen_ura_',
          'hasMedia': true,
          'media_extended': [
            {
              'type': 'video',
              'id_str': '2136441154468257794',
              'url': 'https://video.twimg.com/amplify_video/1/vid/avc1/720x960/yX.mp4',
              'size': {'width': 720, 'height': 960},
            },
          ],
        }, 200);
      }
      // FxTwitter 模拟慢响应，不应阻塞结果
      await Future<void>.delayed(const Duration(milliseconds: 1200));
      return _json({'code': 404, 'message': 'NOT_FOUND'}, 404);
    });

    final api = FxTwitterClient(client: client);
    final sw = Stopwatch()..start();
    final tweet = await api.fetch('2136441174009463160');
    sw.stop();
    expect(tweet.media.single.url, contains('/720x960/yX.mp4'));
    expect(sw.elapsedMilliseconds, lessThan(800));
  });

  test('单源请求超时后被放弃，不影响其它源返回结果', () async {
    final client = MockClient((req) async {
      if (req.url.host == 'api.vxtwitter.com') {
        await Future<void>.delayed(const Duration(milliseconds: 40));
        return _json({
          'tweetID': '2138009661886365950',
          'user_screen_name': 'NASA',
          'hasMedia': true,
          'media_extended': [
            {
              'type': 'image',
              'id_str': '2137993491967774721',
              'url': 'https://pbs.twimg.com/media/HautwNzWEAEtHnG.jpg',
              'size': {'width': 2016, 'height': 1323},
            },
          ],
        }, 200);
      }
      // FxTwitter 挂起不返回，只能靠 requestTimeout 放弃
      return Completer<http.Response>().future;
    });

    final api = FxTwitterClient(
      client: client,
      requestTimeout: const Duration(milliseconds: 120),
    );
    final sw = Stopwatch()..start();
    final tweet = await api.fetch('2138009661886365950');
    sw.stop();
    expect(tweet.authorHandle, 'NASA');
    expect(tweet.media.single.url, endsWith('?name=orig'));
    expect(sw.elapsedMilliseconds, lessThan(1500));
  });

  test('vx 返回空媒体时不抢跑，仍采用 FxTwitter 的媒体', () async {
    final client = MockClient((req) async {
      if (req.url.host == 'api.vxtwitter.com') {
        return _json({'tweetID': '1', 'hasMedia': false, 'media_extended': []}, 200);
      }
      if (req.url.path.startsWith('/i/status/')) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
        return _json({
          'code': 200,
          'tweet': {
            'id': '1',
            'author': {'screen_name': 'demo'},
            'media': {
              'all': [
                {
                  'type': 'photo',
                  'id': 'p1',
                  'url': 'https://pbs.twimg.com/media/abc.jpg',
                  'width': 100,
                  'height': 100,
                },
              ],
            },
          },
        }, 200);
      }
      return _json({'code': 404, 'message': 'NOT_FOUND'}, 404);
    });

    final api = FxTwitterClient(client: client);
    final tweet = await api.fetch('1');
    expect(tweet.media.single.kind.name, 'photo');
    expect(tweet.media.single.url, 'https://pbs.twimg.com/media/abc.jpg?name=orig');
  });

  test('v2 返回 tombstone 时不当作有效推文', () async {
    final client = MockClient((req) async {
      if (req.url.path.startsWith('/i/status/')) {
        return _json({'code': 200, 'message': 'OK', 'tweet': null}, 200);
      }
      return _json({
        'code': 404,
        'status': {
          'type': 'tombstone',
          'reason': 'unavailable',
          'message': 'This post is unavailable',
          'id': '2134486610310037967',
        },
      }, 200);
    });
    final api = FxTwitterClient(client: client);
    await expectLater(api.fetch('2134486610310037967'), throwsA(isA<FxTwitterException>()));
  });
}
