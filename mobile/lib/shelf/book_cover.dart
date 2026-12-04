// 书摊封面：Codex 生成的 12 张底图（顶部米白留白、下方低饱和插画）+ 书名排版
import 'package:flutter/material.dart';

import '../ui/theme.dart';
import 'book.dart';

String coverAsset(int i) =>
    'assets/shelf/cover-${(i % coverCount + 1).toString().padLeft(2, '0')}.jpg';

class BookCover extends StatelessWidget {
  const BookCover({
    super.key,
    required this.title,
    required this.cover,
    this.byline,
    this.radius = 12,
    this.dim = false,
  });
  final String title;
  final int cover;
  final String? byline;
  final double radius;

  /// 挂载人离线 / 已下架时置灰
  final bool dim;

  static const _fallback = [Color(0xFFE9D8C4), Color(0xFFC9A985)];

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, c) {
        final w = c.maxWidth.isFinite ? c.maxWidth : 120.0;
        final s = (w / 150).clamp(0.55, 2.2);
        Widget art = Image.asset(
          coverAsset(cover),
          fit: BoxFit.cover,
          width: double.infinity,
          height: double.infinity,
          gaplessPlayback: true,
          errorBuilder: (_, _, _) => const DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                colors: _fallback,
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
            ),
          ),
        );
        if (dim) {
          art = ColorFiltered(
            colorFilter: const ColorFilter.matrix([
              0.33,
              0.33,
              0.33,
              0,
              20,
              0.33,
              0.33,
              0.33,
              0,
              20,
              0.33,
              0.33,
              0.33,
              0,
              20,
              0,
              0,
              0,
              1,
              0,
            ]),
            child: art,
          );
        }
        return ClipRRect(
          borderRadius: BorderRadius.circular(radius),
          child: Stack(
            fit: StackFit.expand,
            children: [
              art,
              // 书脊高光
              Positioned(
                left: 0,
                top: 0,
                bottom: 0,
                width: 7 * s,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      colors: [
                        Colors.black.withValues(alpha: 0.18),
                        Colors.white.withValues(alpha: 0.10),
                        Colors.transparent,
                      ],
                    ),
                  ),
                ),
              ),
              // 书名：直接排在底图顶部的米白留白里
              if (title.isNotEmpty)
                Positioned(
                  left: 15 * s,
                  right: 14 * s,
                  top: 20 * s,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        title,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontFamily: serifFamily,
                          fontSize: 16 * s,
                          height: 1.3,
                          fontWeight: FontWeight.w800,
                          color: const Color(0xFF26241F),
                          letterSpacing: 0.6,
                        ),
                      ),
                      SizedBox(height: 8 * s),
                      Container(
                        width: 14 * s,
                        height: 2 * s,
                        color: dim ? const Color(0xFF8A8A8A) : brand,
                      ),
                      if (byline != null && byline!.isNotEmpty) ...[
                        SizedBox(height: 6 * s),
                        Text(
                          byline!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 9.5 * s,
                            letterSpacing: 1,
                            color: const Color(0xFF7A746A),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}
