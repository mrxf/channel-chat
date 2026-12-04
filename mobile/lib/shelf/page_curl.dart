// 仿真翻书：页角被掀起、沿折线翻过去的效果（不是整页绕书脊转）
//
// 几何：页角 C 被拉到点 T，折线是 C、T 连线的垂直平分线。
//   - 折线靠书脊一侧：当前页还留着的部分
//   - 折线靠页角一侧：被掀起来的部分，露出下面那页
//   - 掀起来的部分沿折线镜像过来盖在当前页上，就是翻过来的纸背（淡淡透出反向的字）
import 'dart:math' as math;

import 'package:flutter/material.dart';

class PageCurl extends StatelessWidget {
  const PageCurl({
    super.key,
    required this.top,
    required this.under,
    required this.progress,
    required this.back,
    this.fromBottom = true,
    this.lift = 0.12,
  });

  /// 正在翻走的那页、下面露出来的那页
  final Widget top, under;

  /// 0 = 还没翻，1 = 完全翻过去
  final double progress;

  /// 纸背颜色
  final Color back;

  /// 从下角翻（否则上角）
  final bool fromBottom;

  /// 页角被提起的高度（占页高的比例，手指位置决定）
  final double lift;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, box) {
      final size = Size(box.maxWidth, box.maxHeight);
      final g = CurlGeometry.of(size, progress.clamp(0.0, 1.0), fromBottom: fromBottom, lift: lift);
      if (g == null) return top;
      return Stack(fit: StackFit.expand, children: [
        under,
        // 下面那页上靠近折线的阴影
        CustomPaint(painter: _UnderShadow(g)),
        // 当前页剩下的部分
        ClipPath(clipper: _PolyClip(g.keep), child: top),
        // 纸背投在当前页上的阴影
        CustomPaint(painter: _FlapShadow(g)),
        // 纸背：镜像过来的那块，底色 + 透出来的反字 + 光照
        Transform(
          transform: g.reflect,
          child: ClipPath(
            clipper: _PolyClip(g.lifted),
            child: Stack(fit: StackFit.expand, children: [
              ColoredBox(color: back),
              Opacity(opacity: 0.07, child: top),
            ]),
          ),
        ),
        CustomPaint(painter: _FlapLight(g)),
      ]);
    });
  }
}

/// 翻页的几何计算（单独拿出来方便测试）
class CurlGeometry {
  CurlGeometry._(this.size, this.m, this.n, this.keep, this.lifted, this.flap);
  final Size size;
  final Offset m, n; // 折线上一点、指向页角的法向量
  final List<Offset> keep, lifted, flap; // 当前页剩下的、被掀起的（原位置）、纸背（镜像后）

  /// 折线方向
  Offset get dir => Offset(-n.dy, n.dx);

  Matrix4 get reflect {
    // 关于折线的镜像：P' = P − 2((P − M)·n) n
    final a = 1 - 2 * n.dx * n.dx, b = -2 * n.dx * n.dy, c = 1 - 2 * n.dy * n.dy;
    final k = 2 * (m.dx * n.dx + m.dy * n.dy);
    return Matrix4.identity()
      ..setEntry(0, 0, a)
      ..setEntry(0, 1, b)
      ..setEntry(1, 0, b)
      ..setEntry(1, 1, c)
      ..setEntry(0, 3, k * n.dx)
      ..setEntry(1, 3, k * n.dy);
  }

  static CurlGeometry? of(Size size, double p, {bool fromBottom = true, double lift = 0.12}) {
    final w = size.width, h = size.height;
    if (p <= 0.001 || w <= 0 || h <= 0) return null;
    final cy = fromBottom ? h : 0.0;
    final c = Offset(w, cy);
    // 页角走的路线：从右边沿弧线拉到书脊左侧，中途被提起
    final up = (fromBottom ? -1 : 1) * lift.clamp(0.0, 0.45) * h * math.sin(p * math.pi);
    var t = Offset(w - p * 2 * w, cy + up);
    // 纸不能被扯离书脊：页角到书脊那一角的距离不超过页宽
    final spine = Offset(0, cy);
    final d = t - spine;
    if (d.distance > w) t = spine + d / d.distance * w;
    if ((c - t).distance < 0.5) return null;
    final m = (c + t) / 2;
    final n = (c - t) / (c - t).distance;
    final rect = [Offset.zero, Offset(w, 0), Offset(w, h), Offset(0, h)];
    final keep = _clip(rect, m, n, false);
    final lifted = _clip(rect, m, n, true);
    Offset mirror(Offset q) {
      final s = 2 * ((q - m).dx * n.dx + (q - m).dy * n.dy);
      return q - n * s;
    }

    return CurlGeometry._(size, m, n, keep, lifted, lifted.map(mirror).toList());
  }

