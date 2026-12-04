// 账号与圈子号（与桌面端 src/identity.js 逐字节一致）
//
// 账号：没有任何服务器存储，用户名 + 密码在本机派生出账号密钥
//   accountKey = scrypt(NFKC(小写去空白的用户名) ‖ 0x00 ‖ NFKC(密码), salt 'folio-account/v1', N=2^15, r=8, p=1, 32B)
//   用户 ID    = Crockford Base32(HKDF(accountKey, 'uid', 5B)) 前 5 位       —— 只在本机「我的」里展示
//   圈内成员 ID = hex(HKDF(accountKey, 'cid:' ‖ 房间 ID, 8B))                —— 每个圈子不同，跨圈子无法关联
// 同一套用户名密码在任何设备上算出的身份都一样；换圈子则完全不同。
//
// 圈子号：随机 80 位，Crockford Base32 16 位，显示为 XXXX-XXXX-XXXX-XXXX。
// 圈子号本身就是加密口令（规范形式带短横线），旧版客户端把它当「会话口令」输入也能进同一个圈子。
import 'dart:convert';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:pointycastle/export.dart' as pc;
import 'package:unorm_dart/unorm_dart.dart' as unorm;

import '../core/crypto.dart';

const _alphabet = '0123456789ABCDEFGHJKMNPQRSTVWXYZ';

String base32(List<int> bytes) {
  final out = StringBuffer();
  var buf = 0, bits = 0;
  for (final b in bytes) {
    buf = (buf << 8) | b;
    bits += 8;
    while (bits >= 5) {
      out.write(_alphabet[(buf >> (bits - 5)) & 31]);
      bits -= 5;
    }
  }
  if (bits > 0) out.write(_alphabet[(buf << (5 - bits)) & 31]);
  return out.toString();
}

String normalizeUsername(String u) => unorm.nfkc(u).trim().toLowerCase().replaceAll(RegExp(r'\s+'), '');

Uint8List _deriveAccount((String, String) a) {
  final user = utf8.encode(normalizeUsername(a.$1));
  final pass = utf8.encode(unorm.nfkc(a.$2));
  final input = Uint8List.fromList([...user, 0, ...pass]);
  final scrypt = pc.Scrypt()..init(pc.ScryptParameters(1 << 15, 8, 1, 32, Uint8List.fromList(utf8.encode('folio-account/v1'))));
  final key = scrypt.process(input);
  input.fillRange(0, input.length, 0);
  return key;
}

/// scrypt 约 1 秒，放后台 isolate
Future<Uint8List> deriveAccountKey(String username, String password) => Isolate.run(() => _deriveAccount((username, password)));
Uint8List deriveAccountKeySync(String username, String password) => _deriveAccount((username, password));

String userIdOf(Uint8List accountKey) => base32(hkdf(accountKey, 'uid', 5)).substring(0, 5);

/// 我在某个圈子里的成员 ID（16 位十六进制，和旧版随机 cid 同格式）
String circleCid(Uint8List accountKey, String roomId) => toHex(hkdf(accountKey, 'cid:$roomId', 8));

/// 任何成员 ID → 5 位短号（界面上展示「#K7Q2M」，便于同名时区分）
String shortTag(String cid) => base32(hkdf(Uint8List.fromList(utf8.encode(cid)), 'tag', 4)).substring(0, 5);

String newCircleCode() {
  final s = base32(randomBytes(10));
  return '${s.substring(0, 4)}-${s.substring(4, 8)}-${s.substring(8, 12)}-${s.substring(12, 16)}';
}

/// 用户输入 → 口令：16 位圈子号（容忍空格 / 短横线 / 大小写 / I L O 混淆）统一成规范形式；其他字符串当作旧版会话口令原样使用
String normalizeCircleCode(String input) {
  final raw = input.trim();
  final s = raw.toUpperCase().replaceAll(RegExp(r'[\s\-_]'), '').replaceAll(RegExp('[IL]'), '1').replaceAll('O', '0');
  if (s.length == 16 && s.split('').every(_alphabet.contains)) {
    return '${s.substring(0, 4)}-${s.substring(4, 8)}-${s.substring(8, 12)}-${s.substring(12, 16)}';
  }
  return raw;
}

bool isCircleCode(String s) => RegExp(r'^[0-9A-HJKMNP-TV-Z]{4}(-[0-9A-HJKMNP-TV-Z]{4}){3}$').hasMatch(s);
