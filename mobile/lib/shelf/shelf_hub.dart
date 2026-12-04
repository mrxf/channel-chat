// 书摊：把本地 txt / md 小说「挂」到读者圈，同房间在线的人能看到并点开阅读。
//
// 服务器不存任何东西，全部复用现有加密中继（和桌面端 src/shelf.js 协议一致）：
//   shelf  {books:[meta]}        上线 / 有人进来 / 挂载变化时广播目录（不含正文）
//   bget   {book, rid}           定向：向挂载人索取正文
//   bpart  {rid, book, i, n, d}  定向：正文 gzip → base64 后按 48KB 分块回传
//   bnak   {rid, book}           定向：书已下架 / 正忙
//   brevoke {books:[id]}         书主收回：借过的人删掉本机正文，只留「已收回」的封面
// 挂载人下线，书就从发现页和书架「其他人」里消失；已经读过的书保留在本机。
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../chat/chat_controller.dart';
import '../chat/models.dart';
import '../core/crypto.dart';
import '../core/native.dart';
import 'book.dart';

const _piece = 48 * 1024;
const _pace = Duration(milliseconds: 140);
const _stall = Duration(seconds: 25);

/// 收到并存在本机的别人的书
class SavedBook {
  SavedBook(this.meta, this.owner, this.at, {this.revoked = false});
  final BookMeta meta;
  final String owner;
  final int at;
  bool revoked;
  Map<String, dynamic> toJson() => {...meta.toJson(), 'owner': owner, 'at': at, 'revoked': revoked};
  static SavedBook? fromJson(Object? o) {
    final m = BookMeta.sanitize(o);
    if (m == null || o is! Map) return null;
    return SavedBook(m, o['owner'] is String ? o['owner'] as String : '', o['at'] is int ? o['at'] as int : 0, revoked: o['revoked'] == true);
  }
}

/// 某位在线成员挂着的书
class PeerShelf {
  PeerShelf(this.member, this.books);
  final Member member;
  final List<BookMeta> books;
}

class Transfer {
  Transfer(this.rid, this.meta);
  final String rid;
  final BookMeta meta;
  final completer = Completer<String>();
  List<String?> parts = const [];
  int got = 0;
  Timer? stall;
  double get progress => parts.isEmpty ? 0 : got / parts.length;
}

class ShelfHub extends ChangeNotifier implements ShelfHook {
  /// 聊天里的推荐卡片要用它去借书（应用里只有一个书摊实例）
  static ShelfHub? current;

  ShelfHub(this.chat) {
    current = this;
    chat.shelf = this;
    chat.addListener(_onChat);
    _entered = chat.entered;
    _load();
  }

  /// 书摊跟随当前圈子（最近打开的那个）：换圈子时清掉旧圈子里别人的书，在新圈子里重新广播
  ChatController chat;

  void bind(ChatController c) {
    if (identical(c, chat)) return;
    chat.removeListener(_onChat);
    if (identical(chat.shelf, this)) chat.shelf = null;
    _peers.clear();
    _serveQueue.clear();
    for (final t in _transfers.values.toList()) {
      _fail(t, '已切换圈子');
    }
    chat = c;
    c.shelf = this;
    c.addListener(_onChat);
    _entered = c.entered;
    if (_entered) onJoined();
    notifyListeners();
  }
  final List<BookMeta> mine = [];
  final List<SavedBook> saved = [];
  final List<String> _revoked = []; // 我收回过的书 ID：之后对方上线时补发收回通知
  final Map<String, List<BookMeta>> _peers = {}; // cid → 书
  final Map<String, Transfer> _transfers = {}; // 书 ID → 进行中的下载
  final List<({String to, String rid, String book})> _serveQueue = [];
  bool _serving = false;
  bool _entered = false;
  Directory? _dir;
  bool ready = false;

  /* ---------------- 本地存储 ---------------- */

  Future<Directory?> _root() async {
    if (_dir != null) return _dir;
    final base = await Native.filesDir();
    if (base == null) return null;
    final d = Directory('$base/shelf');
    await Directory('${d.path}/texts').create(recursive: true);
    return _dir = d;
  }

