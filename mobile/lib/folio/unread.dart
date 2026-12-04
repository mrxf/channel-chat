// 新消息感知：底栏数字角标、返回按钮角标、离开首页时的悬浮「新消息」胶囊
//
// 消息是核心功能：无论停在文章、搜索还是设置页，都要能及时看到未读数，并一键回到消息页
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../chat/chat_controller.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';

/// 全局未读数（已登录时等于 chat.unreadTotal，未登录为 0），由 [UnreadHub] 维护
final unreadCount = ValueNotifier<int>(0);

/// 请求回到消息页：FolioShell 监听，收到后关闭推入页面并切到「消息」标签
final openInboxRequest = ValueNotifier<int>(0);

String badgeText(int n) => n > 99 ? '99+' : '$n';

/// 红底白字数字角标，最多显示 99+；出现时弹入，数字变化时轻微跳动
class CountBadge extends StatelessWidget {
  const CountBadge({super.key, required this.count, this.ring});
  final int count;

  /// 外圈描边色（与背景同色），让角标压在图标上时边缘清晰
  final Color? ring;

  @override
  Widget build(BuildContext context) {
    final text = badgeText(count);
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 260),
      switchInCurve: Curves.easeOutBack,
      switchOutCurve: Curves.easeIn,
      transitionBuilder: (child, a) => ScaleTransition(scale: a, child: child),
      child: count <= 0
          ? const SizedBox.shrink(key: ValueKey('none'))
          : Container(
              key: ValueKey(text),
              constraints: const BoxConstraints(minWidth: 19),
              height: 19,
              padding: EdgeInsets.symmetric(horizontal: text.length > 1 ? 5.5 : 0),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: brand,
                borderRadius: BorderRadius.circular(10),
                border: ring == null ? null : Border.all(color: ring!, width: 1.6),
                boxShadow: [BoxShadow(color: brand.withValues(alpha: 0.35), blurRadius: 6, offset: const Offset(0, 2))],
              ),
              child: Text(
                text,
                style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w700, height: 1.1, fontFeatures: [FontFeature.tabularFigures()]),
              ),
            ),
    );
  }
}

/// 在 child 右上角叠一个数字角标（向左生长，不会超出屏幕右缘）
class WithBadge extends StatelessWidget {
  const WithBadge({super.key, required this.child, required this.count, this.ring, this.top = -6, this.right = -10});
  final Widget child;
  final int count;
  final Color? ring;
  final double top, right;

  @override
  Widget build(BuildContext context) => Stack(clipBehavior: Clip.none, children: [
        child,
        Positioned(top: top, right: right, child: IgnorePointer(child: CountBadge(count: count, ring: ring))),
      ]);
}

/// 记录导航栈深度：只有离开首页（推入了文章、搜索等页面）时才显示悬浮胶囊
class RouteDepth extends NavigatorObserver {
  final depth = ValueNotifier<int>(0);
  @override
  void didPush(Route route, Route? previousRoute) => _add(route, 1);
  @override
  void didPop(Route route, Route? previousRoute) => _add(route, -1);
  @override
  void didRemove(Route route, Route? previousRoute) => _add(route, -1);
  @override
  void didReplace({Route? newRoute, Route? oldRoute}) {}

  // 只统计整页路由，弹窗 / 底部面板不算
  void _add(Route route, int d) {
    if (route is! PageRoute) return;
    WidgetsBinding.instance.addPostFrameCallback((_) => depth.value = (depth.value + d).clamp(0, 999));
  }
}

/// 同步 chat 的未读数到 [unreadCount]
class UnreadHub {
  UnreadHub(this.chat) {
    chat.addListener(_sync);
    _sync();
  }
  final ChatController chat;
  void _sync() => unreadCount.value = chat.entered ? chat.unreadTotal : 0;
  void dispose() => chat.removeListener(_sync);
}

/// 不在首页、也不在会话页时，底部浮出「N 条新消息」胶囊，点一下直达消息页
class NewMessagePill extends StatefulWidget {
  const NewMessagePill({super.key, required this.chat, required this.depth});
  final ChatController chat;
  final ValueNotifier<int> depth;
  @override
  State<NewMessagePill> createState() => _NewMessagePillState();
}

class _NewMessagePillState extends State<NewMessagePill> with SingleTickerProviderStateMixin {
  late final _bump = AnimationController(vsync: this, duration: const Duration(milliseconds: 420));
  int _last = 0;

  @override
  void initState() {
    super.initState();
    unreadCount.addListener(_onCount);
    _last = unreadCount.value;
  }

  void _onCount() {
    final n = unreadCount.value;
    if (n > _last && _visible) {
      _bump.forward(from: 0);
      HapticFeedback.lightImpact();
    }
    _last = n;
  }

  bool get _visible => unreadCount.value > 0 && widget.depth.value > 1 && !widget.chat.viewing;

  @override
  void dispose() {
    unreadCount.removeListener(_onCount);
    _bump.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([unreadCount, widget.depth, widget.chat]),
      builder: (context, _) {
        final show = _visible && !widget.chat.call.active;
        final n = unreadCount.value;
        final p = context.pal;
        return Positioned(
          left: 0,
          right: 0,
          bottom: MediaQuery.paddingOf(context).bottom + 34,
          child: IgnorePointer(
            ignoring: !show,
            child: AnimatedSlide(
              offset: show ? Offset.zero : const Offset(0, 1.6),
              duration: const Duration(milliseconds: 380),
              curve: show ? Curves.easeOutBack : Curves.easeInCubic,
              child: AnimatedOpacity(
                opacity: show ? 1 : 0,
                duration: const Duration(milliseconds: 220),
                child: Center(
                  child: ScaleTransition(
                    scale: TweenSequence([
                      TweenSequenceItem(tween: Tween(begin: 1.0, end: 1.08).chain(CurveTween(curve: Curves.easeOut)), weight: 35),
                      TweenSequenceItem(tween: Tween(begin: 1.08, end: 1.0).chain(CurveTween(curve: Curves.elasticOut)), weight: 65),
                    ]).animate(_bump),
                    child: Pressable(
                      haptic: true,
                      scale: 0.94,
                      onTap: () => openInboxRequest.value++,
                      child: Material(
                        type: MaterialType.transparency,
                        child: Container(
                          padding: const EdgeInsets.fromLTRB(8, 7, 14, 7),
                          decoration: BoxDecoration(
                            color: p.text,
                            borderRadius: BorderRadius.circular(24),
                            boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.22), blurRadius: 18, offset: const Offset(0, 6))],
                          ),
                          child: Row(mainAxisSize: MainAxisSize.min, children: [
                            Container(
                              width: 26,
                              height: 26,
                              decoration: const BoxDecoration(color: brand, shape: BoxShape.circle),
                              child: const Icon(Icons.mail_rounded, size: 15, color: Colors.white),
                            ),
                            const SizedBox(width: 9),
                            Text('${badgeText(n)} 条新消息', style: TextStyle(color: p.bg, fontSize: 14, fontWeight: FontWeight.w600)),
                            const SizedBox(width: 4),
                            Icon(Icons.chevron_right_rounded, size: 18, color: p.bg.withValues(alpha: 0.7)),
                          ]),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
