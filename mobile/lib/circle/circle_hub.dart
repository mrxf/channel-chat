// 账号 + 多圈子管理
//
// - 账号：服务器 + 用户名 + 密码，本机派生账号密钥（见 identity.dart），只把派生后的密钥存进 Keystore，不存密码
// - 圈子：每个圈子一个 ChatController，同时在线；同一服务器上的圈子共用一条连接（mux.dart）
// - 每个圈子里的成员 ID 由账号密钥 + 房间 ID 派生：同账号在同圈子里身份稳定，跨圈子不可关联
// - 未读角标、锁屏通知、后台常驻服务、通话占线在这里统一处理（ChatController 的 host 模式）
// - 圈子列表只存在本机（没有服务器数据库），按「账号@服务器」分开保存
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';

import '../chat/chat_controller.dart';
import '../core/crypto.dart';
import '../core/native.dart';
import '../core/prefs.dart';
import 'identity.dart';

const maxCircles = 12;
const _accountKey = 'account.v1';

class Account {
  Account({required this.server, required this.username, required this.key}) : uid = userIdOf(key);
  final String server;
  final String username;
  final Uint8List key;
  final String uid;

  String get storeKey => 'circles.v1:$uid@$server';

  Map<String, dynamic> toJson() => {'server': server, 'username': username, 'key': toHex(key)};

  static Account? fromJson(Object? o) {
    if (o is! Map || o['server'] is! String || o['username'] is! String || o['key'] is! String) return null;
    final hex = o['key'] as String;
    if (!RegExp(r'^[0-9a-f]{64}$').hasMatch(hex)) return null;
    final key = Uint8List.fromList([for (var i = 0; i < 64; i += 2) int.parse(hex.substring(i, i + 2), radix: 16)]);
    return Account(server: o['server'] as String, username: o['username'] as String, key: key);
  }
}

class Circle {
  Circle({required this.code, required this.name, required this.nick, required this.chat, required this.addedAt});
  final String code; // 圈子号（规范形式）或旧版会话口令
  String name;
  String nick;
  final ChatController chat;
  final int addedAt;
  bool connecting = false;
  String? error;

  bool get online => chat.entered;
  String get displayName => name.isNotEmpty ? name : (isCircleCode(code) ? '圈子 ${code.substring(0, 4)}' : '圈子');

  Map<String, dynamic> toJson() => {'code': code, 'name': name, 'nick': nick, 'at': addedAt};
}

class CircleHub extends ChangeNotifier with WidgetsBindingObserver implements CircleHost {
  CircleHub(this.prefs, {this.muxScope = ''}) {
    WidgetsBinding.instance.addObserver(this);
    prefs.addListener(_onPrefs);
  }

  final Prefs prefs;
  final String muxScope;
  Account? account;
  final List<Circle> circles = [];
  bool restoring = false;

  /// 最近打开的圈子：书摊、设置等「单圈子」功能跟随它
  ChatController? _focus;
  ChatController? get focus {
    final f = _focus;
    if (f != null && circles.any((c) => c.chat == f)) return f;
    return circles.where((c) => c.online).firstOrNull?.chat ?? circles.firstOrNull?.chat;
  }

  set focus(ChatController? c) {
    if (_focus == c) return;
    _focus = c;
    notifyListeners();
  }

  bool _foreground = true;
  int _notified = 0;
  DateTime _lastNotify = DateTime.fromMillisecondsSinceEpoch(0);
  String? _keepAliveText;

  bool get signedIn => account != null;
  int get unreadTotal => circles.fold(0, (n, c) => n + (c.online ? c.chat.unreadTotal : 0));
  Circle? circleOf(ChatController chat) => circles.where((c) => c.chat == chat).firstOrNull;

  /// 正在通话（含来电响铃）的圈子
  ChatController? get callChat => circles.where((c) => c.chat.call.active).firstOrNull?.chat;

  /* ---------------- 账号 ---------------- */

