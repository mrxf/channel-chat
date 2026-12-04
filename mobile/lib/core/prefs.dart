// 本地偏好（不含任何消息内容）与记住的口令（Android Keystore 加密保存）
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

class ActionDef {
  const ActionDef(this.prefix, this.suffix);
  final String prefix;
  final String suffix;

  Map<String, String> toJson() => {'prefix': prefix, 'suffix': suffix};

  /// 与桌面端 sanitizeAction 一致
  static ActionDef? sanitize(Object? a, {int maxLen = 200}) {
    if (a is! Map || a['prefix'] is! String) return null;
    final ws = RegExp(r'\s+');
    final prefix = (a['prefix'] as String).trim().replaceAll(ws, ' ');
    final suffix = a['suffix'] is String ? (a['suffix'] as String).trim().replaceAll(ws, ' ') : '';
    if (prefix.isEmpty || prefix.length + suffix.length > maxLen) return null;
    return ActionDef(prefix, suffix);
  }

  /// 「{prefix}{target}的{suffix}」，suffix 为空时省略「的」
  String text(String target) => '$prefix$target${suffix.isNotEmpty ? '的$suffix' : ''}';

  @override
  bool operator ==(Object other) => other is ActionDef && other.prefix == prefix && other.suffix == suffix;
  @override
  int get hashCode => Object.hash(prefix, suffix);
}

class Prefs extends ChangeNotifier {
  Prefs._(this._sp);
  final SharedPreferences _sp;
  static const _secure = FlutterSecureStorage();
  static const _secretKey = 'session_key';

  static Future<Prefs> load() async => Prefs._(await SharedPreferences.getInstance());

  String get name => _sp.getString('name') ?? '';
  String get server => _sp.getString('server') ?? '';
  List<String> get recentServers => _sp.getStringList('recentServers') ?? const [];
  bool get rememberKey => _sp.getBool('rememberKey') ?? true;
  bool get notify => _sp.getBool('notify') ?? true;
  bool get protect => _sp.getBool('protect') ?? true;
  bool get haptics => _sp.getBool('haptics') ?? true;
  bool get voiceEarpiece => _sp.getBool('voiceEarpiece') ?? true;
  String get iceServers => _sp.getString('iceServers') ?? '';
  bool get keepAlive => _sp.getBool('keepAlive') ?? true;
  bool get batteryAsked => _sp.getBool('batteryAsked') ?? false;
  ThemeMode get themeMode => ThemeMode.values.firstWhere((m) => m.name == _sp.getString('theme'), orElse: () => ThemeMode.system);

  /* ---- 阅读首页（拾页）：收藏、最近阅读、正文字号、离开时自动回到首页 ---- */
  List<String> get bookmarks => _sp.getStringList('bookmarks') ?? const [];
  List<String> get history => _sp.getStringList('history') ?? const [];
  double get readerScale => _sp.getDouble('readerScale') ?? 1.0;
  bool get autoHide => _sp.getBool('autoHide') ?? true;
  /// 上次登录成功且未主动退出：下次启动自动加入
  bool get autoLogin => _sp.getBool('autoLogin') ?? false;

  Future<void> setAutoLogin(bool v) => _sp.setBool('autoLogin', v);

  bool isBookmarked(String id) => bookmarks.contains(id);

  Future<void> toggleBookmark(String id) async {
    final list = [...bookmarks];
    list.contains(id) ? list.remove(id) : list.insert(0, id);
    await _sp.setStringList('bookmarks', list);
    notifyListeners();
  }

  /// 书摊阅读进度：章节序号 + 章内滚动比例（不含正文）
  int bookChapter(String id) => _sp.getInt('bookPos.$id') ?? 0;
  Future<void> setBookChapter(String id, int ch) => _sp.setInt('bookPos.$id', ch);
  /// 章内阅读位置（0~1 的比例，翻页 / 滚动模式通用）
  double bookFrac(String id) => _sp.getDouble('bookFrac.$id') ?? 0;
  Future<void> setBookFrac(String id, double f) => _sp.setDouble('bookFrac.$id', f.clamp(0.0, 1.0));

  /// 书摊阅读的翻页方式：scroll 连续滚动 / slide 左右翻页 / flip 仿真翻书
  String get readerMode => _sp.getString('readerMode') ?? 'scroll';
  Future<void> setReaderMode(String m) async {
    await _sp.setString('readerMode', m);
    notifyListeners();
  }

  double bookOffset(String id) => _sp.getDouble('bookOff.$id') ?? 0;
  Future<void> setBookOffset(String id, double f) => _sp.setDouble('bookOff.$id', f.clamp(0.0, 1.0));