  /// 多边形和半平面求交（Sutherland–Hodgman，只切一刀）
  static List<Offset> _clip(List<Offset> poly, Offset m, Offset n, bool cornerSide) {
    double side(Offset q) {
      final v = (q - m).dx * n.dx + (q - m).dy * n.dy;
      return cornerSide ? v : -v;
    }

    final out = <Offset>[];
    for (var i = 0; i < poly.length; i++) {
      final a = poly[i], b = poly[(i + 1) % poly.length];
      final sa = side(a), sb = side(b);
      if (sa >= 0) out.add(a);
      if ((sa >= 0) != (sb >= 0)) out.add(a + (b - a) * (sa / (sa - sb)));
    }
    return out;
  }
}

Path _path(List<Offset> pts) => pts.length < 3 ? Path() : (Path()..addPolygon(pts, true));

class _PolyClip extends CustomClipper<Path> {
  _PolyClip(this.pts);
  final List<Offset> pts;
  @override
  Path getClip(Size size) => _path(pts);
  @override
  bool shouldReclip(_PolyClip old) => true;
}

/// 被掀开处、下面那页靠折线的地方暗一点，越往外越亮
class _UnderShadow extends CustomPainter {
  _UnderShadow(this.g);
  final CurlGeometry g;
  @override
  void paint(Canvas canvas, Size size) {
    if (g.lifted.length < 3) return;
    final reach = math.min(60.0, size.width * 0.18);
    canvas.save();
    canvas.clipPath(_path(g.lifted));
    canvas.drawRect(
      Offset.zero & size,
      Paint()..shader = LinearGradient(colors: [Colors.black.withValues(alpha: 0.32), Colors.black.withValues(alpha: 0)]).createShader(Rect.fromPoints(g.m, g.m + g.n * reach)),
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_UnderShadow old) => true;
}

/// 纸背投在当前页上的柔和阴影
class _FlapShadow extends CustomPainter {
  _FlapShadow(this.g);
  final CurlGeometry g;
  @override
  void paint(Canvas canvas, Size size) {
    if (g.flap.length < 3) return;
    canvas.save();
    canvas.clipPath(_path(g.keep));
    canvas.drawPath(_path(g.flap), Paint()
      ..color = Colors.black.withValues(alpha: 0.22)
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 10));
    canvas.restore();
  }

  @override
  bool shouldRepaint(_FlapShadow old) => true;
}

/// 纸背的光照：折线处卷起、偏暗，中间最亮，边缘略暗
class _FlapLight extends CustomPainter {
  _FlapLight(this.g);
  final CurlGeometry g;
  @override
  void paint(Canvas canvas, Size size) {
    if (g.flap.length < 3) return;
    // 纸背在折线的书脊一侧：沿 -n 方向，测出最远点决定渐变长度
    var far = 1.0;
    for (final q in g.flap) {
      far = math.max(far, -((q - g.m).dx * g.n.dx + (q - g.m).dy * g.n.dy));
    }
    canvas.save();
    canvas.clipPath(_path(g.flap));
    canvas.drawRect(
      Offset.zero & size,
      Paint()
        ..shader = LinearGradient(
          colors: [
            Colors.black.withValues(alpha: 0.20),
            Colors.white.withValues(alpha: 0.10),
            Colors.black.withValues(alpha: 0.0),
            Colors.black.withValues(alpha: 0.10),
          ],
          stops: const [0, 0.18, 0.6, 1],
        ).createShader(Rect.fromPoints(g.m, g.m - g.n * far)),
    );
    // 折线本身一条细细的高光
    canvas.drawLine(g.m - g.dir * size.longestSide * 2, g.m + g.dir * size.longestSide * 2, Paint()
      ..color = Colors.black.withValues(alpha: 0.12)
      ..strokeWidth = 1);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_FlapLight old) => true;
}
