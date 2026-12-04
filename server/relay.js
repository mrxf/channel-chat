// 纯内存密文中继：只认识房间 ID（口令 / 圈子号派生的哈希）和随机连接 ID。
// 不解密、不记录内容、不落盘。进程退出即一切消失。
//
// 一条连接可以同时在多个房间（圈子）里：
//   旧协议  {type:'join', room}          离开其他房间，只留在这一个（老客户端）
//   新协议  {type:'sub', room} / {type:'unsub', room}   增加 / 退出一个房间（最多 MAX_SUBS 个）
// 同一条连接在每个房间里分配不同的随机 ID，同房间的人无法据此看出他还在哪些别的房间。
// 服务器下发的房间事件都带 room 字段（老客户端忽略多余字段）。
//
// 二进制帧（加密的附件分块，服务器不解密）：
//   旧：  [0x02][目标连接 ID 6B][分块]  定向；其他首字节 = 原样广播给同房间
//   新：  [0x10][房间 ID 32B][旧格式的帧]   指明房间；发给新客户端时也带 [0x10][房间 32B] 前缀，发给老客户端去掉前缀
import { WebSocketServer } from 'ws';
import { randomBytes } from 'node:crypto';

const MAX_PAYLOAD = 256 * 1024;
const ROOM_RE = /^[a-f0-9]{64}$/;
const MAX_SUBS = 16;
const RATE_WINDOW = 5000;
const RATE_MAX_TEXT = 60;               // 每连接每房间每 5 秒：文本帧上限（多房间时按房间数放宽）
const RATE_MAX_BYTES = 100 * 1024 * 1024; // 每连接每 5 秒：总字节上限（附件分块）
const SLOW_PEER_BYTES = 64 * 1024 * 1024; // 接收方积压超过此值时丢弃其二进制帧，避免拖垮服务器
const DIRECT = 0x02;      // 定向二进制帧的首字节
const DIRECT_HEAD = 7;    // 0x02 + 6 字节连接 ID
const ROOMED = 0x10;      // 带房间的二进制帧
const ROOMED_HEAD = 33;   // 0x10 + 32 字节房间 ID

/**
 * @param {import('node:http').Server} httpServer
 * @param {{ path?: string, getWelcome?: () => object, onStats?: (s: {clients:number, rooms:number}) => void }} opts
 */
