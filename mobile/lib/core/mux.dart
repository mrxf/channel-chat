// 连接复用：同一个服务器上的多个圈子共用一条 WebSocket（服务端 features 含 'multi' 时）。
//
// 每个圈子拿到一个 [RoomSocket]，用法和原来的 WebSocket 完全一样（聊天核心不用关心复用）：
//   - 发出的 {type:'join', room} 改写为 {type:'sub', room}；relay 补上 room 字段
//   - 二进制帧加 [0x10][房间 32B] 前缀；收到的同格式帧按房间分发并去掉前缀
//   - 关闭 = 退出该房间（unsub）；最后一个圈子关闭后断开真实连接
// 服务端没升级（没有 'multi'）时自动退回：每个圈子一条独立连接 + 旧协议 join，和以前一样。
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

const _roomed = 0x10;

/// 圈子使用的连接（WebSocket 的子集）
abstract class RoomSocket {
  int get readyState;
  set pingInterval(Duration? d);
  void add(Object data);
  Future<void> close();
  StreamSubscription<dynamic> listen(void Function(dynamic) onData, {void Function()? onDone, Function? onError, bool? cancelOnError});

  /// [scope]：同一进程里模拟多台设备时用（测试），不同 scope 不共用连接
  static Future<RoomSocket> connect(Uri url, {String scope = ''}) => _Mux.of(url, scope).attach();
}

/// 退回模式：独占一条真实连接
class _Direct implements RoomSocket {
  _Direct(this.ws);
  final WebSocket ws;
  @override
  int get readyState => ws.readyState;
  @override
  set pingInterval(Duration? d) => ws.pingInterval = d;
  @override
  void add(Object data) => ws.add(data);
  @override
  Future<void> close() => ws.close();
  @override
  StreamSubscription<dynamic> listen(void Function(dynamic) onData, {void Function()? onDone, Function? onError, bool? cancelOnError}) =>
      ws.listen(onData, onDone: onDone, onError: onError, cancelOnError: cancelOnError);
}

class _Mux {
  _Mux(this.url);
  static final _all = <String, _Mux>{};
  static _Mux of(Uri url, String scope) => _all.putIfAbsent('$scope|$url', () => _Mux(url));

  final Uri url;
  WebSocket? _ws;
  Future<void>? _opening;
  String? _welcome;
  bool? _multi; // null = 还没探测过
  final Set<_Virtual> _subs = {};
  final Map<String, _Virtual> _byRoom = {};
  Timer? _idle;

  Future<RoomSocket> attach() async {
    if (_multi == false) return _Direct(await WebSocket.connect(url.toString()));
    await _ensureOpen();
    if (_multi == false) {
      _closeReal();
      return _Direct(await WebSocket.connect(url.toString()));
    }
    _idle?.cancel();
    final v = _Virtual(this);
    _subs.add(v);
    v._in.add(_welcome!); // 和直连一样，先收到 welcome
    return v;
  }

  Future<void> _ensureOpen() {
    if (_ws != null && _ws!.readyState == WebSocket.open && _welcome != null) return Future.value();
    return _opening ??= _open().whenComplete(() => _opening = null);
  }

  Future<void> _open() async {
    final ws = await WebSocket.connect(url.toString());
    final welcome = Completer<void>();
    _ws = ws;
    _welcome = null;
    ws.listen(
      (data) {
        if (data is String) {
          if (!welcome.isCompleted) {
            try {
              final m = jsonDecode(data);
              if (m is Map && m['type'] == 'welcome') {
                _welcome = data;
                _multi = m['features'] is List && (m['features'] as List).contains('multi');
                welcome.complete();
                return;
              }
            } catch (_) {}
          }
          _onText(data);
        } else if (data is List<int>) {
          _onBinary(data is Uint8List ? data : Uint8List.fromList(data));
        }
      },
      onDone: () => _onDone(ws),
      onError: (_) {},
      cancelOnError: false,
    );
    try {
      await welcome.future.timeout(const Duration(seconds: 6));
    } catch (_) {
      _closeReal();
      rethrow;
    }
  }

