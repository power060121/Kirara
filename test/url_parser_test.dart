import 'package:test/test.dart';
import 'package:xmedia_downloader/core/url_parser.dart';

void main() {
  test('识别常见 X/Twitter 链接形态', () {
    const id = '2094024294988701975';
    final samples = [
      'https://x.com/NASA/status/$id',
      'https://twitter.com/NASA/status/$id?s=20&t=abc',
      'https://mobile.x.com/NASA/status/$id',
      'https://x.com/i/web/status/$id',
      'https://x.com/i/status/$id',
      'https://x.com/NASA/statuses/$id',
      'https://fxtwitter.com/NASA/status/$id',
      'https://fixupx.com/NASA/status/$id/photo/1',
      'x.com/NASA/status/$id#t=1',
      id,
    ];
    for (final s in samples) {
      expect(TweetUrlParser.extractStatusId(s), id, reason: '未能解析: $s');
    }
  });

  test('拒绝非推文链接与非法输入', () {
    for (final s in [
      '',
      'https://example.com/NASA/status/2094024294988701975',
      'https://x.com/NASA',
      'https://x.com/NASA/status/abc',
      'https://x.com/i/broadcasts/1',
    ]) {
      expect(TweetUrlParser.extractStatusId(s), isNull, reason: '误判: $s');
    }
  });

  test('无分隔黏连的多条链接也能全部识别', () {
    const text = 'https://x.com/aemberrovv/status/2137885055523663920/video/1?Ob=y39Rc0j3gN3V6ldYa8c&s=19'
        'https://x.com/TSpearance/status/2137459385156940265/video/1?s=19'
        'https://x.com/konomiochan/status/2134486610310037967/video/1?AN=-NUfwJjphoKv1flXTk0&s=19';
    expect(TweetUrlParser.extractAll([text]), [
      '2137885055523663920',
      '2137459385156940265',
      '2134486610310037967',
    ]);
    // 空格 / 逗号 / 中文标点分隔同样成立
    expect(
      TweetUrlParser.extractAll([
        'x.com/a/status/2137885055523663920/video/1，https://twitter.com/b/status/2137459385156940265?s=19、'
            'https://x.com/c/status/2134486610310037967?t=abc',
      ]),
      ['2137885055523663920', '2137459385156940265', '2134486610310037967'],
    );
  });

  test('批量提取自动去重', () {
    final ids = TweetUrlParser.extractAll([
      'https://x.com/NASA/status/2094024294988701975',
      'https://twitter.com/NASA/status/2094024294988701975',
      'https://x.com/NASA/status/2138009661886365950',
      'not a url',
    ]);
    expect(ids, ['2094024294988701975', '2138009661886365950']);
  });
}
