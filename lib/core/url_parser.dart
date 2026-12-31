/// 推文链接解析：只负责从各种 X/Twitter URL形态中提取 snowflake status ID。
/// 不做任何网络请求，纯函数，便于单元测试与 CLI/UI 共用。
class TweetUrlParser {
  static const _statusSegments = {'status', 'statuses'};
  static final _idRegExp = RegExp(r'^\d{15,22}$');

  /// 支持的域名（含常见镜像/短链前缀）；裸数字 ID 也接受。
  static const supportedHosts = {
    'x.com',
    'twitter.com',
    'fxtwitter.com',
    'vxtwitter.com',
    'fixupx.com',
    'fixvx.com',
    'twittpr.com',
  };

  /// 返回 status ID；无法识别时返回 null。
  static String? extractStatusId(String raw) {
    final input = raw.trim();
    if (input.isEmpty) return null;

    // 允许直接粘贴推文 ID
    if (_idRegExp.hasMatch(input)) return input;

    var normalized = input;
    if (!normalized.contains('://')) {
      normalized = 'https://$normalized';
    }
    final uri = Uri.tryParse(normalized);
    if (uri == null || uri.host.isEmpty) return null;

    var host = uri.host.toLowerCase();
    // 去掉 www. / m. / mobile. 前缀
    for (final prefix in ['www.', 'mobile.', 'm.']) {
      if (host.startsWith(prefix)) {
        host = host.substring(prefix.length);
        break;
      }
    }
    if (!supportedHosts.contains(host)) return null;

    final segments = uri.pathSegments.where((s) => s.isNotEmpty).toList();
    for (var i = 0; i < segments.length - 1; i++) {
      if (_statusSegments.contains(segments[i].toLowerCase()) &&
          _idRegExp.hasMatch(segments[i + 1])) {
        return segments[i + 1];
      }
    }
    return null;
  }

  /// URL 起始位置探测器：允许省略协议、允许 www./mobile./m. 前缀。
  /// 用于在「多条链接黏连、没有换行或空格分隔」的文本里逐条切分。
  static final _urlStartRegExp = RegExp(
    '(?:https?://)?(?:www\\.|mobile\\.|m\\.)?(?:'
    '${supportedHosts.map(RegExp.escape).join('|')}'
    ')/',
    caseSensitive: false,
  );

  /// 链接尾部常见的粘贴残留标点（中文逗号、句号、右括号等）。
  static final _trailingPunctRegExp =
      RegExp(r'''[,.;:!?、，。；：！？）)】\]》」』>"']+$''');

  static String _trimPunct(String s) => s.replaceFirst(_trailingPunctRegExp, '');

  /// 把任意文本切分成候选链接/ID 片段：
  /// 先按空白切，再在每段内按下一个 URL 起始位置切，
  /// 因此 `...s=19https://x.com/...` 这种无分隔黏连也能拆成多条。
  static Iterable<String> splitCandidates(String text) sync* {
    for (final token in text.split(RegExp(r'\s+'))) {
      if (token.isEmpty) continue;
      final starts =
          _urlStartRegExp.allMatches(token).map((m) => m.start).toList();
      if (starts.isEmpty) {
        yield _trimPunct(token);
        continue;
      }
      if (starts.first > 0) {
        yield _trimPunct(token.substring(0, starts.first));
      }
      for (var i = 0; i < starts.length; i++) {
        final end = i + 1 < starts.length ? starts[i + 1] : token.length;
        yield _trimPunct(token.substring(starts[i], end));
      }
    }
  }

  /// 批量提取，保留原始输入以便反馈哪些行无效。
  /// 支持：换行分隔、空格/逗号分隔、以及完全不分隔的连续链接。
  static List<String> extractAll(Iterable<String> lines) {
    final ids = <String>[];
    for (final id in extractAllWithDuplicates(lines)) {
      if (!ids.contains(id)) ids.add(id);
    }
    return ids;
  }

  /// 与 [extractAll] 相同切分规则，但保留重复出现的同一推文 ID
  /// （例如 /video/1 与 /video/2 指向同一推文），用于提示「已合并重复链接」。
  static List<String> extractAllWithDuplicates(Iterable<String> lines) {
    final ids = <String>[];
    for (final line in lines) {
      for (final candidate in splitCandidates(line)) {
        final id = extractStatusId(candidate);
        if (id != null) ids.add(id);
      }
    }
    return ids;
  }
}
