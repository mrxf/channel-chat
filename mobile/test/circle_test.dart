// 多圈子端到端：真实中继服务器（server/index.js，支持 multi）
//   - 账号派生稳定、圈子号规范化
//   - 一个账号同时在两个圈子（共用一条连接），私信互不串
//   - 同账号在同圈子成员 ID 固定，跨圈子不同；圈子名经 hello 同步
//   flutter test test/circle_test.dart
import 'dart:io';
import 'dart:math';

import 'package:agent_mobile/chat/chat_controller.dart';
import 'package:agent_mobile/chat/models.dart';
import 'package:agent_mobile/circle/circle_hub.dart';
import 'package:agent_mobile/circle/identity.dart';
import 'package:agent_mobile/core/prefs.dart';
import 'package:flutter_test/flutter_test.dart' hide group;
import 'package:shared_preferences/shared_preferences.dart';

Future<void> waitFor(bool Function() cond, String what, {Duration timeout = const Duration(seconds: 15)}) async {
  final end = DateTime.now().add(timeout);
  while (!cond()) {
    if (DateTime.now().isAfter(end)) fail('timeout waiting for $what');
    await Future<void>.delayed(const Duration(milliseconds: 50));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;

  late Process server;
  final port = 19000 + Random().nextInt(1000);

  setUpAll(() async {
    server = await Process.start('node', ['../server/index.js', '--port', '$port', '--no-discovery', '--quiet']);
    await Future<void>.delayed(const Duration(milliseconds: 800));
  });
  tearDownAll(() => server.kill());

  test('identity', () {
    final k1 = deriveAccountKeySync(' Alice ', 'pässword');
    final k2 = deriveAccountKeySync('alice', 'pässword');
    expect(k1, k2);
    expect(userIdOf(k1).length, 5);
    expect(userIdOf(deriveAccountKeySync('alice', 'other')), isNot(userIdOf(k1)));
    expect(circleCid(k1, 'a' * 64), isNot(circleCid(k1, 'b' * 64)));
    final code = newCircleCode();
    expect(isCircleCode(code), isTrue);
    expect(normalizeCircleCode(code.toLowerCase().replaceAll('-', ' ')), code);
    expect(normalizeCircleCode('old passphrase'), 'old passphrase');
  });

  test('one account, two circles, isolated DMs', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await Prefs.load();
    final server0 = '127.0.0.1:$port';
    final a = CircleHub(prefs, muxScope: 'a'), b = CircleHub(prefs, muxScope: 'b'), c = CircleHub(prefs, muxScope: 'c');
    await a.signIn(server: server0, username: 'alice', password: 'secret-a');
    await b.signIn(server: server0, username: 'bob', password: 'secret-b');
    await c.signIn(server: server0, username: 'carol', password: 'secret-c');

    final work = await a.create(name: '读书会', nick: '小A');
    final home = await a.create(name: '家里', nick: '阿丽');
    expect(a.circles.length, 2);
    expect(work.chat.cid, isNot(home.chat.cid));

    final bw = await b.join(code: work.code.toLowerCase(), nick: 'B');
    final ch = await c.join(code: home.code, nick: 'C');

    await waitFor(() => work.chat.onlineMembers.length == 1 && home.chat.onlineMembers.length == 1, 'members');
    // 圈子名经 hello/hi 同步给后加入的人
    await waitFor(() => bw.name == '读书会' && ch.name == '家里', 'circle name sync');
    // 别人看到的是本圈昵称，且看不到另一个圈子的人
    expect(bw.chat.onlineMembers.single.name, '小A');
    expect(ch.chat.onlineMembers.single.name, '阿丽');
    expect(bw.chat.onlineMembers.single.cid, work.chat.cid);

    // 私信：A 在 work 里私聊 B
    bw.chat.viewing = false;
    work.chat.switchConv(dmConv(bw.chat.cid));
    expect(work.chat.sendText('只给 B'), isTrue);
    await waitFor(() => bw.chat.unreadIn(dmConv(work.chat.cid)) == 1, 'B got dm');
    expect(ch.chat.items.where((i) => !i.mine && i.kind == ItemKind.msg), isEmpty);
    expect(b.unreadTotal, 1);

    // 推荐卡片：发到群聊，对方收到带书元数据和书主 ID 的卡片（字段与桌面端一致）
    final meta = {'id': '0123456789abcdef', 'title': '测试书', 'intro': '', 'words': 1200, 'ch': 3, 'cover': 2, 'fmt': 'txt', 'size': 3000, 'kind': 'book'};
    expect(work.chat.sendCard(group, {'k': 'book', 'meta': meta, 'owner': work.chat.cid}, '推荐一本书《测试书》'), isTrue);
    await waitFor(() => bw.chat.items.any((i) => i.card != null), 'B got card');
    final got = bw.chat.items.firstWhere((i) => i.card != null);
    expect(got.card!['owner'], work.chat.cid);
    expect((got.card!['meta'] as Map)['title'], '测试书');
    expect(got.text, '推荐一本书《测试书》');
    // 伪造的书主 ID 会被丢掉，只剩文字
    expect(work.chat.sendCard(group, {'k': 'book', 'meta': meta, 'owner': 'not-a-cid'}, 'x'), isTrue);
    await waitFor(() => bw.chat.items.any((i) => i.text == 'x'), 'B got bad card');
    expect(bw.chat.items.firstWhere((i) => i.text == 'x').card, isNull);

    // 改昵称：对方立即看到
    await a.setNick(work, '新昵称');
    await waitFor(() => bw.chat.onlineMembers.single.name == '新昵称', 'nick update');

    // 退出一个圈子不影响另一个
    await a.leave(home);
    await waitFor(() => ch.chat.onlineMembers.isEmpty, 'left home');
    expect(work.chat.conn, ConnState.online);
    expect(bw.chat.onlineMembers.length, 1);

    // 同账号重新加入：圈内身份不变
    final again = await a.join(code: home.code, nick: '阿丽');
    await waitFor(() => ch.chat.onlineMembers.length == 1, 'rejoin');
    expect(ch.chat.onlineMembers.single.cid, again.chat.cid);

    for (final h in [a, b, c]) {
      h.dispose();
    }
  }, timeout: const Timeout(Duration(seconds: 60)));
}