  void _onText(String data) {
    Map<String, dynamic> m;
    try {
      m = jsonDecode(data) as Map<String, dynamic>;
    } catch (_) {
      return;
    }
    final room = m['room'];
    if (room is String) _byRoom[room]?._in.add(data);
  }

  void _onBinary(Uint8List b) {
    if (b.length <= 33 || b[0] != _roomed) return;
    final room = _hex(Uint8List.sublistView(b, 1, 33));
    _byRoom[room]?._in.add(Uint8List.sublistView(b, 33));
  }

  void _onDone(WebSocket ws) {
    if (_ws != ws) return;
    _ws = null;
    _welcome = null;
    for (final v in _subs.toList()) {
      v._end();
    }
    _subs.clear();
    _byRoom.clear();
  }

  void _send(Object data) {
    final ws = _ws;
    if (ws != null && ws.readyState == WebSocket.open) ws.add(data);
  }

  void _detach(_Virtual v) {
    _subs.remove(v);
    final room = v.room;
    if (room != null && _byRoom[room] == v) {
      _byRoom.remove(room);
      _send(jsonEncode({'type': 'unsub', 'room': room}));
    }
    if (_subs.isEmpty) {
      _idle?.cancel();
      _idle = Timer(const Duration(seconds: 2), () {
        if (_subs.isEmpty) _closeReal();
      });
    }
  }

  void _closeReal() {
    final ws = _ws;
    _ws = null;
    _welcome = null;
    ws?.close().catchError((_) {});
  }

  set _ping(Duration? d) {
    try {
      _ws?.pingInterval = d;
    } catch (_) {}
  }
}

class _Virtual implements RoomSocket {
  _Virtual(this.mux);
  final _Mux mux;
  final _in = StreamController<dynamic>();
  String? room;
  Uint8List? _roomBytes;
  bool _closed = false;

  @override
  int get readyState => _closed || mux._ws == null ? WebSocket.closed : mux._ws!.readyState;

  @override
  set pingInterval(Duration? d) => mux._ping = d;

  @override
  void add(Object data) {
    if (_closed) return;
    if (data is String) {
      Map<String, dynamic> m;
      try {
        m = jsonDecode(data) as Map<String, dynamic>;
      } catch (_) {
        return;
      }
      if (m['type'] == 'join' && m['room'] is String) {
        final r = m['room'] as String;
        if (room != null && room != r && mux._byRoom[room] == this) {
          mux._byRoom.remove(room);
          mux._send(jsonEncode({'type': 'unsub', 'room': room}));
        }
        room = r;
        _roomBytes = _unhex(r);
        mux._byRoom[r] = this;
        mux._send(jsonEncode({'type': 'sub', 'room': r}));
        return;
      }
      if (room == null) return;
      m['room'] = room;
      mux._send(jsonEncode(m));
    } else if (data is List<int>) {
      final rb = _roomBytes;
      if (rb == null) return;
      final out = Uint8List(1 + rb.length + data.length)
        ..[0] = _roomed
        ..setAll(1, rb)
        ..setAll(1 + rb.length, data);
      mux._send(out);
    }
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    mux._detach(this);
    _end();
  }

  void _end() {
    _closed = true;
    if (!_in.isClosed) _in.close();
  }

  @override
  StreamSubscription<dynamic> listen(void Function(dynamic) onData, {void Function()? onDone, Function? onError, bool? cancelOnError}) =>
      _in.stream.listen(onData, onDone: onDone, onError: onError, cancelOnError: cancelOnError);
}

String _hex(Uint8List b) => b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();
Uint8List _unhex(String h) => Uint8List.fromList([for (var i = 0; i + 1 < h.length; i += 2) int.parse(h.substring(i, i + 2), radix: 16)]);
