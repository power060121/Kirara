import 'package:flutter_test/flutter_test.dart';
import 'package:kirara/core/models.dart';
import 'package:kirara/ui/task_board.dart';
import 'package:kirara/ui/tasks_page.dart';
import 'package:material_ui/material_ui.dart';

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
  testWidgets('下载任务页：实时展示进度、可取消、结束后可清除列表', (WidgetTester tester) async {
    final board = DownloadTaskBoard();
    board.begin([_job('111_01_img_a.jpg'), _job('222_01_img_b.jpg')]);
    final first = board.tasks[0]
      ..status = DownloadStatus.downloading
      ..received = 500
      ..total = 1000;
    final second = board.tasks[1]
      ..status = DownloadStatus.downloading
      ..received = 0
      ..total = 1000;
    board.update(first);
    board.update(second);

    await tester.pumpWidget(MaterialApp(home: DownloadTasksPage(board: board)));
    await tester.pump();

    // 标题、文件名、单文件进度、总进度（500/2000 = 25%）与计数
    expect(find.text('下载任务'), findsOneWidget);
    expect(find.textContaining('111_01_img_a.jpg'), findsOneWidget);
    expect(find.textContaining('222_01_img_b.jpg'), findsOneWidget);
    expect(find.textContaining('500 B / 1000 B · 50%'), findsOneWidget);
    expect(find.text('25%'), findsOneWidget); // 总进度
    expect(find.text('50%'), findsOneWidget); // 第一个文件
    expect(find.text('正在下载 0/2'), findsOneWidget);
    expect(find.text('完成 0'), findsOneWidget);
    expect(find.text('共 2'), findsOneWidget);
    expect(find.text('取消下载'), findsOneWidget);

    // 任务继续推进时页面实时刷新（无需重建整页）
    first.received = 1000;
    first.status = DownloadStatus.done;
    second.received = 500;
    board.update(first);
    board.update(second);
    await tester.pump();
    expect(find.textContaining('已完成 · 1000 B'), findsOneWidget);
    expect(find.text('75%'), findsOneWidget); // 1500/2000

    // 取消下载
    await tester.tap(find.text('取消下载'));
    await tester.pump();
    expect(board.cancelRequested, isTrue);
    expect(find.text('正在取消...'), findsOneWidget);

    // 结束：第二个任务失败，显示总结、错误原因与清除列表按钮
    second
      ..status = DownloadStatus.failed
      ..error = 'HTTP 403 Forbidden';
    board.finish([first, second], summary: '下载结束：成功 1 / 2，失败 1。');
    await tester.pump();
    expect(find.textContaining('下载结束：成功 1 / 2，失败 1'), findsOneWidget);
    expect(find.textContaining('失败 · HTTP 403 Forbidden'), findsOneWidget);
    expect(find.text('取消下载'), findsNothing);
    expect(find.text('清除列表'), findsOneWidget);

    await tester.tap(find.text('清除列表'));
    await tester.pump();
    expect(find.text('暂无下载任务'), findsOneWidget);

    // 卸载页面后再释放看板，避免 ListenableBuilder 向已销毁对象解绑
    await tester.pumpWidget(const SizedBox());
    board.dispose();
  });

  testWidgets('下载任务页：空状态', (WidgetTester tester) async {
    final board = DownloadTaskBoard();
    await tester.pumpWidget(MaterialApp(home: DownloadTasksPage(board: board)));
    expect(find.text('暂无下载任务'), findsOneWidget);
    expect(find.text('清除列表'), findsNothing);

    await tester.pumpWidget(const SizedBox());
    board.dispose();
  });
}
