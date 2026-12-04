// 书摊：书的元数据、正文规范化、分章与 Markdown 轻量解析
//
// 与桌面端 src/shelf.js 保持一致：
//   - 书 ID = sha256(规范化正文的 UTF-8) 的前 16 位十六进制，接收方据此校验正文没被篡改
//   - 规范化：去 BOM、\r\n / \r → \n、去掉首尾空白
import 'dart:convert';
import 'dart:typed_data';

import 'package:pointycastle/digests/sha256.dart';

/// 封面底图数量（assets/shelf/cover-01.jpg … cover-12.jpg）
const coverCount = 12;
const maxBooks = 30;
const maxTitle = 40;
const maxBookChars = 8 * 1024 * 1024;

/// 文章：单篇、不分章，显示在发现页文章流里；限制篇幅
const maxArticleChars = 30000;
const maxArticleBytes = 256 * 1024;

String normalizeText(String s) {
  if (s.startsWith('﻿')) s = s.substring(1);
  return s.replaceAll('\r\n', '\n').replaceAll('\r', '\n').trim();
}

String bookId(String normalized) {
  final h = SHA256Digest().process(Uint8List.fromList(utf8.encode(normalized)));
  return h.take(8).map((b) => b.toRadixString(16).padLeft(2, '0')).join();
}

/// 文件名 → 书名：去扩展名、去常见的下划线 / 书名号
String titleFromFile(String name) {
  var t = name.replaceAll(RegExp(r'\.(txt|md|markdown)$', caseSensitive: false), '');
  t = t.replaceAll(RegExp(r'[_]+'), ' ').replaceAll(RegExp(r'^[《\s]+|[》\s]+$'), '').trim();
  return clampTitle(t.isEmpty ? '未命名' : t);
}

String clampTitle(String t) {
  t = t.replaceAll(RegExp(r'\s+'), ' ').trim();
  return t.length > maxTitle ? t.substring(0, maxTitle) : t;
}

/// 按书名稳定地挑一张封面
int coverFor(String title) {
  var h = 7;
  for (final c in title.codeUnits) {
    h = (h * 31 + c) & 0x7fffffff;
  }
  return h % coverCount;
}

/// 字数：中文按字，英文按词
int countWords(String s) {
  final cjk = RegExp(r'[㐀-鿿豈-﫿]').allMatches(s).length;
  final latin = RegExp(r'[A-Za-z0-9]+').allMatches(s).length;
  return cjk + latin;
}

String fmtWords(int n) => n >= 10000 ? '${(n / 10000).toStringAsFixed(n >= 100000 ? 0 : 1)} 万字' : '$n 字';

/// 书摊上广播出去的一本书（不含正文）
class BookMeta {
  BookMeta({
    required this.id,
    required this.title,
    required this.intro,
    required this.words,
    required this.chapters,
    required this.cover,
    required this.fmt,
    required this.size,
    this.kind = 'book',
  });
  final String id;
  String title;
  final String intro;
  final int words, chapters, size;
  int cover;
  final String fmt; // 'txt' | 'md'
  final String kind; // 'book' | 'article'
  bool get isArticle => kind == 'article';

  Map<String, dynamic> toJson() => {'id': id, 'title': title, 'intro': intro, 'words': words, 'ch': chapters, 'cover': cover, 'fmt': fmt, 'size': size, 'kind': kind};

  static final _idRe = RegExp(r'^[a-f0-9]{16}$');

  /// 收到的元数据一律当作不可信输入
  static BookMeta? sanitize(Object? o) {
    if (o is! Map) return null;
    final id = o['id'], title = o['title'];
    if (id is! String || !_idRe.hasMatch(id) || title is! String || title.trim().isEmpty) return null;
    int n(Object? v, int max) => v is num ? v.toInt().clamp(0, max) : 0;
    final intro = o['intro'] is String ? o['intro'] as String : '';
    return BookMeta(
      id: id,
      title: clampTitle(title),
      intro: intro.length > 120 ? intro.substring(0, 120) : intro,
      words: n(o['words'], 1 << 30),
      chapters: n(o['ch'], 100000),
      cover: n(o['cover'], coverCount - 1),
      fmt: o['fmt'] == 'md' ? 'md' : 'txt',
      size: n(o['size'], 1 << 30),
      kind: o['kind'] == 'article' ? 'article' : 'book',
    );
  }

  static BookMeta fromText({required String text, required String title, required String fmt, String kind = 'book'}) {
    final chs = kind == 'article' ? const [Chapter('', '')] : splitChapters(text, fmt);
    final t = clampTitle(title);
    return BookMeta(
      id: bookId(text),
      title: t,
      intro: makeIntro(text, fmt),
      words: countWords(text),
      chapters: chs.length,
      cover: coverFor(t),
      fmt: fmt,
      size: utf8.encode(text).length,
      kind: kind,
    );
  }
}

/// 简介：取正文开头（跳过标题行、Markdown 符号）约 60 字
String makeIntro(String text, String fmt) {
  final lines = text.split('\n').map((l) => l.trim()).where((l) => l.isNotEmpty);
  final buf = StringBuffer();
  for (final l in lines) {
    if (_chapterRe.hasMatch(l) || (fmt == 'md' && l.startsWith('#'))) continue;
    buf.write(fmt == 'md' ? stripInline(l.replaceFirst(RegExp(r'^([-*+]|\d+[.)])\s+'), '')) : l);
    if (buf.length >= 60) break;
  }
  final s = buf.toString();
  return s.length > 60 ? '${s.substring(0, 60)}…' : s;
}

/// 阅读用的分章：文章整篇一章，标题用文章名
List<Chapter> chaptersFor(BookMeta m, String text) => m.isArticle ? [Chapter(m.title, text)] : splitChapters(text, m.fmt);

