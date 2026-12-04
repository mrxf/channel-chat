// 账号与圈子号（与手机端 mobile/lib/circle/identity.dart 逐字节一致）
//
//   accountKey  = scrypt(NFKC(小写去空白的用户名) ‖ 0x00 ‖ NFKC(密码), salt 'folio-account/v1', N=2^15, r=8, p=1, 32B)
//   用户 ID     = Crockford Base32(HKDF(accountKey, 'uid', 5B)) 前 5 位   —— 只在本机展示
//   圈内成员 ID = hex(HKDF(accountKey, 'cid:' ‖ 房间 ID, 8B))            —— 每个圈子不同，跨圈子无法关联
// 圈子号：随机 80 位，Crockford Base32 16 位，XXXX-XXXX-XXXX-XXXX；本身就是加密口令，旧版客户端可当会话口令输入。
import { scryptAsync } from '@noble/hashes/scrypt.js';
import { hkdf } from '@noble/hashes/hkdf.js';
import { sha256 } from '@noble/hashes/sha2.js';
import { bytesToHex } from '@noble/hashes/utils.js';
import { randomBytes } from '@noble/ciphers/utils.js';

const enc = new TextEncoder();
const ALPHABET = '0123456789ABCDEFGHJKMNPQRSTVWXYZ';
const sub = (key, info, len) => hkdf(sha256, key, undefined, enc.encode(info), len);

export function base32(bytes) {
  let out = '', buf = 0, bits = 0;
  for (const b of bytes) {
    buf = ((buf << 8) | b) & 0xffff;
    bits += 8;
    while (bits >= 5) { out += ALPHABET[(buf >> (bits - 5)) & 31]; bits -= 5; }
  }
  if (bits > 0) out += ALPHABET[(buf << (5 - bits)) & 31];
  return out;
}

export const normalizeUsername = (u) => String(u).normalize('NFKC').trim().toLowerCase().replace(/\s+/g, '');

export async function deriveAccountKey(username, password) {
  const user = enc.encode(normalizeUsername(username));
  const pass = enc.encode(String(password).normalize('NFKC'));
  const input = new Uint8Array(user.length + 1 + pass.length);
  input.set(user);
  input.set(pass, user.length + 1);
  const key = await scryptAsync(input, 'folio-account/v1', { N: 2 ** 15, r: 8, p: 1, dkLen: 32 });
  input.fill(0);
  return key;
}

export const userIdOf = (key) => base32(sub(key, 'uid', 5)).slice(0, 5);
export const circleCid = (key, roomId) => bytesToHex(sub(key, `cid:${roomId}`, 8));
export const shortTag = (cid) => base32(sub(enc.encode(cid), 'tag', 4)).slice(0, 5);

const group4 = (s) => s.match(/.{4}/g).join('-');
export const newCircleCode = () => group4(base32(randomBytes(10)));

/** 16 位圈子号容忍空格 / 短横线 / 大小写 / I L O 混淆，统一成规范形式；其他字符串当旧版会话口令原样使用 */
export function normalizeCircleCode(input) {
  const raw = String(input).trim();
  const s = raw.toUpperCase().replace(/[\s\-_]/g, '').replace(/[IL]/g, '1').replace(/O/g, '0');
  if (s.length === 16 && [...s].every((c) => ALPHABET.includes(c))) return group4(s);
  return raw;
}

export const isCircleCode = (s) => /^[0-9A-HJKMNP-TV-Z]{4}(-[0-9A-HJKMNP-TV-Z]{4}){3}$/.test(s);