export function attachRelay(httpServer, { debug = false, path = '/ws', getWelcome = () => ({}), onStats = () => {} } = {}) {
  const wss = new WebSocketServer({ noServer: true, maxPayload: MAX_PAYLOAD });
  /** 房间 → (该房间内的连接 ID → 连接) @type {Map<string, Map<string, import('ws').WebSocket>>} */
  const rooms = new Map();
  const stats = () => onStats({ clients: wss.clients.size, rooms: rooms.size });

  httpServer.on('upgrade', (req, socket, head) => {
    const url = new URL(req.url || '/', 'http://x');
    if (url.pathname !== path) return socket.destroy();
    wss.handleUpgrade(req, socket, head, (ws) => wss.emit('connection', ws, req));
  });

  const send = (ws, obj) => ws.readyState === ws.OPEN && ws.send(JSON.stringify(obj));
  const broadcast = (room, obj, exceptId) => {
    const data = JSON.stringify(obj);
    for (const [id, peer] of rooms.get(room) || []) if (id !== exceptId && peer.readyState === peer.OPEN) peer.send(data);
  };

  const leaveRoom = (ws, room) => {
    const id = ws.subs.get(room);
    if (!id) return;
    ws.subs.delete(room);
    const members = rooms.get(room);
    if (!members) return;
    members.delete(id);
    if (members.size === 0) rooms.delete(room);
    else broadcast(room, { type: 'leave', room, id, count: members.size });
  };
  const leaveAll = (ws) => { for (const room of [...ws.subs.keys()]) leaveRoom(ws, room); };

  const joinRoom = (ws, room) => {
    if (ws.subs.has(room)) leaveRoom(ws, room); // 重复订阅 = 重新进入（换新 ID，和重连一致）
    const id = randomBytes(6).toString('hex');
    ws.subs.set(room, id);
    if (!rooms.has(room)) rooms.set(room, new Map());
    const members = rooms.get(room);
    members.set(id, ws);
    send(ws, { type: 'joined', room, id, count: members.size });
    broadcast(room, { type: 'join', room, id, count: members.size }, id);
    stats();
  };

  /** 消息属于哪个房间：带 room 用 room（必须已订阅）；不带时只有一个房间的连接（老客户端）默认那个 */
  const roomOf = (ws, room) => {
    if (typeof room === 'string') return ws.subs.has(room) ? room : null;
    return ws.subs.size === 1 ? ws.subs.keys().next().value : null;
  };

  const dlog = (ws, msg) => debug && console.log(`${new Date().toISOString().slice(11, 23)} [${ws.tag} ${ws.ip}] ${msg}`);

  wss.on('connection', (ws, req) => {
    ws.tag = randomBytes(2).toString('hex'); // 仅用于调试日志
    ws.ip = req?.socket?.remoteAddress?.replace(/^::ffff:/, '') || '?';
    dlog(ws, 'connected');
    /** @type {Map<string, string>} 房间 → 我在该房间的 ID */
    ws.subs = new Map();
    ws.multi = false; // 用过 sub 的新客户端：二进制下发带房间前缀
    ws.alive = true;
    ws.rate = { start: Date.now(), n: 0, bytes: 0 };
    ws.on('pong', () => (ws.alive = true));
    send(ws, { type: 'welcome', ...getWelcome() });
    stats();

    const relayBinary = (room, raw) => {
      const members = rooms.get(room);
      if (!members) return;
      const myId = ws.subs.get(room);
      const ok = (peer) => peer.readyState === peer.OPEN && peer.bufferedAmount < SLOW_PEER_BYTES;
      const head = Buffer.concat([Buffer.from([ROOMED]), Buffer.from(room, 'hex')]);
      const deliver = (peer, body) => peer.send(peer.multi ? Buffer.concat([head, body]) : body, { binary: true });
      if (raw[0] === DIRECT && raw.length > DIRECT_HEAD) {
        const to = raw.subarray(1, DIRECT_HEAD).toString('hex');
        const body = raw.subarray(DIRECT_HEAD);
        const peer = members.get(to);
        if (peer && to !== myId && ok(peer)) deliver(peer, body);
        dlog(ws, `binary ${body.length}B → ${peer ? 'peer' : 'nobody'}`);
        return;
      }
      let n = 0;
      for (const [id, peer] of members) if (id !== myId && ok(peer)) { deliver(peer, raw); n++; }
      dlog(ws, `binary ${raw.length}B → ${n} peer(s)`);
    };

    ws.on('message', (raw, isBinary) => {
      const now = Date.now();
      if (now - ws.rate.start > RATE_WINDOW) ws.rate = { start: now, n: 0, bytes: 0 };
      if ((ws.rate.bytes += raw.length) > RATE_MAX_BYTES) return;

      if (isBinary) {
        if (raw[0] === ROOMED && raw.length > ROOMED_HEAD) {
          const room = raw.subarray(1, ROOMED_HEAD).toString('hex');
          if (ws.subs.has(room)) relayBinary(room, raw.subarray(ROOMED_HEAD));
          return;
        }
        const room = roomOf(ws);
        if (room) relayBinary(room, raw);
        return;
      }
      dlog(ws, `text ${raw.length}B`);
      if (++ws.rate.n > RATE_MAX_TEXT * Math.max(1, ws.subs.size)) return;

      let m;
      try { m = JSON.parse(raw.toString()); } catch { return; }

      if (m.type === 'ping') {
        send(ws, { type: 'pong' });
        return;
      }

      // 旧协议：只在一个房间
      if (m.type === 'join' && typeof m.room === 'string' && ROOM_RE.test(m.room)) {
        for (const r of [...ws.subs.keys()]) if (r !== m.room) leaveRoom(ws, r);
        joinRoom(ws, m.room);
        return;
      }

      // 新协议：同时在多个房间
      if (m.type === 'sub' && typeof m.room === 'string' && ROOM_RE.test(m.room)) {
        ws.multi = true;
        if (!ws.subs.has(m.room) && ws.subs.size >= MAX_SUBS) {
          send(ws, { type: 'error', room: m.room, code: 'too-many-rooms' });
          return;
        }
        joinRoom(ws, m.room);
        return;
      }
      if (m.type === 'unsub' && typeof m.room === 'string') {
        leaveRoom(ws, m.room);
        stats();
        return;
      }

      // 密文转发：data 对服务器是不透明的
      if (m.type === 'relay' && typeof m.data === 'string') {
        const room = roomOf(ws, m.room);
        if (!room) return;
        const out = { type: 'relay', room, from: ws.subs.get(room), data: m.data };
        if (typeof m.to === 'string') {
          // 定向转发（私聊、回执）：只发给同房间里的目标连接
          const peer = rooms.get(room)?.get(m.to);
          if (peer && m.to !== out.from) send(peer, out);
        } else {
          broadcast(room, out, out.from);
        }
      }
    });

    const bye = (e) => { dlog(ws, `closed ${e instanceof Error ? e.message : e ?? ''}`); leaveAll(ws); stats(); };
    ws.on('close', bye);
    ws.on('error', bye);
  });

  const timer = setInterval(() => {
    for (const ws of wss.clients) {
      if (!ws.alive) { ws.terminate(); continue; }
      ws.alive = false;
      ws.ping();
    }
  }, 20000);
  wss.on('close', () => clearInterval(timer));
  return wss;
}