  /// 启动时恢复账号与圈子，并在后台连上所有圈子
  Future<void> restore() async {
    final raw = await prefs.secureRead(_accountKey);
    if (raw == null) return;
    try {
      account = Account.fromJson(jsonDecode(raw));
    } catch (_) {}
    if (account == null) return;
    restoring = true;
    notifyListeners();
    await _loadCircles();
    restoring = false;
    notifyListeners();
    connectAll();
  }

  Future<void> signIn({required String server, required String username, required String password}) async {
    final key = await deriveAccountKey(username, password);
    await signOut(forget: false);
    account = Account(server: server.trim(), username: normalizeUsername(username), key: key);
    await prefs.secureWrite(_accountKey, jsonEncode(account!.toJson()));
    await prefs.rememberLogin(account!.username, account!.server);
    await _loadCircles();
    notifyListeners();
    connectAll();
  }

  /// 退出账号：断开所有圈子。本机的圈子列表保留，下次用同一账号登录会自动回来；[forget] 时一并删除
  Future<void> signOut({bool forget = false}) async {
    final acc = account;
    for (final c in circles) {
      c.chat.dispose();
    }
    circles.clear();
    _focus = null;
    if (acc != null) {
      if (forget) await prefs.secureWrite(acc.storeKey, null);
      acc.key.fillRange(0, acc.key.length, 0);
      await prefs.secureWrite(_accountKey, null);
    }
    account = null;
    _clearNotify();
    syncKeepAlive();
    notifyListeners();
  }

  Future<void> _loadCircles() async {
    final acc = account!;
    final raw = await prefs.secureRead(acc.storeKey);
    if (raw == null) return;
    try {
      for (final o in (jsonDecode(raw) as List).take(maxCircles)) {
        if (o is! Map || o['code'] is! String || (o['code'] as String).isEmpty) continue;
        if (circles.any((c) => c.code == o['code'])) continue;
        circles.add(_make(o['code'] as String, o['name'] is String ? o['name'] as String : '', o['nick'] is String ? o['nick'] as String : acc.username,
            o['at'] is int ? o['at'] as int : 0));
      }
    } catch (_) {}
  }

  Future<void> _save() async {
    final acc = account;
    if (acc == null) return;
    await prefs.secureWrite(acc.storeKey, jsonEncode(circles.map((c) => c.toJson()).toList()));
  }

  /* ---------------- 圈子 ---------------- */

  Circle _make(String code, String name, String nick, int at) {
    final chat = ChatController(prefs, host: this, muxScope: muxScope)..circleName = name;
    final c = Circle(code: code, name: name, nick: nick, chat: chat, addedAt: at);
    chat.addListener(notifyListeners);
    chat.call.addListener(notifyListeners);
    return c;
  }

  /// 新建圈子：随机圈子号；名字通过加密的 hello 同步给之后加入的人
  Future<Circle> create({required String name, required String nick}) => _add(newCircleCode(), name: name.trim(), nick: nick);

  /// 加入圈子：圈子号（或旧版会话口令）
  Future<Circle> join({required String code, required String nick}) {
    final c = normalizeCircleCode(code);
    if (c.isEmpty) throw Exception('请输入圈子号');
    return _add(c, name: '', nick: nick);
  }

  Future<Circle> _add(String code, {required String name, required String nick}) async {
    if (account == null) throw Exception('请先登录');
    final exist = circles.where((c) => c.code == code).firstOrNull;
    if (exist != null) {
      if (!exist.online) await connect(exist);
      return exist;
    }
    if (circles.length >= maxCircles) throw Exception('最多同时加入 $maxCircles 个圈子');
    nick = nick.trim().isEmpty ? account!.username : nick.trim();
    final c = _make(code, name, nick, DateTime.now().millisecondsSinceEpoch);
    circles.add(c);
    notifyListeners();
    await connect(c);
    if (c.error != null && !c.online) {
      // 第一次就连不上：不保存，交给界面提示
      circles.remove(c);
      c.chat.dispose();
      notifyListeners();
      throw Exception(c.error);
    }
    await _save();
    return c;
  }

