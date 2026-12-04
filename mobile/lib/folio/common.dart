// 拾页通用组件：封面图、大标题、分段切换、页面转场
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../ui/theme.dart';
import 'articles.dart';

/// 文章封面：资源缺失时退化为按 id 取色的渐变，不会出现破图
class Cover extends StatelessWidget {
  const Cover({super.key, required this.article, this.radius = 0, this.fit = BoxFit.cover});
  final Article article;
  final double radius;
  final BoxFit fit;

  static const _fallback = [
    [Color(0xFFE9D8C4), Color(0xFFC9A985)],
    [Color(0xFFD6E0DA), Color(0xFF8FA89B)],
    [Color(0xFFDCD6E8), Color(0xFF9A8FB8)],
    [Color(0xFFE8D3CF), Color(0xFFC0857A)],
  ];

  @override
  Widget build(BuildContext context) {
    final g = _fallback[article.id.hashCode % _fallback.length];
    final fb = DecoratedBox(decoration: BoxDecoration(gradient: LinearGradient(colors: g, begin: Alignment.topLeft, end: Alignment.bottomRight)));
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: Image.asset(
        article.cover,
        fit: fit,
        width: double.infinity,
        height: double.infinity,
        gaplessPlayback: true,
        errorBuilder: (_, _, _) => fb,
        frameBuilder: (_, child, frame, sync) => sync
            ? child
            : AnimatedOpacity(opacity: frame == null ? 0 : 1, duration: const Duration(milliseconds: 280), child: frame == null ? fb : child),
      ),
    );
  }
}

/// 页面顶部的大标题（衬线体），带可选副标题和右侧操作
class LargeTitle extends StatelessWidget {
  const LargeTitle({super.key, required this.title, this.overline, this.actions = const []});
  final String title;
  final String? overline;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    return Padding(
      padding: const EdgeInsets.fromLTRB(22, 12, 12, 8),
      child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            if (overline != null)
              Text(overline!, style: TextStyle(fontSize: 12.5, letterSpacing: 0.6, fontWeight: FontWeight.w600, color: p.muted)),
            if (overline != null) const SizedBox(height: 2),
            Text(title, style: TextStyle(fontFamily: serifFamily, fontSize: 32, height: 1.15, fontWeight: FontWeight.w700, color: p.text, letterSpacing: 0.5)),
          ]),
        ),
        ...actions,
      ]),
    );
  }
}

/// 下划线式分段切换（带滑动指示条）
class UnderlineTabs extends StatelessWidget {
  const UnderlineTabs({super.key, required this.tabs, required this.index, required this.onChanged, this.badges = const {}});
  final List<String> tabs;
  final int index;
  final ValueChanged<int> onChanged;
  final Map<int, bool> badges;

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    return SizedBox(
      height: 44,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 22),
        itemCount: tabs.length,
        separatorBuilder: (_, _) => const SizedBox(width: 22),
        itemBuilder: (_, i) {
          final sel = i == index;
          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => onChanged(i),
            child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
              Row(mainAxisSize: MainAxisSize.min, children: [
                AnimatedDefaultTextStyle(
                  duration: const Duration(milliseconds: 200),
                  style: TextStyle(fontSize: sel ? 16 : 15, fontWeight: sel ? FontWeight.w700 : FontWeight.w500, color: sel ? p.text : p.muted),
                  child: Text(tabs[i]),
                ),
                if (badges[i] == true) ...[
                  const SizedBox(width: 4),
                  Container(width: 6, height: 6, decoration: const BoxDecoration(color: brand, shape: BoxShape.circle)),
                ],
              ]),
              const SizedBox(height: 6),
              AnimatedContainer(
                duration: const Duration(milliseconds: 260),
                curve: Curves.easeOutCubic,
                width: sel ? 18 : 0,
                height: 3,
                decoration: BoxDecoration(color: brand, borderRadius: BorderRadius.circular(2)),
              ),
            ]),
          );
        },
      ),
    );
  }
}

/// 毛玻璃底
class Frosted extends StatelessWidget {
  const Frosted({super.key, required this.child, this.opacity = 0.82});
  final Widget child;
  final double opacity;
  @override
  Widget build(BuildContext context) => ClipRect(
        child: BackdropFilter(
          filter: ui.ImageFilter.blur(sigmaX: 24, sigmaY: 24),
          child: ColoredBox(color: context.pal.bg.withValues(alpha: opacity), child: child),
        ),
      );
}

/// 统一的推入转场：右侧滑入 + 淡入，支持左缘滑动返回（Cupertino 风格手感）
Route<T> folioRoute<T>(Widget page) => PageRouteBuilder<T>(
      transitionDuration: const Duration(milliseconds: 380),
      reverseTransitionDuration: const Duration(milliseconds: 300),
      pageBuilder: (_, _, _) => page,
      transitionsBuilder: (_, a, b, child) {
        final curve = CurvedAnimation(parent: a, curve: Curves.easeOutCubic, reverseCurve: Curves.easeInCubic);
        return SlideTransition(
          position: Tween(begin: const Offset(0.18, 0), end: Offset.zero).animate(curve),
          child: FadeTransition(opacity: curve, child: child),
        );
      },
    );

String fmtCount(int n) => n >= 10000 ? '${(n / 10000).toStringAsFixed(1)}万' : (n >= 1000 ? '${(n / 1000).toStringAsFixed(1)}k' : '$n');

String todayLabel() {
  final d = DateTime.now();
  const w = ['一', '二', '三', '四', '五', '六', '日'];
  return '${d.month}月${d.day}日 · 星期${w[d.weekday - 1]}';
}
