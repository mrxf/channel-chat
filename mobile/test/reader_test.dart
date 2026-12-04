// 阅读页：呼出菜单、三种翻页方式、跨章翻页、换字号后重新分页（假数据）
import 'package:agent_mobile/chat/chat_controller.dart';
import 'package:agent_mobile/core/prefs.dart';
import 'package:agent_mobile/shelf/book.dart';
import 'package:agent_mobile/shelf/book_page.dart';
import 'package:agent_mobile/shelf/shelf_hub.dart';
import 'package:agent_mobile/ui/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeHub extends ShelfHub {
  _FakeHub(super.chat, this.text);
  final String text;
  @override
  Future<String?> localText(String id) async => text;
}

void main() {
  final text = [
    for (var c = 1; c <= 3; c++) ...['第$c章 测试', for (var i = 0; i < 40; i++) '这是第$c章第$i段，内容写得长一些，用来测试分页和滚动能不能正常工作，还有阅读位置能不能记住。'],
  ].join('\n');
  final meta = BookMeta(id: '0123456789abcdef', title: '一本书名很长很长很长很长的测试小说', intro: '', words: 9000, chapters: 3, cover: 0, fmt: 'txt', size: 9000, kind: 'book');

  Future<(Prefs, Widget)> setup(String mode) async {
    SharedPreferences.setMockInitialValues({'readerMode': mode});
    final prefs = await Prefs.load();
    final hub = _FakeHub(ChatController(prefs), text);
    return (prefs, MaterialApp(theme: buildTheme(Brightness.light), home: BookPage(hub: hub, prefs: prefs, meta: meta, ownerName: '我')));
  }

  testWidgets('tap shows menu with full title', (t) async {
    t.view.physicalSize = const Size(1080, 2340);
    t.view.devicePixelRatio = 3;
    final (_, app) = await setup('scroll');
    await t.pumpWidget(app);
    await t.pumpAndSettle();
    expect(find.text('目录').hitTestable(), findsNothing);
    await t.tapAt(const Offset(180, 400));
    await t.pumpAndSettle();
    expect(find.text('目录').hitTestable(), findsOneWidget);
    expect(find.text('翻页'), findsOneWidget);
    expect(find.text(meta.title), findsOneWidget);
    await t.tap(find.text('翻页'));
    await t.pumpAndSettle();
    expect(find.text('仿真翻书'), findsOneWidget);
  });

  for (final mode in ['slide', 'flip']) {
    testWidgets('$mode: paginate, tap/drag to turn, cross chapter', (t) async {
      t.view.physicalSize = const Size(1080, 2340);
      t.view.devicePixelRatio = 3;
      final (prefs, app) = await setup(mode);
      await t.pumpWidget(app);
      await t.pumpAndSettle();
      final first = find.textContaining(RegExp(r'^1 / \d+$'));
      expect(first, findsOneWidget);
      final total = int.parse((t.widget<Text>(first).data!).split('/').last.trim());
      expect(total, greaterThan(1));
      // 点右侧翻到下一页
      await t.tapAt(const Offset(340, 400));
      await t.pumpAndSettle();
      expect(find.text('2 / $total'), findsOneWidget);
      // 向右拖回上一页
      await t.dragFrom(const Offset(100, 400), const Offset(250, 0));
      await t.pumpAndSettle();
      expect(find.text('1 / $total'), findsOneWidget);
      // 一直翻到下一章
      for (var i = 0; i < total; i++) {
        await t.tapAt(const Offset(340, 400));
        await t.pumpAndSettle();
      }
      expect(prefs.bookChapter(meta.id), 1);
      expect(find.text('第2章 测试'), findsWidgets);
    });
  }

  testWidgets('scroll: swipe up flows into next chapters and tracks chapter', (t) async {
    t.view.physicalSize = const Size(1080, 2340);
    t.view.devicePixelRatio = 3;
    final (prefs, app) = await setup('scroll');
    await t.pumpWidget(app);
    await t.pumpAndSettle();
    for (var i = 0; i < 80 && prefs.bookChapter(meta.id) < 2; i++) {
      await t.fling(find.byType(CustomScrollView), const Offset(0, -500), 2500);
      await t.pumpAndSettle();
    }
    expect(prefs.bookChapter(meta.id), 2);
    expect(find.textContaining('第3章'), findsWidgets);
  });

  testWidgets('scroll: restores into middle chapter', (t) async {
    t.view.physicalSize = const Size(1080, 2340);
    t.view.devicePixelRatio = 3;
    SharedPreferences.setMockInitialValues({'readerMode': 'scroll'});
    final prefs = await Prefs.load();
    await prefs.setBookChapter(meta.id, 1);
    await prefs.setBookFrac(meta.id, 0.5);
    final hub = _FakeHub(ChatController(prefs), text);
    await t.pumpWidget(MaterialApp(theme: buildTheme(Brightness.light), home: BookPage(hub: hub, prefs: prefs, meta: meta, ownerName: '我')));
    await t.pumpAndSettle();
    expect(find.textContaining('这是第2章'), findsWidgets);
    for (var i = 0; i < 60 && prefs.bookChapter(meta.id) < 2; i++) {
      await t.fling(find.byType(CustomScrollView), const Offset(0, -500), 2500);
      await t.pumpAndSettle();
    }
    expect(prefs.bookChapter(meta.id), 2);
  });
}
