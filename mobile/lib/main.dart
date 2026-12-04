import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'chat/chat_controller.dart';
import 'circle/circle_hub.dart';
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
  late final hub = CircleHub(widget.prefs)..restore();
  // 通话浮层需要一个控制器：没有任何圈子时用这个空闲的（永远不会有通话）
  late final _idle = ChatController(widget.prefs, host: hub);
  final _nav = GlobalKey<NavigatorState>();
  final _depth = RouteDepth();
  late final UnreadHub _hub;

  @override
  void initState() {
    super.initState();
    _hub = UnreadHub(hub);
  }

  @override
  void dispose() {
    _hub.dispose();
    hub.dispose();
    _idle.dispose();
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
              NewMessagePill(hub: hub, depth: _depth.depth),
              // 通话跟随正在通话的那个圈子
              ListenableBuilder(
                listenable: hub,
                builder: (context, _) {
                  final chat = hub.callChat ?? hub.focus ?? _idle;
                  return Positioned.fill(child: Stack(children: [
                    CallFullOverlay(key: ObjectKey(chat), chat: chat, onToggleCam: chat.toggleCallCam),
                    _GlobalCallBanner(key: ObjectKey(chat), chat: chat),
                  ]));
                },
              ),
            ]),
          ),
        ]),
        home: FolioShell(hub: hub, prefs: widget.prefs, navKey: _nav),
      ),
    );
  }
}

/// 不在会话页时（例如正在看文章），来电与收起的通话以顶部横幅形式出现
class _GlobalCallBanner extends StatelessWidget {
  const _GlobalCallBanner({super.key, required this.chat});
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
