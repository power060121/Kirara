import 'models.dart';

/// 从 FxTwitter 的 media.all 单条原始 JSON 中挑出最优直链：
/// - 图片：强制 `?name=orig` 拿原图而非压缩预览图
/// - 视频/GIF：优先 formats/variants 中 bitrate 最高的 mp4，跳过 m3u8/HLS
class MediaSelector {
  /// 把 pbs.twimg.com 图片 URL 规范化为原图地址。
  static String ensureOriginalPhoto(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null || !uri.host.contains('twimg.com')) return url;
    if (uri.query.contains('name=orig')) return url;

    final params = Map<String, String>.from(uri.queryParameters);
    params['name'] = 'orig';
    return uri.replace(queryParameters: params).toString();
  }

  /// 收集所有可用转码档位（兼容 v1 的 formats 与 v2 的 variants）。
  static List<MediaVariant> parseVariants(Map<String, dynamic> item) {
    final result = <MediaVariant>[];

    final formats = item['formats'];
    if (formats is List) {
      for (final raw in formats) {
        if (raw is! Map) continue;
        final map = Map<String, dynamic>.from(raw);
        final url = map['url']?.toString() ?? '';
        final container = map['container']?.toString().toLowerCase() ?? '';
        if (url.isEmpty || container != 'mp4') continue;
        result.add(MediaVariant(
          url: url,
          bitrate: (map['bitrate'] as num?)?.toInt() ?? 0,
          container: container,
          codec: map['codec']?.toString(),
        ));
      }
    }

    final variants = item['variants'];
    if (variants is List) {
      for (final raw in variants) {
        if (raw is! Map) continue;
        final map = Map<String, dynamic>.from(raw);
        final url = map['url']?.toString() ?? '';
        final contentType = map['content_type']?.toString().toLowerCase() ?? '';
        if (url.isEmpty || contentType != 'video/mp4') continue;
        if (result.any((v) => v.url == url)) continue;
        result.add(MediaVariant(
          url: url,
          bitrate: (map['bitrate'] as num?)?.toInt() ?? 0,
          container: 'mp4',
        ));
      }
    }

    // 按码率降序，码率相同优先分辨率更高的
    result.sort((a, b) => b.bitrate.compareTo(a.bitrate));
    return result;
  }

  /// 将单条原始媒体 JSON 转换为 MediaAsset；无法直接下载则返回 null。
  static MediaAsset? fromRaw(Map<String, dynamic> item) {
    final type = (item['type']?.toString() ?? 'photo').toLowerCase();
    final id = item['id']?.toString() ?? '';
    final rawUrl = item['url']?.toString() ?? '';
    final thumbnailUrl = item['thumbnail_url']?.toString();
    final width = (item['width'] as num?)?.toInt();
    final height = (item['height'] as num?)?.toInt();
    final duration = (item['duration'] as num?)?.toDouble();

    if (type == 'video' || type == 'gif') {
      final variants = parseVariants(item);
      MediaVariant? best;
      for (final v in variants) {
        if (v.isDirectMp4) {
          best = v;
          break;
        }
      }
      // 兜底：使用顶层 url（FxTwitter 通常已指向最高档位 mp4）
      final url = best?.url ?? (rawUrl.toLowerCase().contains('.mp4') ? rawUrl : '');
      if (url.isEmpty) return null;
      return MediaAsset(
        id: id.isEmpty ? 'media' : id,
        kind: type == 'gif' ? MediaKind.gif : MediaKind.video,
        url: url,
        thumbnailUrl: thumbnailUrl,
        width: width,
        height: height,
        duration: duration,
        variants: variants,
      );
    }

    if (type == 'photo') {
      if (!rawUrl.contains('twimg.com')) return null;
      return MediaAsset(
        id: id.isEmpty ? 'media' : id,
        kind: MediaKind.photo,
        url: ensureOriginalPhoto(rawUrl),
        width: width,
        height: height,
      );
    }

    // external（YouTube 等第三方嵌入）没有 twimg 直链，跳过
    return null;
  }

  /// 解析 vxtwitter 的 `media_extended` 单条（兜底数据源，字段形状与 FxTwitter 不同）。
  static MediaAsset? fromVxItem(Map<String, dynamic> item, int index) {
    final type = (item['type']?.toString() ?? 'image').toLowerCase();
    final rawUrl = item['url']?.toString() ?? '';
    if (rawUrl.isEmpty) return null;

    final size = item['size'];
    int? width;
    int? height;
    if (size is Map) {
      width = (size['width'] as num?)?.toInt();
      height = (size['height'] as num?)?.toInt();
    }
    final id = item['id_str']?.toString() ?? item['id']?.toString() ?? 'vx$index';
    final thumb = item['thumbnail_url']?.toString();
    final durationMs = (item['duration_millis'] as num?)?.toDouble();

    if (type == 'video' || type == 'gif') {
      final lower = rawUrl.toLowerCase();
      if (!lower.contains('.mp4')) return null; // 跳过 m3u8 等无法直连的格式
      return MediaAsset(
        id: id.isEmpty ? 'vx$index' : id,
        kind: type == 'gif' ? MediaKind.gif : MediaKind.video,
        url: rawUrl,
        thumbnailUrl: thumb,
        width: width,
        height: height,
        duration: durationMs == null ? null : durationMs / 1000,
        variants: [MediaVariant(url: rawUrl, bitrate: 0, container: 'mp4', width: width, height: height)],
      );
    }
    if (type == 'image') {
      if (!rawUrl.contains('twimg.com')) return null;
      return MediaAsset(
        id: id.isEmpty ? 'vx$index' : id,
        kind: MediaKind.photo,
        url: ensureOriginalPhoto(rawUrl),
        thumbnailUrl: thumb,
        width: width,
        height: height,
      );
    }
    return null;
  }

  /// 从 media 对象里按原始顺序提取全部媒体。
  static List<MediaAsset> fromMediaMap(Map<String, dynamic>? media) {
    if (media == null) return const [];
    final rawItems = media['all'];
    final list = rawItems is List
        ? rawItems
        : <dynamic>[...(media['photos'] as List? ?? []), ...(media['videos'] as List? ?? [])];

    final assets = <MediaAsset>[];
    for (final raw in list) {
      if (raw is! Map) continue;
      final asset = fromRaw(Map<String, dynamic>.from(raw));
      if (asset != null) assets.add(asset);
    }
    return assets;
  }
}
