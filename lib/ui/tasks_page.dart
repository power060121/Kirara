import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../core/models.dart';
import 'task_board.dart';

/// 把字节数格式化为便于阅读的 KB / MB。
String formatBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
  return '${(bytes / 1024 / 1024).toStringAsFixed(2)} MB';
}

/// 下载进度总览卡片：阶段/总结文案、总进度条、完成/失败/取消计数与取消按钮。
/// 首页内嵌进度区与「下载任务」页共用同一组件，数据都来自 [DownloadTaskBoard]。
class DownloadBoardSummary extends StatelessWidget {
  final DownloadTaskBoard board;

  const DownloadBoardSummary({super.key, required this.board});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final active = board.isDownloading;
    final double? progress = active
        ? board.progress
        : (board.total == 0 ? 0.0 : board.finishedCount / board.total);
    final headline = active
        ? (board.phase.isNotEmpty
            ? board.phase
            : '正在下载 ${board.finishedCount}/${board.total}')
        : (board.summary.isNotEmpty
            ? board.summary
            : '已结束 ${board.finishedCount}/${board.total}');

    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                if (active)
                  const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                else
                  Icon(
                    board.failedCount > 0 ? Icons.error_outline : Icons.task_alt,
                    size: 18,
                    color: board.failedCount > 0 ? scheme.error : scheme.primary,
                  ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    headline,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleSmall,
                  ),
                ),
                if (progress != null) ...[
                  const SizedBox(width: 8),
                  Text(
                    '${(progress * 100).round()}%',
                    style: theme.textTheme.titleSmall?.copyWith(
                      color: scheme.primary,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 10),
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(
                value: active ? board.progress : progress,
                minHeight: 8,
                backgroundColor: scheme.surfaceContainerHighest,
              ),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                _CountPill(label: '完成', count: board.doneCount, color: scheme.primary),
                _CountPill(label: '失败', count: board.failedCount, color: scheme.error),
                if (board.canceledCount > 0)
                  _CountPill(label: '取消', count: board.canceledCount, color: scheme.outline),
                _CountPill(label: '共', count: board.total, color: scheme.outline),
                if (active)
                  OutlinedButton.icon(
                    onPressed: board.cancelRequested ? null : board.requestCancel,
                    icon: const Icon(Icons.cancel, size: 18),
                    label: Text(board.cancelRequested ? '正在取消...' : '取消下载'),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _CountPill extends StatelessWidget {
  final String label;
  final int count;
  final Color color;

  const _CountPill({required this.label, required this.count, required this.color});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(
        '$label $count',
        style: Theme.of(context).textTheme.labelMedium?.copyWith(color: color),
      ),
    );
  }
}

/// 单个下载任务行：文件名、状态文案、进度条、状态图标。
class DownloadTaskTile extends StatelessWidget {
  final DownloadTask task;

  /// 列表序号（从 1 开始）；为 null 时不显示序号。
  final int? index;

  /// 紧凑模式（首页内嵌进度区使用）。
  final bool dense;

  const DownloadTaskTile({super.key, required this.task, this.index, this.dense = false});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final name = p.basename(task.job.targetPath);
    final title = index == null ? name : '$index. $name';

    IconData icon;
    Color? iconColor;
    String subtitle;
    Color? subtitleColor;
    double? barValue;

    switch (task.status) {
      case DownloadStatus.queued:
        icon = Icons.schedule;
        subtitle = '排队中';
        barValue = 0;
      case DownloadStatus.downloading:
        icon = Icons.downloading;
        final known = task.total != null && task.total! > 0;
        subtitle = '${formatBytes(task.received)} / ${known ? formatBytes(task.total!) : '大小未知'}'
            '${known ? ' · ${(task.progress * 100).round()}%' : ''}';
        // 大小未知时传 null，显示不定进度条
        barValue = known ? task.progress : null;
      case DownloadStatus.done:
        icon = Icons.check_circle;
        iconColor = Colors.green;
        subtitle = '已完成 · ${formatBytes(task.received)}';
      case DownloadStatus.failed:
        icon = Icons.error;
        iconColor = scheme.error;
        subtitle = '失败 · ${task.error ?? '未知错误'}';
        subtitleColor = scheme.error;
      case DownloadStatus.canceled:
        icon = Icons.cancel;
        iconColor = scheme.outline;
        subtitle = '已取消';
        subtitleColor = scheme.outline;
    }

    final showBar = task.status == DownloadStatus.downloading || task.status == DownloadStatus.queued;
    final receivedPct = (task.total != null && task.total! > 0)
        ? '${(task.progress * 100).round()}%'
        : null;

    return ListTile(
      dense: dense,
      title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            subtitle,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: subtitleColor == null ? null : TextStyle(color: subtitleColor),
          ),
          if (showBar) ...[
            const SizedBox(height: 2),
            LinearProgressIndicator(value: barValue, minHeight: 3),
          ],
        ],
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (task.status == DownloadStatus.downloading && receivedPct != null) ...[
            Text(
              receivedPct,
              style: theme.textTheme.labelMedium?.copyWith(
                color: scheme.primary,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
            const SizedBox(width: 8),
          ],
          Icon(icon, color: iconColor),
        ],
      ),
    );
  }
}

/// 下载任务页：集中展示当前批次的全部任务与实时进度，支持取消下载、结束后清除列表。
/// 页面直接监听 [board]，即使首页输入框被清空，这里仍能看到完整进度。
class DownloadTasksPage extends StatelessWidget {
  final DownloadTaskBoard board;

  const DownloadTasksPage({super.key, required this.board});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListenableBuilder(
      listenable: board,
      builder: (context, _) {
        final tasks = board.tasks;
        return Scaffold(
          appBar: AppBar(
            title: const Text('下载任务'),
            actions: [
              if (!board.isDownloading && tasks.isNotEmpty)
                TextButton.icon(
                  onPressed: board.clearIfIdle,
                  icon: const Icon(Icons.clear_all, size: 18),
                  label: const Text('清除列表'),
                ),
            ],
          ),
          body: tasks.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(32),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.download_done, size: 56, color: theme.colorScheme.outline),
                        const SizedBox(height: 12),
                        Text('暂无下载任务', style: theme.textTheme.titleMedium),
                        const SizedBox(height: 6),
                        Text(
                          '在首页解析并勾选媒体后点「下载选中」，这里会实时显示每个文件的下载进度。',
                          textAlign: TextAlign.center,
                          style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.outline),
                        ),
                      ],
                    ),
                  ),
                )
              : Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 1040),
                    child: ListView(
                      padding: const EdgeInsets.all(16),
                      children: [
                        DownloadBoardSummary(board: board),
                        if (board.isDownloading) ...[
                          const SizedBox(height: 8),
                          Text(
                            '下载任务在后台继续进行；即使回到首页清空输入框，也不会中断或丢失这里的进度。',
                            style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.outline),
                          ),
                        ],
                        const SizedBox(height: 12),
                        Card(
                          clipBehavior: Clip.antiAlias,
                          child: Column(
                            children: [
                              for (var i = 0; i < tasks.length; i++)
                                DownloadTaskTile(task: tasks[i], index: i + 1),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
        );
      },
    );
  }
}
