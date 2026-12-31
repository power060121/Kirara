import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'media_selector.dart';
import 'models.dart';

class FxTwitterException implements Exception {
  final int code;
  final String message;

  const FxTwitterException(this.code, this.message);

  @override
  String toString() => 'FxTwitter API [$code] $message';
}

/// 单个解析源的一次尝试结果。
class _Attempt {
  final String source;
  final ParsedTweet? tweet;
  final String? error;
  final int? code;

  const _Attempt.ok(this.source, ParsedTweet this.tweet)
      : error = null,
        code = null;

  const _Attempt.fail(this.source, String this.error, this.code) : tweet = null;
}

/// 推文元数据客户端：仅请求单条 status，不触碰时间线/登录态。
///
/// 解析源**并发竞速**（先给出可用结果者胜出），而不是串行回退：
/// 1. FxTwitter v1 `/i/status/{id}`（信息最全，含全部码率 formats）
/// 2. FxTwitter v2 `/2/status/{id}`（字段为 variants，部分推文仅 v2 可取）
/// 3. vxtwitter `/i/status/{id}`（实测其直链就是 X 的最高码率档，响应通常 <1s）
///
/// 原因：FxTwitter v1 单次响应常在 3~4s，且对部分推文间歇性返回 404/tombstone，
/// 旧版串行「v1 → v2 → 重试 → vx」单条最坏要 10s 以上；三路并发后正常推文
/// 约 0.6~1s 返回，失败推文也由最快的源兜底。三路全失败时再补发一轮 FxTwitter
/// （间隔 250ms）应对间歇性 tombstone，仍失败才抛错。
class FxTwitterClient {
  final http.Client _client;
  final String baseUrl;
  final String vxBaseUrl;

  /// 单个 HTTP 请求的超时时间。超时即视为该源失败，不影响其它并发源。
  final Duration requestTimeout;

  FxTwitterClient({
    http.Client? client,
    this.baseUrl = 'https://api.fxtwitter.com',
    this.vxBaseUrl = 'https://api.vxtwitter.com',
    this.requestTimeout = const Duration(seconds: 8),
  }) : _client = client ?? http.Client();

  void close() => _client.close();

  static const _headers = {
    'Accept': 'application/json',
    'User-Agent': 'XMediaDownloader/1.0',
  };

  Future<ParsedTweet> fetch(String statusId) async {
    final errors = <String>[];
    int? lastCode;

    // 首轮：三路并发竞速，先给出可用结果者胜出
    final first = await _race(statusId, errors, (code) => lastCode = code, includeVx: true);
    if (first != null) return first;

    // 三路都失败：间隔 250ms 再补一轮 FxTwitter，应对间歇性 tombstone/404
    await Future<void>.delayed(const Duration(milliseconds: 250));
    final retry = await _race(statusId, errors, (code) => lastCode = code, includeVx: false);
    if (retry != null) return retry;

    throw FxTwitterException(lastCode ?? 503, '解析失败：${errors.join('; ')}');
  }

  /// 并发发起各解析源，返回最先到达的可用结果；全部失败时返回 null 并收集错误。
  Future<ParsedTweet?> _race(
    String statusId,
    List<String> errors,
    void Function(int code) onCode, {
    required bool includeVx,
  }) {
    final queue = StreamController<_Attempt>();
    var pending = includeVx ? 3 : 2;

    void track(Future<_Attempt> future) {
      future.then((a) {
        queue.add(a);
        if (--pending == 0) queue.close();
      });
    }

    track(_fxAttempt('fx v1', '/i/status/$statusId', statusId));
    track(_fxAttempt('fx v2', '/2/status/$statusId', statusId));
    if (includeVx) track(_vxAttempt(statusId));

    final done = Completer<ParsedTweet?>();
    ParsedTweet? emptyVx;
    queue.stream.listen((a) {
      if (done.isCompleted) return;
      final tweet = a.tweet;
      if (tweet != null) {
        // vx 对无媒体推文会返回空 media，不抢跑，等 FxTwitter 的结论
        if (a.source == 'vx' && tweet.media.isEmpty) {
          emptyVx ??= tweet;
          return;
        }
        done.complete(tweet);
      } else {
        final code = a.code;
        if (code != null) onCode(code);
        errors.add('${a.source} ${a.error}');
      }
    }, onDone: () {
      if (!done.isCompleted) done.complete(emptyVx);
    });
    return done.future;
  }

