// 核心领域模型：被 Flutter UI 与纯 Dart CLI 共用，不依赖 Flutter SDK。

enum MediaKind { photo, video, gif }

enum DownloadStatus { queued, downloading, done, failed, canceled }

/// 视频/动图的一个可下载转码档位。
class MediaVariant {
  final String url;
  final int bitrate;
  final String container;
  final String? codec;
  final int? width;
  final int? height;

  const MediaVariant({
    required this.url,
    required this.bitrate,
    required this.container,
    this.codec,
    this.width,
    this.height,
  });

  bool get isDirectMp4 => container.toLowerCase() == 'mp4' && url.toLowerCase().contains('.mp4');
}

/// 一条推文里的单个媒体文件（已选定最优直链）。
class MediaAsset {
  final String id;
  final MediaKind kind;
  final String url;
  final String? thumbnailUrl;
  final int? width;
  final int? height;
  final double? duration;
  final List<MediaVariant> variants;

  const MediaAsset({
    required this.id,
    required this.kind,
    required this.url,
    this.thumbnailUrl,
    this.width,
    this.height,
    this.duration,
    this.variants = const [],
  });

  String get extension {
    if (kind == MediaKind.video || kind == MediaKind.gif) return 'mp4';
    final path = Uri.tryParse(url)?.path.toLowerCase() ?? '';
    if (path.endsWith('.png')) return 'png';
    if (path.endsWith('.webp')) return 'webp';
    return 'jpg';
  }

  /// 生成安全、可排序、不冲突的文件名。
  String fileName(String tweetId, int index) {
    final safeId = id.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '').substring(0, id.length > 12 ? 12 : id.length);
    final tag = kind == MediaKind.photo ? 'img' : (kind == MediaKind.gif ? 'gif' : 'vid');
    return '${tweetId}_${index.toString().padLeft(2, '0')}_${tag}_$safeId.$extension';
  }
}

/// 解析后的推文元数据 + 媒体列表。
class ParsedTweet {
  final String id;
  final String url;
  final String authorHandle;
  final String authorName;
  final String text;
  final List<MediaAsset> media;

  const ParsedTweet({
    required this.id,
    required this.url,
    required this.authorHandle,
    required this.authorName,
    required this.text,
    required this.media,
  });

  bool get hasMedia => media.isNotEmpty;
}

/// 单个下载任务描述。
class DownloadJob {
  final String tweetId;
  final int index;
  final MediaAsset asset;
  final String targetPath;

  const DownloadJob({
    required this.tweetId,
    required this.index,
    required this.asset,
    required this.targetPath,
  });
}

/// 下载任务的实时状态快照。
class DownloadTask {
  final DownloadJob job;
  DownloadStatus status;
  int received;
  int? total;
  String? error;

  DownloadTask(this.job, {this.status = DownloadStatus.queued, this.received = 0, this.total, this.error});

  double get progress {
    if (status == DownloadStatus.done) return 1.0;
    if (total == null || total! <= 0) return 0.0;
    return (received / total!).clamp(0.0, 1.0);
  }
}
