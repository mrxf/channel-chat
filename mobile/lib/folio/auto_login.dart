// 自动登录：上次登录成功且记住了邀请码时，启动 / 回到前台后静默重新加入读者圈。
// 只有用户主动「退出读者圈」才会关闭（Prefs.autoLogin = false）；连接失败保留标记，下次回到前台再试
import 'package:flutter/foundation.dart';

import '../chat/chat_controller.dart';
import '../core/prefs.dart';

enum AutoLoginState { idle, connecting, failed }

class AutoLogin extends ChangeNotifier {
  AutoLogin(this.chat, this.prefs);
  final ChatController chat;
  final Prefs prefs;

  AutoLoginState state = AutoLoginState.idle;
  String? error;
  bool _busy = false;

  bool get busy => _busy;

  Future<void> tryJoin() async {
    if (_busy || chat.entered || !prefs.autoLogin || !prefs.rememberKey) return;
    final server = prefs.server, name = prefs.name;
    if (server.isEmpty || name.isEmpty) return;
    _busy = true;
    state = AutoLoginState.connecting;
    error = null;
    notifyListeners();
    try {
      final secret = await prefs.getSecret();
      if (secret == null || secret.isEmpty) {
        state = AutoLoginState.idle;
        return;
      }
      await chat.join(server: server, displayName: name, pass: secret);
      state = AutoLoginState.idle;
    } catch (e) {
      state = AutoLoginState.failed;
      error = e.toString().replaceFirst('Exception: ', '');
    } finally {
      _busy = false;
      notifyListeners();
    }
  }
}