  Future<_Attempt> _fxAttempt(String source, String path, String statusId) async {
    try {
      final response = await _client
          .get(Uri.parse('$baseUrl$path'), headers: _headers)
          .timeout(requestTimeout);

      Map<String, dynamic>? body;
      try {
        body = jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>?;
      } catch (_) {}
      final code = (body?['code'] as num?)?.toInt() ?? response.statusCode;
      final msg = body?['message']?.toString() ?? response.reasonPhrase ?? 'UNKNOWN';

      if (response.statusCode != 200 || code != 200) {
        return _Attempt.fail(source, '[$code] $msg', code);
      }

      final tweet = (body!['tweet'] ?? body['status']) as Map<String, dynamic>?;
      if (tweet == null) return _Attempt.fail(source, '响应缺少 tweet/status 字段', null);
      // v2 的 tombstone 会带 HTTP 200 但 status.type=tombstone，这里视为不可用。
      if (tweet['type'] == 'tombstone') {
        return _Attempt.fail(source, '推文暂不可用（tombstone）', 404);
      }
      return _Attempt.ok(source, _parseTweet(statusId, tweet));
    } catch (e) {
      return _Attempt.fail(source, '$e', null);
    }
  }

  Future<_Attempt> _vxAttempt(String statusId) async {
    try {
      final response = await _client
          .get(Uri.parse('$vxBaseUrl/i/status/$statusId'), headers: _headers)
          .timeout(requestTimeout);
      if (response.statusCode != 200) {
        return _Attempt.fail('vx', '[${response.statusCode}]', response.statusCode);
      }
      final body = jsonDecode(utf8.decode(response.bodyBytes));
      if (body is! Map<String, dynamic>) return _Attempt.fail('vx', '响应格式异常', null);
      final parsed = _parseVx(statusId, body);
      if (parsed == null) return _Attempt.fail('vx', '响应中没有可用媒体', null);
      return _Attempt.ok('vx', parsed);
    } catch (e) {
      return _Attempt.fail('vx', '$e', null);
    }
  }

  ParsedTweet _parseTweet(String statusId, Map<String, dynamic> tweet) {
    final author = (tweet['author'] as Map<String, dynamic>?) ?? const {};
    final media = MediaSelector.fromMediaMap(tweet['media'] as Map<String, dynamic>?);
    // 引用推文自带媒体不进 media.all，本工具严格限定仅主推文媒体，不扩展抓取引用内容

    return ParsedTweet(
      id: tweet['id']?.toString() ?? statusId,
      url: tweet['url']?.toString() ?? 'https://x.com/i/status/$statusId',
      authorHandle: author['screen_name']?.toString() ?? 'unknown',
      authorName: author['name']?.toString() ?? 'unknown',
      text: tweet['text']?.toString() ?? '',
      media: media,
    );
  }

  /// vxtwitter 返回形状：{tweetID, text, user_screen_name, user_name, hasMedia, media_extended:[...]}
  ParsedTweet? _parseVx(String statusId, Map<String, dynamic> body) {
    final tweetId = body['tweetID']?.toString();
    if (tweetId == null || tweetId.isEmpty) return null;

    final media = <MediaAsset>[];
    final extended = body['media_extended'];
    if (extended is List) {
      var i = 0;
      for (final raw in extended) {
        if (raw is! Map) continue;
        final asset = MediaSelector.fromVxItem(Map<String, dynamic>.from(raw), i++);
        if (asset != null) media.add(asset);
      }
    }
    // media_extended 缺失时回退 mediaURLs（仅直链 mp4）
    if (media.isEmpty && body['mediaURLs'] is List) {
      var i = 0;
      for (final raw in body['mediaURLs'] as List) {
        final url = raw?.toString() ?? '';
        if (!url.toLowerCase().contains('.mp4')) continue;
        media.add(MediaAsset(
          id: 'vx${i++}',
          kind: MediaKind.video,
          url: url,
          variants: [MediaVariant(url: url, bitrate: 0, container: 'mp4')],
        ));
      }
    }
    // hasMedia=true 却一个都没解析出来，说明该结果不可用，交给上层报错
    if (media.isEmpty && body['hasMedia'] == true) return null;

    return ParsedTweet(
      id: tweetId,
      url: body['tweetURL']?.toString() ?? 'https://x.com/i/status/$statusId',
      authorHandle: body['user_screen_name']?.toString() ?? 'unknown',
      authorName: body['user_name']?.toString() ?? 'unknown',
      text: body['text']?.toString() ?? '',
      media: media,
    );
  }
}