  Future<void> connect(Circle c) async {
    final acc = account;
    if (acc == null || c.online || c.connecting) return;
    c.connecting = true;
    c.error = null;
    notifyListeners();
    try {
      await c.chat.join(server: acc.server, displayName: c.nick, pass: c.code, deriveCid: (roomId) => circleCid(acc.key, roomId));
    } catch (e) {
      c.error = e.toString().replaceFirst('Exception: ', '');
    } finally {
      c.connecting = false;
      notifyListeners();
    }
  }

  void connectAll() {
    for (final c in circles) {
      if (!c.online) connect(c);
    }
  }

  Future<void> leave(Circle c) async {
    circles.remove(c);
    if (_focus == c.chat) _focus = null;
    c.chat.dispose();
    await _save();
    _refreshNotify();
    notifyListeners();
  }

  Future<void> rename(Circle c, String name) async {
    c.name = name.trim();
    c.chat.setCircleName(c.name);
    await _save();
    notifyListeners();
  }

  Future<void> setNick(Circle c, String nick) async {
    nick = nick.trim();
    if (nick.isEmpty) return;
    c.nick = nick;
    c.chat.setNickname(nick);
    await _save();
    notifyListeners();
  }

  /* ---------------- CircleHost ---------------- */

  @override
  void circleNameLearned(ChatController chat) {
    final c = circleOf(chat);
    if (c == null || c.name.isNotEmpty) return;
    c.name = chat.circleName;
    _save();
    notifyListeners();
  }

  @override
  bool callBusyElsewhere(ChatController chat) => circles.any((c) => c.chat != chat && c.chat.call.active);

  @override
  void incomingRing(ChatController chat) {
    if (!_foreground && prefs.notify) Native.notify('你有一条新的互动提醒', count: 1);
  }

  @override
  void unreadChanged(ChatController chat, {required bool arrived}) => _updateNotify(arrived);

  void _updateNotify(bool arrived) {
    final count = unreadTotal;
    if (_foreground || !prefs.notify || count == 0) {
      _clearNotify();
      return;
    }
    if (arrived) {
      final now = DateTime.now();
      final alert = now.difference(_lastNotify) > const Duration(seconds: 8);
      if (alert) _lastNotify = now;
      if (alert || count != _notified) {
        _notified = count;
        Native.notify(_body(count), count: count, silent: !alert);
      }
    } else if (_notified > 0 && count != _notified) {
      _notified = count;
      Native.notify(_body(count), count: count, silent: true);
    }
  }

  void _refreshNotify() => _updateNotify(false);

  String _body(int n) => '你关注的讨论有 $n 条新回复';

  void _clearNotify() {
    if (_notified > 0) {
      _notified = 0;
      Native.clearNotifications();
    }
  }

  @override
  void syncKeepAlive() {
    final live = circles.where((c) => c.chat.entered).toList();
    final text = live.isEmpty || !prefs.keepAlive
        ? null
        : live.any((c) => c.chat.conn == ConnState.online)
            ? '正在同步订阅内容'
            : '网络不稳定，稍后自动同步';
    if (text == _keepAliveText) return;
    _keepAliveText = text;
    Native.keepAlive(text).then((ok) {
      if (!ok && _keepAliveText == text) _keepAliveText = null;
    });
  }

  void _onPrefs() {
    syncKeepAlive();
    if (!prefs.notify) _clearNotify();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    if (_foreground) {
      _lastNotify = DateTime.fromMillisecondsSinceEpoch(0);
      _notified = 1; // 强制清一次
      _clearNotify();
      connectAll();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    prefs.removeListener(_onPrefs);
    for (final c in circles) {
      c.chat.dispose();
    }
    super.dispose();
  }
}
