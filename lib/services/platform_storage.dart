import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// 保存目标。
/// - 桌面 / iOS：直接写 [displayPath] 指向的文件系统目录；
/// - Android：受分区存储限制，`/storage/emulated/0/Download` 等公共目录不能直接用 File 写入：
///   * [treeUri] 为空 → 下载完成后通过 MediaStore 写入公共「下载/XMediaDownloader」；
///   * [treeUri] 非空 → 用户经系统文件夹选择器授权的任意目录（SAF 目录树），完成后导出到该目录。
class SaveLocation {
  final String displayPath;
  final String? treeUri;

  const SaveLocation({required this.displayPath, this.treeUri});

  bool get isAndroidTree => treeUri != null;

  @override
  String toString() => 'SaveLocation($displayPath${isAndroidTree ? ', tree' : ''})';
}

/// 各端默认下载目录、目录选择与 Android 导出逻辑。
class PlatformStorage {
  static const MethodChannel _channel = MethodChannel('xmedia/storage');
  static const String androidSubDir = 'XMediaDownloader';
  static const String _prefsFile = 'selected_tree.txt';

  // ---------------------------------------------------------------------------
  // 默认保存位置
  // ---------------------------------------------------------------------------

  static Future<SaveLocation> defaultSaveLocation() async {
    if (Platform.isAndroid) {
      // MediaStore 默认写入公共下载目录；路径仅用于界面展示
      var label = '/storage/emulated/0/Download/$androidSubDir';
      try {
        final res = await _channel.invokeMethod<String>(
          'defaultDownloadsLabel',
          {'subDir': androidSubDir},
        );
        if (res != null && res.isNotEmpty) label = res;
      } catch (_) {}
      return SaveLocation(displayPath: label);
    }
    try {
      return SaveLocation(displayPath: await defaultDownloadDirectory());
    } catch (_) {
      // 测试环境或无插件环境下的兜底显示
      return const SaveLocation(displayPath: 'Downloads/XMediaDownloader');
    }
  }

  /// 桌面与 iOS 的默认目录（桌面写系统下载目录，iOS 写 App 沙盒文档目录）。
  static Future<String> defaultDownloadDirectory() async {
    if (Platform.isWindows || Platform.isMacOS || Platform.isLinux) {
      try {
        final downloads = await getDownloadsDirectory();
        if (downloads != null) return p.join(downloads.path, 'XMediaDownloader');
      } catch (_) {}
      final docs = await getApplicationDocumentsDirectory();
      return p.join(docs.path, 'XMediaDownloader');
    }
    // iOS：写入 App 沙盒文档目录
    final docs = await getApplicationDocumentsDirectory();
    return p.join(docs.path, 'XMediaDownloader');
  }

  /// Android 下载暂存目录：App 专属外部目录（免权限），导出到目标目录后再清理。
  static Future<String> androidStagingDirectory() async {
    final ext = await getExternalStorageDirectory();
    final base = ext?.path ?? (await getApplicationDocumentsDirectory()).path;
    final dir = Directory(p.join(base, 'staging'));
    if (!dir.existsSync()) dir.createSync(recursive: true);
    return dir.path;
  }

  // ---------------------------------------------------------------------------
  // 目录选择
  // ---------------------------------------------------------------------------

  /// 返回用户选择的目录；取消或不支持时返回 null。
  static Future<SaveLocation?> pickDirectory() async {
    if (Platform.isIOS) return null;

    if (Platform.isAndroid) {
      try {
        // Android 走原生 ACTION_OPEN_DOCUMENT_TREE（能选任意文件夹，由系统授权读写）
        final res = await _channel.invokeMapMethod<String, dynamic>('pickDirectory');
        if (res == null) return null;
        final uri = res['uri']?.toString();
        if (uri == null || uri.isEmpty) return null;
        final path = res['path']?.toString();
        return SaveLocation(
          displayPath: (path != null && path.isNotEmpty) ? path : '已授权文件夹',
          treeUri: uri,
        );
      } catch (_) {
        return null;
      }
    }

    try {
      final uri = await FilePicker.pickDirectory(dialogTitle: '选择媒体保存目录');
      if (uri == null) return null;
      // Windows/macOS/Linux 返回 file:// URI
      return SaveLocation(displayPath: uri.scheme == 'file' ? uri.toFilePath() : uri.toString());
    } catch (_) {
      return null;
    }
  }

  // ---------------------------------------------------------------------------
  // Android 目录选择持久化（记住上次授权的 SAF 目录，重启后仍可用）
  // ---------------------------------------------------------------------------

  static Future<void> persistTreeSelection(SaveLocation location) async {
    if (!Platform.isAndroid) return;
    try {
      final dir = await getApplicationSupportDirectory();
      final f = File(p.join(dir.path, _prefsFile));
      if (location.treeUri == null) {
        if (f.existsSync()) f.deleteSync();
        return;
      }
      f.writeAsStringSync('${location.treeUri}\n${location.displayPath}');
    } catch (_) {}
  }

  static Future<SaveLocation?> loadTreeSelection() async {
    if (!Platform.isAndroid) return null;
    try {
      final dir = await getApplicationSupportDirectory();
      final f = File(p.join(dir.path, _prefsFile));
      if (!f.existsSync()) return null;
      final lines = f.readAsLinesSync();
      if (lines.length < 2 || lines[0].trim().isEmpty) return null;
      return SaveLocation(displayPath: lines[1].trim(), treeUri: lines[0].trim());
    } catch (_) {
      return null;
    }
  }

  // ---------------------------------------------------------------------------
  // Android 导出：暂存文件 → 用户目录（MediaStore 或 SAF）
  // ---------------------------------------------------------------------------

  static String mimeForFile(String fileName) {
    final ext = p.extension(fileName).toLowerCase();
    return switch (ext) {
      '.mp4' || '.m4v' => 'video/mp4',
      '.jpg' || '.jpeg' => 'image/jpeg',
      '.png' => 'image/png',
      '.webp' => 'image/webp',
      '.gif' => 'image/gif',
      _ => 'application/octet-stream',
    };
  }

  /// 把下载完成的暂存文件导出到 Android 目标保存位置，返回实际保存位置描述。
  static Future<String> exportOnAndroid({
    required String sourcePath,
    required String fileName,
    required SaveLocation target,
  }) async {
    final mime = mimeForFile(fileName);
    if (target.treeUri != null) {
      final res = await _channel.invokeMethod<String>('exportToTree', {
        'treeUri': target.treeUri,
        'sourcePath': sourcePath,
        'name': fileName,
        'mime': mime,
      });
      return res ?? target.displayPath;
    }
    final res = await _channel.invokeMethod<String>('saveToDownloads', {
      'sourcePath': sourcePath,
      'name': fileName,
      'mime': mime,
      'subDir': androidSubDir,
    });
    return res ?? target.displayPath;
  }
}
