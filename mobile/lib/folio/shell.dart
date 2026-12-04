// 拾页主框架：发现 / 书架 / 消息 / 我的 四个标签页，毛玻璃底栏
//
// 隐私：切到后台（锁屏、回桌面、看最近任务）时若开启「离开时回到首页」，
// 立即关闭所有推入的页面（包括会话页）并切回发现页
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../chat/chat_controller.dart';
import '../core/prefs.dart';
import '../shelf/shelf_hub.dart';
import '../ui/theme.dart';
import '../circle/circle_hub.dart';
import 'common.dart';
import 'discover_page.dart';
import 'inbox_page.dart';
import 'library_page.dart';
import 'me_page.dart';
import 'unread.dart';

class FolioShell extends StatefulWidget {
  const FolioShell({super.key, required this.hub, required this.prefs, required this.navKey});
  final CircleHub hub;
  final Prefs prefs;
  final GlobalKey<NavigatorState> navKey;
  @override
  State<FolioShell> createState() => _FolioShellState();
}

class _FolioShellState extends State<FolioShell> with WidgetsBindingObserver {
  int _tab = 0;
  bool _wasSignedIn = false;
  // 没有圈子时书摊挂在一个空闲的控制器上（只用于本地「我的书摊」）
  late final _idle = ChatController(widget.prefs, host: widget.hub);
  late final _shelf = ShelfHub(hub.focus ?? _idle);
  late final List<Widget> _pages = [
    DiscoverPage(prefs: widget.prefs, hub: _shelf),
    LibraryPage(prefs: widget.prefs, hub: _shelf, onExplore: () => _go(0)),
    InboxPage(hub: hub, prefs: widget.prefs),
    MePage(hub: hub, prefs: widget.prefs, onSignOut: _confirmSignOut, onOpenInbox: () => _go(2)),
  ];

  CircleHub get hub => widget.hub;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _wasSignedIn = hub.signedIn;
    hub.addListener(_onHub);
    openInboxRequest.addListener(_openInbox);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    hub.removeListener(_onHub);
    openInboxRequest.removeListener(_openInbox);
    _shelf.dispose();
    _idle.dispose();
    super.dispose();
  }

  /// 登录成功：关掉登录页；退出账号：关掉会话页等所有推入页面
  void _onHub() {
    _shelf.bind(hub.focus ?? _idle);
    if (hub.signedIn != _wasSignedIn) {
      _wasSignedIn = hub.signedIn;
      widget.navKey.currentState?.popUntil((r) => r.isFirst);
    }
  }

  /// 悬浮胶囊点击：关闭推入的页面，切到消息页
  void _openInbox() {
    widget.navKey.currentState?.popUntil((r) => r.isFirst);
    _go(2);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused && widget.prefs.autoHide && hub.callChat == null) {
      widget.navKey.currentState?.popUntil((r) => r.isFirst);
      if (_tab != 0) setState(() => _tab = 0);
    }
  }

  void _go(int i) {
    if (i == _tab) return;
    HapticFeedback.selectionClick();
    setState(() => _tab = i);
  }

  Future<void> _confirmSignOut(BuildContext context) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('退出登录？'),
        content: const Text('所有圈子会断开，内存里的消息立即清除。圈子列表保留在本机，下次用同样的用户名和密码登录会自动回来。'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('取消')),
          TextButton(onPressed: () => Navigator.pop(ctx, true), style: TextButton.styleFrom(foregroundColor: context.pal.bad), child: const Text('退出')),
        ],
      ),
    );
    if (ok == true) {
      await widget.prefs.setAutoLogin(false);
      await hub.signOut();
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    return PopScope(
      canPop: _tab == 0,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _go(0);
      },
      child: Scaffold(
          extendBody: true,
          body: Stack(children: [
            for (var i = 0; i < _pages.length; i++)
              _TabView(active: i == _tab, child: _pages[i]),
          ]),
          bottomNavigationBar: Frosted(
            opacity: 0.88,
            child: DecoratedBox(
              decoration: BoxDecoration(border: Border(top: BorderSide(color: p.line, width: 0.6))),
              child: ListenableBuilder(
                listenable: hub,
                builder: (context, _) => NavigationBar(
                  selectedIndex: _tab,
                  onDestinationSelected: _go,
                  labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
                  destinations: [
                    _dest(Icons.explore_outlined, Icons.explore_rounded, '发现'),
                    _dest(Icons.collections_bookmark_outlined, Icons.collections_bookmark_rounded, '书架'),
                    _dest(Icons.mail_outline_rounded, Icons.mail_rounded, '消息', count: hub.unreadTotal),
                    _dest(Icons.person_outline_rounded, Icons.person_rounded, '我的'),
                  ],
                ),
              ),
            ),
          ),
      ),
    );
  }

  NavigationDestination _dest(IconData icon, IconData sel, String label, {int count = 0}) {
    final p = context.pal;
    Widget wrap(IconData i, Color c) => WithBadge(count: count, ring: p.bg, top: -7, right: -13, child: Icon(i, color: c, size: 25));
    return NavigationDestination(icon: wrap(icon, p.muted), selectedIcon: wrap(sel, p.text), label: label);
  }
}

/// 标签页切换：保留各页状态，淡入 + 轻微上移
class _TabView extends StatelessWidget {
  const _TabView({required this.active, required this.child});
  final bool active;
  final Widget child;
  @override
  Widget build(BuildContext context) => IgnorePointer(
        ignoring: !active,
        child: AnimatedOpacity(
            opacity: active ? 1 : 0,
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOut,
            child: AnimatedSlide(
              offset: active ? Offset.zero : const Offset(0, 0.015),
              duration: const Duration(milliseconds: 260),
              curve: Curves.easeOutCubic,
              child: child,
            ),
          ),
      );
}