  Future<void> _load() async {
    final d = await _root();
    if (d != null) {
      try {
        final f = File('${d.path}/mine.json');
        if (await f.exists()) {
          for (final o in jsonDecode(await f.readAsString()) as List) {
            final m = BookMeta.sanitize(o);
            if (m != null) mine.add(m);
          }
        }
        final r = File('${d.path}/revoked.json');
        if (await r.exists()) _revoked.addAll((jsonDecode(await r.readAsString()) as List).whereType<String>());
        final g = File('${d.path}/saved.json');
        if (await g.exists()) {
          for (final o in jsonDecode(await g.readAsString()) as List) {
            final s = SavedBook.fromJson(o);
            if (s != null) saved.add(s);
          }
        }
      } catch (_) {}
    }
    ready = true;
    notifyListeners();
  }

  Future<void> _persist() async {
    final d = await _root();
    if (d == null) return;
    await File('${d.path}/mine.json').writeAsString(jsonEncode(mine.map((m) => m.toJson()).toList()));
    await File('${d.path}/revoked.json').writeAsString(jsonEncode(_revoked));
    await File('${d.path}/saved.json').writeAsString(jsonEncode(saved.map((s) => s.toJson()).toList()));
  }

  Future<File?> _textFile(String id) async {
    final d = await _root();
    return d == null ? null : File('${d.path}/texts/$id.txt');
  }

  /// 本机已有的正文（自己挂的或收到过的）
  Future<String?> localText(String id) async {
    final f = await _textFile(id);
    if (f == null || !await f.exists()) return null;
    return f.readAsString();
  }

  bool hasLocal(String id) => mine.any((m) => m.id == id) || saved.any((s) => s.meta.id == id && !s.revoked);

  /* ---------------- 我的书摊 ---------------- */

  /// 选文件挂载（article = 发成文章）；返回提示文字
  Future<String?> mountFromPicker({bool article = false}) async {
    final picked = await Native.pickTexts();
    if (picked.isEmpty) return null;
    var added = 0, skipped = 0, big = 0, long = 0, notText = 0;
    for (final p in picked) {
      if (mine.length >= maxBooks) {
        skipped++;
        continue;
      }
      if (p['error'] == 'tooLarge') {
        big++;
        continue;
      }
      final name = p['name'] ?? '';
      // 只收 txt / md 纯文本（原生层已按扩展名和文件头过滤一遍，这里再检查解码后的内容）
      if (p['error'] == 'notText' || !RegExp(r'\.(txt|md|markdown)$', caseSensitive: false).hasMatch(name)) {
        notText++;
        continue;
      }
      final text = normalizeText(p['text'] ?? '');
      if (text.isEmpty) {
        skipped++;
        continue;
      }
      if (!looksLikeText(text)) {
        notText++;
        continue;
      }
      if (text.length > maxBookChars) {
        big++;
        continue;
      }
      if (article && (text.length > maxArticleChars || utf8.encode(text).length > maxArticleBytes)) {
        long++;
        continue;
      }
      final fmt = RegExp(r'\.(md|markdown)$', caseSensitive: false).hasMatch(name) ? 'md' : 'txt';
      final meta = await compute(_buildMeta, (text: text, title: titleFromFile(name), fmt: fmt, kind: article ? 'article' : 'book'));
      if (mine.any((m) => m.id == meta.id)) {
        skipped++;
        continue;
      }
      await (await _textFile(meta.id))?.writeAsString(text);
      _revoked.remove(meta.id);
      mine.add(meta);
      added++;
    }
    await _persist();
    _broadcast();
    notifyListeners();
    final parts = [
      if (added > 0) article ? '已发布 $added 篇文章' : '已挂上 $added 本',
      if (long > 0) '$long 篇超过 3 万字，可以挂成书籍',
      if (skipped > 0) '$skipped 本重复或为空',
      if (big > 0) '$big 本超过 20MB',
      if (notText > 0) '$notText 个不是 txt / md 纯文本，已忽略',
    ];
    return parts.isEmpty ? null : parts.join('，');
  }

  /// 下架 = 收回：借过的人本机正文会被删除
  Future<void> unmount(String id) async {
    mine.removeWhere((m) => m.id == id);
    _revoked.remove(id);
    _revoked.add(id);
    if (_revoked.length > 200) _revoked.removeAt(0);
    if (chat.entered) chat.sendShelf({'t': 'brevoke', 'books': [id]});
    if (!saved.any((s) => s.meta.id == id)) {
      final f = await _textFile(id);
      if (f != null && await f.exists()) await f.delete();
    }
    await _persist();
    _broadcast();
    notifyListeners();
  }