class Chapter {
  const Chapter(this.title, this.body);
  final String title;
  final String body;
}

final _chapterRe = RegExp(
  r'^\s*(第\s*[0-9零〇一二两三四五六七八九十百千万]+\s*[章节回卷集部篇幕话].{0,30}|序章.{0,20}|序言|楔子.{0,20}|引子|尾声.{0,20}|后记|番外.{0,24}|Chapter\s+\d+.{0,30}|CHAPTER\s+\d+.{0,30})$',
);

/// 分章：txt 按「第X章」等标题行；md 按 # / ## 标题；都没有时按约 6000 字切分
List<Chapter> splitChapters(String text, String fmt) {
  final lines = text.split('\n');
  final out = <Chapter>[];
  String? title;
  final buf = StringBuffer();
  void flush() {
    final body = buf.toString().trim();
    if (title != null || body.isNotEmpty) out.add(Chapter(title ?? '开篇', body));
    buf.clear();
  }

  final isHead = fmt == 'md'
      ? (String l) => RegExp(r'^#{1,2}\s+\S').hasMatch(l)
      : (String l) => l.trim().length <= 40 && _chapterRe.hasMatch(l);
  for (final l in lines) {
    if (isHead(l)) {
      flush();
      title = fmt == 'md' ? stripInline(l.replaceFirst(RegExp(r'^#+\s*'), '')) : l.trim();
    } else {
      buf.writeln(l);
    }
  }
  flush();
  // 只有「开篇」一章且太长：按段落凑约 6000 字一段
  if (out.length <= 1 && text.length > 9000) {
    final paras = text.split(RegExp(r'\n\s*\n|\n'));
    final parts = <Chapter>[];
    final b = StringBuffer();
    for (final p in paras) {
      b.writeln(p);
      if (b.length >= 6000) {
        parts.add(Chapter('第 ${parts.length + 1} 部分', b.toString().trim()));
        b.clear();
      }
    }
    if (b.toString().trim().isNotEmpty) parts.add(Chapter('第 ${parts.length + 1} 部分', b.toString().trim()));
    return parts;
  }
  return out.isEmpty ? [const Chapter('正文', '')] : out;
}

/// 去掉行内 Markdown 标记（粗体、斜体、行内代码、链接、图片）
String stripInline(String s) => s
    .replaceAll(RegExp(r'!\[[^\]]*\]\([^)]*\)'), '')
    .replaceAllMapped(RegExp(r'\[([^\]]*)\]\([^)]*\)'), (m) => m[1]!)
    .replaceAllMapped(RegExp(r'(\*\*|__)(.+?)\1'), (m) => m[2]!)
    .replaceAllMapped(RegExp(r'(\*|_)(.+?)\1'), (m) => m[2]!)
    .replaceAllMapped(RegExp(r'`([^`]*)`'), (m) => m[1]!)
    .replaceAll(RegExp(r'^\s*>\s?'), '')
    .trim();

enum BlockKind { heading, para, quote, rule, item }

class Block {
  const Block(this.kind, this.text, [this.level = 0]);
  final BlockKind kind;
  final String text;
  final int level;
}

/// 正文 → 排版块。txt：每个非空行一段；md：标题 / 引用 / 列表 / 分隔线 / 段落
List<Block> toBlocks(String body, String fmt) {
  final out = <Block>[];
  if (fmt != 'md') {
    for (final l in body.split('\n')) {
      final t = l.trim();
      if (t.isNotEmpty) out.add(Block(BlockKind.para, t));
    }
    return out;
  }
  final para = StringBuffer();
  void flush() {
    final t = para.toString().trim();
    if (t.isNotEmpty) out.add(Block(BlockKind.para, stripInline(t)));
    para.clear();
  }

  var inCode = false;
  for (final raw in body.split('\n')) {
    final l = raw.trimRight();
    if (l.trimLeft().startsWith('```')) {
      flush();
      inCode = !inCode;
      continue;
    }
    if (inCode) {
      out.add(Block(BlockKind.quote, l));
      continue;
    }
    final h = RegExp(r'^(#{1,6})\s+(.*)$').firstMatch(l);
    if (h != null) {
      flush();
      out.add(Block(BlockKind.heading, stripInline(h[2]!), h[1]!.length));
    } else if (RegExp(r'^\s*([-*_])(\s*\1){2,}\s*$').hasMatch(l)) {
      flush();
      out.add(const Block(BlockKind.rule, ''));
    } else if (RegExp(r'^\s*>').hasMatch(l)) {
      flush();
      out.add(Block(BlockKind.quote, stripInline(l)));
    } else if (RegExp(r'^\s*([-*+]|\d+[.)])\s+').hasMatch(l)) {
      flush();
      out.add(Block(BlockKind.item, stripInline(l.replaceFirst(RegExp(r'^\s*([-*+]|\d+[.)])\s+'), ''))));
    } else if (l.trim().isEmpty) {
      flush();
    } else {
      if (para.isNotEmpty) para.write(RegExp(r'[㐀-鿿]$').hasMatch(para.toString()) ? '' : ' ');
      para.write(l.trim());
    }
  }
  flush();
  return out;
}

/// 解码后的文字像不像正文：控制字符和无法识别的字符（U+FFFD）超过 1% 视为乱码 / 二进制（与桌面端 looksLikeText 一致）
bool looksLikeText(String text) {
  final sample = text.length > 200000 ? text.substring(0, 200000) : text;
  if (sample.isEmpty) return false;
  var bad = 0, n = 0;
  for (final c in sample.runes) {
    n++;
    if (c == 0xfffd || (c < 32 && c != 9 && c != 10 && c != 13) || (c >= 0x7f && c < 0xa0)) bad++;
  }
  return bad / n < 0.01;
}
