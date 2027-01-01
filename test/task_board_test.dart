import 'package:flutter_test/flutter_test.dart';
import 'package:kirara/core/models.dart';
import 'package:kirara/ui/task_board.dart';

DownloadJob _job(String name, {String tweetId = '100', int index = 1}) => DownloadJob(
      tweetId: tweetId,
      index: index,
      asset: MediaAsset(
        id: name,
        kind: MediaKind.photo,
        url: 'https://pbs.twimg.com/media/$name?format=jpg&name=orig',
      ),
      targetPath: '/tmp/downloads/$name',
    );

void main() {
  group('DownloadTaskBoard', () {
    test('begin 建立排队任务并进入下载中', () {
      final board = DownloadTaskBoard();
      board.begin([_job('a.jpg'), _job('b.jpg')]);

      expect(board.isDownloading, isTrue);
      expect(board.hasTasks, isTrue);
      expect(board.total, 2);
      expect(board.tasks.every((t) => t.status == DownloadStatus.queued), isTrue);
      expect(board.activeCount, 2);
      expect(board.finishedCount, 0);
      expect(board.badgeCount, 2);
      expect(board.cancelRequested, isFalse);
      board.dispose();
    });

    test('update 按 targetPath 替换任务；终态立即通知', () {
      final board = DownloadTaskBoard();
      board.begin([_job('a.jpg'), _job('b.jpg')]);
      var notified = 0;
      board.addListener(() => notified++);

      final running = board.tasks[1]
        ..status = DownloadStatus.downloading
        ..received = 50
        ..total = 100;
      board.update(running);
      expect(board.tasks[1].status, DownloadStatus.downloading);
      expect(board.tasks[1].received, 50);
      expect(board.badgeCount, 2); // 仍在下载，角标显示未完成数
      expect(board.progress, closeTo(0.5, 1e-9)); // 只有 b 有已知总大小

      // 非终态的进度刷新走节流：begin 刚通知过，这里不会立刻再通知
      expect(notified, 0);

      running
        ..status = DownloadStatus.done
        ..received = 100;
      board.update(running); // 终态强制立即通知（并取消挂起的节流定时器）
      expect(board.doneCount, 1);
      expect(board.finishedCount, 1);
      expect(board.badgeCount, 1);
      expect(notified, 1);
      board.dispose();
    });

    test('未知路径的 update 被忽略', () {
      final board = DownloadTaskBoard();
      board.begin([_job('a.jpg')]);
      var notified = 0;
      board.addListener(() => notified++);
      board.update(DownloadTask(_job('ghost.jpg')));
      expect(board.total, 1);
      expect(notified, 0);
      board.dispose();
    });

    test('进度计算：排队任务不计入、大小未知的进行中任务返回 null', () {
      final board = DownloadTaskBoard();
      board.begin([_job('a.jpg'), _job('b.jpg'), _job('c.jpg')]);

      final a = board.tasks[0]
        ..status = DownloadStatus.done
        ..received = 100
        ..total = 100;
      final b = board.tasks[1]
        ..status = DownloadStatus.downloading
        ..received = 30
        ..total = 100;
      board.update(a);
      board.update(b);
      // c 仍在排队且大小未知，不影响进行中的总进度
      expect(board.progress, closeTo(130 / 200, 1e-9));

      final c = board.tasks[2]
        ..status = DownloadStatus.downloading
        ..received = 1; // total 未知
      board.update(c);
      expect(board.progress, isNull);
      board.dispose();
    });

    test('失败/取消的任务不拉低总进度', () {
      final board = DownloadTaskBoard();
      board.begin([_job('a.jpg'), _job('b.jpg')]);
      final a = board.tasks[0]
        ..status = DownloadStatus.done
        ..received = 100
        ..total = 100;
      final b = board.tasks[1]
        ..status = DownloadStatus.failed
        ..error = 'HTTP 403';
      board.update(a);
      board.update(b);
      expect(board.progress, closeTo(1.0, 1e-9));
      expect(board.failedCount, 1);
      expect(board.doneCount, 1);
      board.dispose();
    });

    test('高频进度更新被节流合并，最终进度不丢', () async {
      final board = DownloadTaskBoard(throttle: const Duration(milliseconds: 60));
      board.begin([_job('v.mp4')]);
      var notified = 0;
      board.addListener(() => notified++);

      final task = board.tasks[0]
        ..status = DownloadStatus.downloading
        ..total = 1000;
      for (var i = 1; i <= 20; i++) {
        task.received = i * 10;
        board.update(task);
      }
      // 20 次高频更新被合并：begin 后节流窗口内一次都不通知
      expect(notified, lessThan(20));
      expect(board.tasks[0].received, 200);

      await Future<void>.delayed(const Duration(milliseconds: 140));
      // 节流窗口结束时只补发一次尾部通知，且读到的是最终进度
      expect(notified, 1);
      expect(board.tasks[0].received, 200);
      board.dispose();
    });

    test('下载进行中 clearIfIdle 拒绝清空；结束后可清空', () {
      final board = DownloadTaskBoard();
      board.begin([_job('a.jpg')]);
      expect(board.clearIfIdle(), isFalse);
      expect(board.hasTasks, isTrue);

      final task = board.tasks[0]
        ..status = DownloadStatus.done
        ..received = 123;
      board.finish([task], summary: '下载结束：成功 1 / 1，失败 0。');
      expect(board.isDownloading, isFalse);
      expect(board.summary, contains('成功 1'));
      expect(board.phase, isEmpty);

      expect(board.clearIfIdle(), isTrue);
      expect(board.hasTasks, isFalse);
      expect(board.summary, isEmpty);
      board.dispose();
    });

    test('requestCancel 仅在下载中生效，新一批任务会重置取消标记', () {
      final board = DownloadTaskBoard();
      board.requestCancel(); // 空闲时无效
      expect(board.cancelRequested, isFalse);

      board.begin([_job('a.jpg')]);
      board.requestCancel();
      expect(board.cancelRequested, isTrue);

      board.begin([_job('b.jpg')]);
      expect(board.cancelRequested, isFalse);
      expect(board.total, 1);
      board.dispose();
    });

    test('setPhase 更新阶段提示并通知；相同内容不重复通知', () {
      final board = DownloadTaskBoard();
      board.begin([_job('a.jpg')]);
      var notified = 0;
      board.addListener(() => notified++);

      board.setPhase('正在保存到 Download/Kirara（1/2）');
      expect(board.phase, '正在保存到 Download/Kirara（1/2）');
      expect(notified, 1);

      board.setPhase('正在保存到 Download/Kirara（1/2）');
      expect(notified, 1);
      board.dispose();
    });

    test('dispose 后延迟通知被取消且不抛异常', () async {
      final board = DownloadTaskBoard(throttle: const Duration(milliseconds: 50));
      board.begin([_job('a.jpg')]);
      final task = board.tasks[0]
        ..status = DownloadStatus.downloading
        ..total = 100;
      board.update(task); // 首次立即通知
      board.update(task); // 进入节流，挂起尾部 Timer
      board.dispose();
      await Future<void>.delayed(const Duration(milliseconds: 90));
      // 能走到这里说明尾部 Timer 已安全取消、没有对已销毁对象 notify
      expect(board.hasTasks, isTrue);
    });
  });
}