  Future<void> edit(String id, {String? title, int? cover}) async {
    final m = mine.where((m) => m.id == id).firstOrNull;
    if (m == null) return;
    if (title != null && title.trim().isNotEmpty) m.title = clampTitle(title);
    if (cover != null) m.cover = cover % coverCount;
    await _persist();
    _broadcast();
    notifyListeners();
  }

  Future<void> removeSaved(String id) async {
    saved.removeWhere((s) => s.meta.id == id);
    if (!mine.any((m) => m.id == id)) {
      final f = await _textFile(id);
      if (f != null && await f.exists()) await f.delete();
    }
    await _persist();
    notifyListeners();
  }

  /* ---------------- 别人的书摊 ---------------- */

  /// 在线成员挂着的书（同房间可见），按加入顺序
  List<PeerShelf> get peers {
    if (!chat.entered) return const [];
    final out = <PeerShelf>[];
    for (final e in _peers.entries) {
      final p = chat.members[e.key];
      if (p != null && p.online && p.conn != null && e.value.isNotEmpty) out.add(PeerShelf(p, e.value));
    }
    out.sort((a, b) => a.member.seq.compareTo(b.member.seq));
    return out;
  }

  int get peerBookCount => peers.fold(0, (n, s) => n + s.books.length);

  Transfer? transferOf(String id) => _transfers[id];

  /// 打开别人的书：本机有就直接读，否则向挂载人索取
  Future<String> fetch(Member owner, BookMeta meta) async {
    final local = await localText(meta.id);
    if (local != null) return local;
    final existing = _transfers[meta.id];
    if (existing != null) return existing.completer.future;
    if (!owner.online || owner.conn == null) throw '对方已离线';
    final t = Transfer(randomId(), meta);
    _transfers[meta.id] = t;
    _armStall(t);
    if (!chat.sendShelf({'t': 'bget', 'book': meta.id, 'rid': t.rid}, owner.conn)) {
      _fail(t, '连接已断开');
    }
    notifyListeners();
    try {
      final text = await t.completer.future;
      final s = SavedBook(meta, owner.name, DateTime.now().millisecondsSinceEpoch);
      saved.removeWhere((x) => x.meta.id == meta.id);
      saved.insert(0, s);
      await (await _textFile(meta.id))?.writeAsString(text);
      await _persist();
      return text;
    } finally {
      _transfers.remove(meta.id);
      notifyListeners();
    }
  }

  void _armStall(Transfer t) {
    t.stall?.cancel();
    t.stall = Timer(_stall, () => _fail(t, '传输超时，对方可能网络不佳'));
  }

  void _fail(Transfer t, String why) {
    t.stall?.cancel();
    if (!t.completer.isCompleted) t.completer.completeError(why);
  }

  /* ---------------- 协议 ---------------- */

  List<Map<String, dynamic>> get _catalog => mine.map((m) => m.toJson()).toList();

  void _broadcast() {
    if (chat.entered) chat.sendShelf({'t': 'shelf', 'books': _catalog});
  }

  @override
  void onJoined() {
    _broadcast();
    if (_revoked.isNotEmpty) chat.sendShelf({'t': 'brevoke', 'books': _revoked});
  }

  @override
  void onHello(String conn) {
    if (mine.isNotEmpty) chat.sendShelf({'t': 'shelf', 'books': _catalog}, conn);
    if (_revoked.isNotEmpty) chat.sendShelf({'t': 'brevoke', 'books': _revoked}, conn);
  }

  /// 书主收回：只认借书时记下的书主昵称，别人不能删我的副本
  Future<void> _onRevoke(Member p, List ids) async {
    var hit = false;
    for (final id in ids.take(200)) {
      for (final s in saved) {
        if (s.meta.id != id || s.revoked || s.owner != p.name) continue;
        s.revoked = true;
        hit = true;
        if (!mine.any((m) => m.id == id)) {
          final f = await _textFile(id as String);
          if (f != null && await f.exists()) await f.delete();
        }
      }
    }
    if (hit) {
      await _persist();
      notifyListeners();
    }
  }

