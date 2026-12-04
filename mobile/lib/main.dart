import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'chat/chat_controller.dart';
import 'core/native.dart';
import 'core/prefs.dart';
import 'folio/shell.dart';
import 'folio/unread.dart';
import 'ui/call_overlay.dart';
import 'ui/theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  final prefs = await Prefs.load();
  if (prefs.protect) Native.setSecure(true);
  Native.initNotifications();
  runApp(AgentApp(prefs: prefs));
}

class AgentApp extends StatefulWidget {
  const AgentApp({super.key, required this.prefs});
  final Prefs prefs;
  @override
  State<AgentApp> createState() => _AgentAppState();
}

class _AgentAppState extends State<AgentApp> {
  late final chat = ChatController(widget.prefs);
  final _nav = GlobalKey<NavigatorState>();
  final _depth = RouteDepth();
  late final UnreadHub _hub;

  @override
  void initState() {
    super.initState();
    _hub = UnreadHub(chat);
  }

  @override
  void dispose() {
    _hub.dispose();
    chat.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.prefs,
      builder: (context, _) => MaterialApp(
        title: '拾页',
        debugShowCheckedModeBanner: false,
        navigatorKey: _nav,
        navigatorObservers: [_depth],
        theme: buildTheme(Brightness.light),
        darkTheme: buildTheme(Brightness.dark),
        themeMode: widget.prefs.themeMode,
        // 通话浮层放在导航器之上：无论停在哪个页面，来电和通话界面都能显示
        builder: (context, child) => Overlay(initialEntries: [
          OverlayEntry(
            builder: (context) => Stack(children: [
              child!,
              NewMessagePill(chat: chat, depth: _depth.depth),
              CallFullOverlay(chat: chat, onToggleCam: chat.toggleCallCam),
              _GlobalCallBanner(chat: chat),
            ]),
          ),
        ]),
        home: FolioShell(chat: chat, prefs: widget.prefs, navKey: _nav),
      ),
    );
  }
}

/// 不在会话页时（例如正在看文章），来电与收起的通话以顶部横幅形式出现
class _GlobalCallBanner extends StatelessWidget {
  const _GlobalCallBanner({required this.chat});
  final ChatController chat;
  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: Listenable.merge([chat, chat.call]),
        builder: (context, _) {
          final show = chat.call.active && !chat.viewing;
          return Positioned(
            left: 0,
            right: 0,
            top: 0,
            child: SafeArea(
              bottom: false,
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 240),
                child: show
                    ? Material(
                        type: MaterialType.transparency,
                        child: CallBanner(
                          chat: chat,
                          onAcceptAudio: () => chat.acceptDirectCall(video: false),
                          onAcceptVideo: () => chat.acceptDirectCall(video: true),
                        ),
                      )
                    : const SizedBox.shrink(),
              ),
            ),
          );
        },
      );
}
