import 'dart:async';
import 'dart:io';

import 'package:http/http.dart' as http;

/// 下载更新包到 [destPath]：流式写 `.part` 后原子重命名，校验 0 字节与 HTML 错误页。
/// [onProgress] 参数为 0~1 的进度（总长度未知时为 null），按时间节流回调。
Future<File> downloadUpdateFile({
  required String url,
  required String destPath,
  required void Function(double? progress) onProgress,
  http.Client? client,
  Duration timeout = const Duration(seconds: 30),
  Duration idleTimeout = const Duration(seconds: 60),
}) async {
  final ownClient = client == null;
  final c = client ?? http.Client();
  try {
    final uri = Uri.parse(url);
    final req = http.Request('GET', uri);
    req.headers.addAll(const {
      'User-Agent': 'XMediaDownloader',
      'Accept': '*/*',
    });
    final http.StreamedResponse resp;
    try {
      resp = await c.send(req).timeout(timeout);
    } on TimeoutException {
      throw Exception('下载更新包超时，请检查网络后重试');
    }
    if (resp.statusCode != 200) {
      throw Exception('下载更新包失败（HTTP ${resp.statusCode}）');
    }
    final ct = (resp.headers['content-type'] ?? '').toLowerCase();
    if (ct.contains('text/html') || ct.contains('application/json')) {
      throw Exception('更新地址返回的不是安装包（Content-Type: $ct）');
    }
    final expected = int.tryParse(resp.headers['content-length'] ?? '');
    final partFile = File('$destPath.part');
    await partFile.parent.create(recursive: true);
    if (partFile.existsSync()) await partFile.delete();

    final sink = partFile.openWrite();
    var received = 0;
    var lastReport = DateTime.fromMillisecondsSinceEpoch(0);
    Object? failure;
    try {
      await for (final chunk in resp.stream.timeout(idleTimeout)) {
        sink.add(chunk);
        received += chunk.length;
        final now = DateTime.now();
        if (now.difference(lastReport).inMilliseconds >= 150) {
          lastReport = now;
          onProgress(expected != null && expected > 0 ? (received / expected).clamp(0.0, 1.0) : null);
        }
      }
    } catch (e) {
      failure = e is TimeoutException ? Exception('下载更新包中断（长时间无数据）') : e;
    } finally {
      await sink.close().catchError((_) {});
    }
    if (failure != null) {
      if (partFile.existsSync()) await partFile.delete();
      throw failure;
    }

    if (received == 0) {
      if (partFile.existsSync()) await partFile.delete();
      throw Exception('更新包为空（0 字节）');
    }
    if (expected != null && expected > 0 && received < expected) {
      if (partFile.existsSync()) await partFile.delete();
      throw Exception('更新包不完整：期望 $expected 字节，实际 $received 字节');
    }
    final dest = File(destPath);
    if (dest.existsSync()) await dest.delete();
    await partFile.rename(destPath);
    onProgress(1.0);
    return dest;
  } finally {
    if (ownClient) c.close();
  }
}