  @override
  void onShelfMessage(Member p, String conn, Map<String, dynamic> m) {
    switch (m['t']) {
      case 'shelf':
        final list = m['books'] is List ? (m['books'] as List).take(maxBooks).map(BookMeta.sanitize).whereType<BookMeta>().toList() : <BookMeta>[];
        _peers[p.cid] = list;
        notifyListeners();
        break;
      case 'bget':
        final id = m['book'], rid = m['rid'];
        if (id is! String || rid is! String || rid.length > 32) return;
        if (!mine.any((b) => b.id == id) || _serveQueue.length > 20) {
          chat.sendShelf({'t': 'bnak', 'book': id, 'rid': rid}, conn);
          return;
        }
        _serveQueue.removeWhere((q) => q.to == conn && q.book == id);
        _serveQueue.add((to: conn, rid: rid, book: id));
        _pump();
        break;
      case 'bpart':
        final t = _transfers[m['book']];
        if (t == null || m['rid'] != t.rid) return;
        final i = m['i'], n = m['n'], d = m['d'];
        if (i is! int || n is! int || d is! String || n <= 0 || n > 400 || i < 0 || i >= n) return;
        if (t.parts.isEmpty) t.parts = List<String?>.filled(n, null);
        if (t.parts.length != n || t.parts[i] != null) return;
        t.parts[i] = d;
        t.got++;
        _armStall(t);
        if (t.got == n) _finish(t);
        notifyListeners();
        break;
      case 'brevoke':
        if (m['books'] is List) _onRevoke(p, m['books'] as List);
        break;
      case 'bnak':
        final t = _transfers[m['book']];
        if (t != null && m['rid'] == t.rid) _fail(t, '对方已下架这本书');
        break;
    }
  }

  Future<void> _finish(Transfer t) async {
    t.stall?.cancel();
    try {
      final gz = base64Decode(t.parts.join());
      final text = await compute(_inflate, gz);
      if (bookId(text) != t.meta.id) throw '校验失败';
      if (!looksLikeText(text)) throw '不是文本'; // 对方改过的客户端也不能塞二进制进来
      if (!t.completer.isCompleted) t.completer.complete(text);
    } catch (_) {
      _fail(t, '正文校验失败，请重试');
    }
  }

  /// 依次给索取者分块发送，限速以免触发服务器的发送频率限制
  Future<void> _pump() async {
    if (_serving) return;
    _serving = true;
    try {
      while (_serveQueue.isNotEmpty && chat.entered) {
        final q = _serveQueue.removeAt(0);
        final text = await localText(q.book);
        if (text == null) {
          chat.sendShelf({'t': 'bnak', 'book': q.book, 'rid': q.rid}, q.to);
          continue;
        }
        final b64 = base64Encode(await compute(_deflate, text));
        final n = max(1, (b64.length / _piece).ceil());
        for (var i = 0; i < n; i++) {
          if (!chat.entered || !chat.members.values.any((p) => p.conn == q.to && p.online)) break;
          final d = b64.substring(i * _piece, min(b64.length, (i + 1) * _piece));
          chat.sendShelf({'t': 'bpart', 'book': q.book, 'rid': q.rid, 'i': i, 'n': n, 'd': d}, q.to);
          await Future<void>.delayed(_pace);
        }
      }
    } finally {
      _serving = false;
    }
  }

  void _onChat() {
    if (chat.entered == _entered) {
      // 有人下线：进行中的下载立即失败，不用等超时
      for (final t in _transfers.values.toList()) {
        final owner = _peers.entries.where((e) => e.value.any((b) => b.id == t.meta.id)).map((e) => chat.members[e.key]).firstOrNull;
        if (owner != null && !owner.online) _fail(t, '对方已离线');
      }
      notifyListeners();
      return;
    }
    _entered = chat.entered;
    if (!_entered) {
      _peers.clear();
      _serveQueue.clear();
      for (final t in _transfers.values.toList()) {
        _fail(t, '已退出读者圈');
      }
    }
    notifyListeners();
  }

  @override
  void dispose() {
    if (identical(current, this)) current = null;
    chat.removeListener(_onChat);
    if (identical(chat.shelf, this)) chat.shelf = null;
    super.dispose();
  }
}

BookMeta _buildMeta(({String text, String title, String fmt, String kind}) a) => BookMeta.fromText(text: a.text, title: a.title, fmt: a.fmt, kind: a.kind);
List<int> _deflate(String text) => gzip.encode(utf8.encode(text));
String _inflate(List<int> gz) => utf8.decode(gzip.decode(gz));