  /* ---- 书籍的收藏 / 最近阅读：存书的元数据（书名、封面、字数……）和书主名字，不存正文 ---- */
  List<Map<String, dynamic>> _jsonList(String key) {
    final out = <Map<String, dynamic>>[];
    for (final s in _sp.getStringList(key) ?? const <String>[]) {
      try {
        final o = jsonDecode(s);
        if (o is Map<String, dynamic>) out.add(o);
      } catch (_) {}
    }
    return out;
  }

  List<Map<String, dynamic>> get bookFavs => _jsonList('bookFavs');
  List<Map<String, dynamic>> get bookHistory => _jsonList('bookHistory');
  bool isBookFav(String id) => bookFavs.any((b) => b['id'] == id);

  Future<void> toggleBookFav(Map<String, dynamic> entry) async {
    final list = bookFavs;
    final had = list.any((b) => b['id'] == entry['id']);
    list.removeWhere((b) => b['id'] == entry['id']);
    if (!had) list.insert(0, entry);
    await _sp.setStringList('bookFavs', list.take(100).map(jsonEncode).toList());
    notifyListeners();
  }

  Future<void> addBookHistory(Map<String, dynamic> entry) async {
    final list = bookHistory..removeWhere((b) => b['id'] == entry['id']);
    await _sp.setStringList('bookHistory', [entry, ...list].take(30).map(jsonEncode).toList());
    notifyListeners();
  }

  Future<void> removeBookEntry(String key, String id) async {
    final list = _jsonList(key)..removeWhere((b) => b['id'] == id);
    await _sp.setStringList(key, list.map(jsonEncode).toList());
    notifyListeners();
  }

  Future<void> addHistory(String id) async {
    await _sp.setStringList('history', [id, ...history.where((h) => h != id)].take(30).toList());
    notifyListeners();
  }

  Future<void> setReaderScale(double v) async {
    await _sp.setDouble('readerScale', v.clamp(0.85, 1.3));
    notifyListeners();
  }

  Future<void> setAutoHide(bool v) async {
    await _sp.setBool('autoHide', v);
    notifyListeners();
  }

  List<ActionDef> get customActions {
    try {
      final list = jsonDecode(_sp.getString('customActions') ?? '[]') as List;
      return list.map((a) => ActionDef.sanitize(a)).whereType<ActionDef>().toList();
    } catch (_) {
      return [];
    }
  }

  Future<void> setCustomActions(List<ActionDef> list) async {
    await _sp.setString('customActions', jsonEncode(list.take(30).map((a) => a.toJson()).toList()));
    notifyListeners();
  }

  Future<void> rememberLogin(String name, String server) async {
    await _sp.setString('name', name);
    await _sp.setString('server', server);
    await _sp.setStringList('recentServers', [server, ...recentServers.where((s) => s != server)].take(8).toList());
  }

  Future<void> setRememberKey(bool v) async {
    await _sp.setBool('rememberKey', v);
    if (!v) await deleteSecret();
    notifyListeners();
  }

  Future<void> setNotify(bool v) async {
    await _sp.setBool('notify', v);
    notifyListeners();
  }

  Future<void> setProtect(bool v) async {
    await _sp.setBool('protect', v);
    notifyListeners();
  }

  Future<void> setKeepAlive(bool v) async {
    await _sp.setBool('keepAlive', v);
    notifyListeners();
  }

  Future<void> setBatteryAsked() => _sp.setBool('batteryAsked', true);

  Future<void> setHaptics(bool v) async {
    await _sp.setBool('haptics', v);
    notifyListeners();
  }

  Future<void> setVoiceEarpiece(bool v) async {
    await _sp.setBool('voiceEarpiece', v);
    notifyListeners();
  }

  Future<void> setIceServers(String v) async {
    await _sp.setString('iceServers', v.trim());
    notifyListeners();
  }

  Future<void> setThemeMode(ThemeMode m) async {
    await _sp.setString('theme', m.name);
    notifyListeners();
  }

  Future<String?> getSecret() async {
    try {
      return await _secure.read(key: _secretKey);
    } catch (_) {
      return null;
    }
  }

  Future<void> setSecret(String v) async {
    try {
      await _secure.write(key: _secretKey, value: v);
    } catch (_) {}
  }

  /// 账号、圈子列表等：都存进 Keystore 加密存储
  Future<String?> secureRead(String key) async {
    try {
      return await _secure.read(key: key);
    } catch (_) {
      return null;
    }
  }

  Future<void> secureWrite(String key, String? v) async {
    try {
      if (v == null) {
        await _secure.delete(key: key);
      } else {
        await _secure.write(key: key, value: v);
      }
    } catch (_) {}
  }

  Future<void> deleteSecret() async {
    try {
      await _secure.delete(key: _secretKey);
    } catch (_) {}
  }
}
