'use strict';

// Random video chat for the website (goreto.org landing page).
//
// Anyone can join without an account, so this pool is kept apart from the
// app: web visitors are only ever matched with other web visitors. Video
// flows browser-to-browser over WebRTC; this module only pairs people and
// relays their offer / answer / ICE messages.
//
// Safety:
//   - "find" needs the 18+ / rules agreement from the page.
//   - Each side's page sends snapshots of the OTHER person's video to
//     webcall_scan.php; on nudity PHP calls POST /internal/webcall/nsfw and
//     the person on camera is banned by IP for an hour.
//   - Reports from 3 different IPs within an hour ban the reported IP for
//     12 hours. Bans and reports live in memory (a restart clears them).

const crypto = require('crypto');

const TURN_SECRET = process.env.TURN_SECRET || '';
const TURN_HOST = process.env.TURN_HOST || 'goreto.org';
const MAX_SOCKETS_PER_IP = 25; // mobile carriers put many people behind one IP
const REPORTS_TO_BAN = 3;
const NSFW_BAN_MIN = 60;
const REPORT_BAN_MIN = 12 * 60;

module.exports = function attachWebcall(io) {
  const nsp = io.of('/webcall');
  const queue = [];
  const bans = new Map(); // ip -> { until, reason }
  const reports = new Map(); // reported ip -> Map(reporter ip -> time)
  const perIp = new Map(); // ip -> open sockets

  const now = () => Date.now();

  function ipOf(socket) {
    const xf = String(socket.handshake.headers['x-forwarded-for'] || '');
    return (xf.split(',')[0] || socket.handshake.address || '').trim();
  }

  function banLeftMs(ip) {
    const b = bans.get(ip);
    if (!b) return 0;
    if (b.until <= now()) {
      bans.delete(ip);
      return 0;
    }
    return b.until - now();
  }

  function iceServers() {
    const list = [{ urls: ['stun:stun.l.google.com:19302', 'stun:stun1.l.google.com:19302'] }];
    if (TURN_SECRET) {
      // coturn "use-auth-secret": user = expiry time, password = HMAC of it.
      const username = `${Math.floor(now() / 1000) + 6 * 3600}:web`;
      const credential = crypto.createHmac('sha1', TURN_SECRET).update(username).digest('base64');
      list.push({
        urls: [`turn:${TURN_HOST}:3478?transport=udp`, `turn:${TURN_HOST}:3478?transport=tcp`],
        username,
        credential,
      });
    }
    return list;
  }

  function partnerOf(socket) {
    const id = socket.data.partner;
    return id ? nsp.sockets.get(id) || null : null;
  }

  function dequeue(socket) {
    const i = queue.indexOf(socket);
    if (i >= 0) queue.splice(i, 1);
  }

  // Ends the current pairing (if any) and tells the other side why.
  function end(socket, why) {
    dequeue(socket);
    const p = partnerOf(socket);
    socket.data.partner = null;
    socket.data.room = null;
    if (p) {
      p.data.partner = null;
      p.data.room = null;
      p.data.last = socket.id;
      p.data.lastAt = now();
      socket.data.last = p.id;
      socket.data.lastAt = now();
      p.emit('partner_left', { why });
    }
  }

  function ban(ip, minutes, reason) {
    bans.set(ip, { until: now() + minutes * 60000, reason });
    for (const s of nsp.sockets.values()) {
      if (s.data.ip !== ip) continue;
      end(s, 'banned');
      s.emit('banned', { minutes, reason });
      s.disconnect(true);
    }
  }

  function tryMatch(socket) {
    for (let i = 0; i < queue.length; i++) {
      const o = queue[i];
      if (o === socket || !o.connected) continue;
      // Do not hand the same two people back to each other right after Next.
      const recent = (a, b) => a.data.last === b.id && now() - (a.data.lastAt || 0) < 10000;
      if (recent(socket, o) || recent(o, socket)) continue;
      queue.splice(i, 1);
      const room = crypto.randomBytes(9).toString('hex');
      socket.data.partner = o.id;
      o.data.partner = socket.id;
      socket.data.room = room;
      o.data.room = room;
      // The one who was waiting makes the offer.
      o.emit('matched', { room, initiator: true });
      socket.emit('matched', { room, initiator: false });
      return true;
    }
    return false;
  }

  nsp.use((socket, next) => {
    const ip = ipOf(socket);
    socket.data.ip = ip;
    const left = banLeftMs(ip);
    if (left > 0) {
      const err = new Error('banned');
      err.data = { minutes: Math.ceil(left / 60000) };
      return next(err);
    }
    if ((perIp.get(ip) || 0) >= MAX_SOCKETS_PER_IP) return next(new Error('too_many'));
    next();
  });

  nsp.on('connection', (socket) => {
    const ip = socket.data.ip;
    perIp.set(ip, (perIp.get(ip) || 0) + 1);
    socket.data.findAt = 0;
    socket.emit('hello', { online: nsp.sockets.size, ice: iceServers() });

    socket.on('find', (msg) => {
      if (!msg || msg.agree !== true) return socket.emit('need_agree');
      const t = now();
      if (t - socket.data.findAt < 700) return; // Next-button spam
      socket.data.findAt = t;
      end(socket, 'next');
      if (!tryMatch(socket)) {
        queue.push(socket);
        socket.emit('waiting', { online: nsp.sockets.size });
      }
    });

    socket.on('signal', (data) => {
      const p = partnerOf(socket);
      if (!p || !data || typeof data !== 'object') return;
      let size = 0;
      try { size = JSON.stringify(data).length; } catch (_) { return; }
      if (size > 20000) return;
      p.emit('signal', data);
    });

    socket.on('stop', () => end(socket, 'stop'));

    socket.on('report', () => {
      const p = partnerOf(socket);
      if (!p) return;
      const target = p.data.ip;
      if (target && target !== ip) {
        const m = reports.get(target) || new Map();
        const hourAgo = now() - 3600000;
        for (const [k, at] of m) if (at < hourAgo) m.delete(k);
        m.set(ip, now());
        reports.set(target, m);
        if (m.size >= REPORTS_TO_BAN) {
          reports.delete(target);
          end(socket, 'report');
          ban(target, REPORT_BAN_MIN, 'reports');
          return;
        }
      }
      end(socket, 'report');
    });

    socket.on('disconnect', () => {
      end(socket, 'left');
      const n = (perIp.get(ip) || 1) - 1;
      if (n <= 0) perIp.delete(ip);
      else perIp.set(ip, n);
    });
  });

  // Online count for the page header, and housekeeping.
  setInterval(() => {
    nsp.emit('online', nsp.sockets.size);
    for (const ipKey of bans.keys()) banLeftMs(ipKey);
    const hourAgo = now() - 3600000;
    for (const [target, m] of reports) {
      for (const [k, at] of m) if (at < hourAgo) m.delete(k);
      if (m.size === 0) reports.delete(target);
    }
  }, 15000).unref();

  function inRoom(room, sid) {
    const s = nsp.sockets.get(sid);
    if (!s || !room || s.data.room !== room) return null;
    const p = partnerOf(s);
    return p ? { s, p } : null;
  }

  return {
    // webcall_scan.php asks this before scanning, so the scanner is only
    // used for frames from a live pairing.
    check(room, sid) {
      return !!inRoom(room, sid);
    },
    // Nudity seen on the partner's camera by the scanner.
    nsfwHit(room, sid) {
      const pair = inRoom(room, sid);
      if (!pair) return false;
      ban(pair.p.data.ip, NSFW_BAN_MIN, 'nudity');
      return true;
    },
  };
};
