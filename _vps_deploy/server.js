'use strict';

const http = require('http');
const { Server } = require('socket.io');
const mysql = require('mysql2/promise');

// ── DB pool — credentials loaded from environment variables ──────────────────
// On the VPS set these in /etc/systemd/system/goreto-socket.service [Service]:
//   Environment=DB_HOST=127.0.0.1
//   Environment=DB_USER=ekloadmin_user
//   Environment=DB_PASS=your_actual_password
//   Environment=DB_NAME=ekloadmin_db
//   Environment=ALLOWED_ORIGIN=https://goreto.org
const db = mysql.createPool({
  host: process.env.DB_HOST || '127.0.0.1',
  user: process.env.DB_USER || 'ekloadmin_user',
  password: process.env.DB_PASS || '', // No hardcoded fallback — must be in env
  database: process.env.DB_NAME || 'ekloadmin_db',
  waitForConnections: true,
  connectionLimit: 20,
  queueLimit: 0,
  // Store and read times in UTC like the PHP API (db_connect.php sets
  // time_zone '+00:00'). The server runs in Europe/Berlin, so NOW() here
  // used to write local time and chat times drifted by an hour between
  // messages sent over the socket and over HTTP.
  timezone: 'Z',
});
db.pool.on('connection', (conn) => {
  conn.query("SET time_zone = '+00:00'");
});

// ── HTTP server (no Express needed) ──────────────────────────────────────────
let webcall = null; // website random chat (./webcall.js), set below

// Local-only hooks for webcall_scan.php. Apache proxies only /socket.io/ and
// adds X-Forwarded-For, so a request without it from 127.0.0.1 is local PHP.
function _isLocalDirect(req) {
  const a = req.socket.remoteAddress || '';
  return !req.headers['x-forwarded-for'] && (a === '127.0.0.1' || a === '::1' || a === '::ffff:127.0.0.1');
}

const httpServer = http.createServer((req, res) => {
  if (req.method === 'POST' && _isLocalDirect(req)
      && (req.url === '/internal/webcall/nsfw' || req.url === '/internal/webcall/check')) {
    let body = '';
    req.on('data', (c) => {
      body += c;
      if (body.length > 2000) req.destroy();
    });
    req.on('end', () => {
      let ok = false;
      try {
        const j = JSON.parse(body || '{}');
        const room = String(j.room || '');
        const sid = String(j.sid || '');
        if (webcall) {
          ok = req.url === '/internal/webcall/nsfw' ? webcall.nsfwHit(room, sid) : webcall.check(room, sid);
        }
      } catch (_) {}
      res.writeHead(200, { 'Content-Type': 'application/json' });
      res.end(JSON.stringify({ ok }));
    });
    return;
  }
  res.writeHead(200);
  res.end('Goreto Socket Server');
});

// ── Socket.IO ─────────────────────────────────────────────────────────────────
const _allowedOrigin = process.env.ALLOWED_ORIGIN || 'https://goreto.org';
const io = new Server(httpServer, {
  path: '/socket.io/',
  cors: {
    origin: _allowedOrigin,
    methods: ['GET', 'POST'],
    credentials: true,
  },
  pingTimeout: 20000,
  pingInterval: 25000,
});

webcall = require('./webcall')(io);

// userId → Set<socketId>  (every connected socket — used for delivery)
const onlineUsers = new Map();

// userId → Set<socketId>  (sockets whose app is in the FOREGROUND — presence)
// The app reports `app_state {active}` on pause/resume, so a user whose app
// is closed or in the background shows Offline even though the socket can
// stay connected to receive messages. Old app builds never send app_state;
// their sockets count as active while connected (the previous behaviour).
const activeUsers = new Map();

// liveRoomId (host's user id) → Map<userId, {id, name}>
// Backs live-room viewer list + chat relay for providers (e.g. Agora) that
// don't come with their own signaling/messaging, mirroring what ZegoUIKit's
// in-room message stream + getAllUsers() provide for the Zego path.
const liveRooms = new Map();

function _liveRoomLeave(socket, roomIdOverride) {
  const roomId = roomIdOverride || socket.liveRoomId;
  if (!roomId) return;
  socket.leave(`live:${roomId}`);
  const room = liveRooms.get(roomId);
  if (room) {
    room.delete(socket.userId);
    io.to(`live:${roomId}`).emit('live_viewers', Array.from(room.values()));
    if (room.size === 0) liveRooms.delete(roomId);
  }
  if (socket.liveRoomId === roomId) socket.liveRoomId = null;
}

function addOnline(userId, socketId) {
  if (!onlineUsers.has(userId)) onlineUsers.set(userId, new Set());
  onlineUsers.get(userId).add(socketId);
}

function removeOnline(userId, socketId) {
  const sockets = onlineUsers.get(userId);
  if (!sockets) return;
  sockets.delete(socketId);
  if (sockets.size === 0) onlineUsers.delete(userId);
}

function isConnected(userId) {
  return onlineUsers.has(userId) && onlineUsers.get(userId).size > 0;
}

// Presence: at least one socket of the user has the app open.
function isOnline(userId) {
  return activeUsers.has(userId) && activeUsers.get(userId).size > 0;
}

function _setActive(userId, socketId, active) {
  const was = isOnline(userId);
  if (active) {
    if (!activeUsers.has(userId)) activeUsers.set(userId, new Set());
    activeUsers.get(userId).add(socketId);
  } else {
    const set = activeUsers.get(userId);
    if (set) {
      set.delete(socketId);
      if (set.size === 0) activeUsers.delete(userId);
    }
  }
  const now = isOnline(userId);
  if (was === now) return;
  // last_seen = the moment they went offline (or came online).
  db.query('UPDATE users SET is_online = ?, last_seen = NOW() WHERE id = ?', [now ? 1 : 0, userId])
    .catch(() => {})
    .finally(() => _broadcastStatus(userId, now));
}

// Emit to all sockets of a user
function emitToUser(userId, event, data) {
  const sockets = onlineUsers.get(userId);
  if (!sockets) return;
  for (const sid of sockets) {
    io.to(sid).emit(event, data);
  }
}

// ── Auth middleware ───────────────────────────────────────────────────────────
io.use(async (socket, next) => {
  try {
    const token = socket.handshake.auth?.token || socket.handshake.query?.token;
    if (!token) return next(new Error('Missing token'));

    // Reject malformed tokens without hitting the DB
    if (!/^[a-f0-9]{64}$/i.test(token)) return next(new Error('Invalid token format'));

    // Try multi-session table first (new logins)
    const [rows] = await db.query(
      'SELECT user_id FROM user_auth_tokens WHERE token = ? AND revoked_at IS NULL LIMIT 1',
      [token]
    );
    if (rows.length) {
      socket.userId = String(rows[0].user_id);
      return next();
    }

    // Legacy fallback: users.api_token (old logins still in circulation)
    const [legacy] = await db.query(
      'SELECT id FROM users WHERE api_token = ? LIMIT 1',
      [token]
    );
    if (!legacy.length) return next(new Error('Invalid token'));

    socket.userId = String(legacy[0].id);
    next();
  } catch (err) {
    next(new Error('Auth error'));
  }
});

// ── Connection handler ────────────────────────────────────────────────────────
io.on('connection', (socket) => {
  const userId = socket.userId;
  addOnline(userId, socket.id);

  // New app builds say whether they connected in the background
  // (auth.active === false); otherwise the app is open.
  const _bgAtConnect = socket.handshake.auth?.active === false ||
    socket.handshake.query?.active === '0';
  _setActive(userId, socket.id, !_bgAtConnect);

  // ── app_state: the app went to the background / came back ─────────────────
  socket.on('app_state', (data) => {
    _setActive(userId, socket.id, !!(data && data.active));
  });

  // ── send_message ────────────────────────────────────────────────────────────
  socket.on('send_message', async (data, ack) => {
    try {
      const { receiver_id, content, type = 'text', temp_id } = data || {};
      if (!receiver_id || !content) {
        return ack && ack({ success: false, error: 'Missing fields' });
      }

      // chat.php refuses a message from a blocked user and files a first
      // message from a non-friend as a request. This handler did neither, so
      // anything sent while the socket was connected skipped both checks --
      // which is why a stranger's message landed straight in the inbox and a
      // block could be talked through. The rules below mirror chat.php.

      // 1. Blocks, in either direction.
      const [blockRows] = await db.query(
        `SELECT 1 FROM user_blocks
          WHERE (blocker_id = ? AND blocked_id = ?)
             OR (blocker_id = ? AND blocked_id = ?) LIMIT 1`,
        [userId, receiver_id, receiver_id, userId]
      );
      if (blockRows.length) {
        return ack && ack({ success: false, error: 'blocked' });
      }

      // 2. Friendship here means following each other, as isMutualFriend()
      //    defines it in chat.php.
      const [friendRows] = await db.query(
        `SELECT
           EXISTS(SELECT 1 FROM follows WHERE follower_id = ? AND following_id = ?) AS a,
           EXISTS(SELECT 1 FROM follows WHERE follower_id = ? AND following_id = ?) AS b`,
        [userId, receiver_id, receiver_id, userId]
      );
      const isFriend = !!(friendRows[0] && friendRows[0].a && friendRows[0].b);

      if (!isFriend) {
        const [reqRows] = await db.query(
          `SELECT requester_id, accepted FROM message_requests
            WHERE (requester_id = ? AND receiver_id = ?)
               OR (requester_id = ? AND receiver_id = ?) LIMIT 1`,
          [userId, receiver_id, receiver_id, userId]
        );

        if (!reqRows.length) {
          // 3. A stranger may be refused outright by the recipient's setting.
          const [privRows] = await db.query(
            'SELECT COALESCE(privacy_allow_unknown_inbox, 1) AS allowed FROM users WHERE id = ? LIMIT 1',
            [receiver_id]
          );
          const allowed = privRows.length ? Number(privRows[0].allowed) : 1;
          if (!allowed) {
            return ack && ack({ success: false, error: 'strangers_blocked' });
          }
          await db.query(
            'INSERT IGNORE INTO message_requests (requester_id, receiver_id, accepted) VALUES (?, ?, 0)',
            [userId, receiver_id]
          );
        } else if (!reqRows[0].accepted && Number(reqRows[0].requester_id) !== Number(userId)) {
          // Replying to someone who wrote first accepts their request, which
          // is what chat.php does on the same path.
          await db.query(
            'UPDATE message_requests SET accepted = 1 WHERE requester_id = ? AND receiver_id = ?',
            [receiver_id, userId]
          );
        }
      }

      // 4. Paid chat and subscriber-only DMs. Refused here; the app then
      //    retries through chat.php, which applies the same rules and returns
      //    the message the chat screen shows ("start a paid chat" /
      //    "subscribe"). Without this, a connected socket skipped them.
      if (await _mustPayOrSubscribe(userId, receiver_id, isFriend)) {
        return ack && ack({ success: false, error: 'gated' });
      }

      // Insert message
      const [result] = await db.query(
        `INSERT INTO messages (sender_id, receiver_id, content, type, status, created_at)
         VALUES (?, ?, ?, ?, 'sent', NOW())`,
        [userId, receiver_id, content, type]
      );
      const msgId = result.insertId;

      // Fetch the inserted row
      const [rows] = await db.query(
        'SELECT * FROM messages WHERE id = ? LIMIT 1',
        [msgId]
      );
      const msg = rows[0];
      const msgObj = _formatMessage(msg);

      // Ack sender
      ack && ack({ success: true, message: { ...msgObj, temp_id } });

      // Deliver to receiver if online
      if (isConnected(String(receiver_id))) {
        emitToUser(String(receiver_id), 'new_message', msgObj);

        // Mark as delivered
        await db.query(
          "UPDATE messages SET status = 'delivered' WHERE id = ?",
          [msgId]
        );
        emitToUser(userId, 'message_delivered', { message_id: String(msgId), receiver_id: String(receiver_id) });
      }
    } catch (err) {
      console.error('[send_message]', err.message);
      ack && ack({ success: false, error: 'Server error' });
    }
  });

  // ── mark_read ───────────────────────────────────────────────────────────────
  socket.on('mark_read', async (data) => {
    try {
      const { sender_id } = data || {};
      if (!sender_id) return;

      await db.query(
        "UPDATE messages SET status = 'read', read_at = NOW() WHERE sender_id = ? AND receiver_id = ? AND status != 'read'",
        [sender_id, userId]
      );

      // Notify sender their messages were read
      emitToUser(String(sender_id), 'messages_read', {
        reader_id: userId,
        sender_id: String(sender_id),
        read_at: new Date().toISOString(),
      });
    } catch (err) {
      console.error('[mark_read]', err.message);
    }
  });

  // ── message_action ─────────────────────────────────────────────────────────
  // Edit / unsend / pin / reaction / paid_chat relayed to the other person so
  // their open chat updates instantly (the app already listens for this; the
  // server never forwarded it, so peers only saw changes on the next poll).
  socket.on('message_action', (data) => {
    try {
      const d = data || {};
      const to = String(d.receiver_id || '');
      if (!to || to === String(userId)) return;
      const allowed = ['edit', 'unsend', 'pin', 'reaction', 'paid_chat'];
      if (!allowed.includes(String(d.action || ''))) return;
      emitToUser(to, 'message_action', { ...d, from_id: String(userId) });
    } catch (err) {
      console.error('[message_action]', err.message);
    }
  });

  // ── typing ──────────────────────────────────────────────────────────────────
  socket.on('typing', (data) => {
    const { receiver_id, is_typing } = data || {};
    if (!receiver_id) return;
    emitToUser(String(receiver_id), 'user_typing', {
      sender_id: userId,
      is_typing: !!is_typing,
    });
  });

  // ── subscribe_status ─────────────────────────────────────────────────────────
  socket.on('subscribe_status', async (data) => {
    const { user_id } = data || {};
    if (!user_id) return;
    socket.join(`status:${user_id}`);
    const visible = await _canShowOnline(String(user_id));
    const online = visible ? isOnline(String(user_id)) : false;
    socket.emit('online_status', {
      user_id: String(user_id),
      is_online: online,
      last_seen: (!online && visible) ? await _getLastSeen(String(user_id)) : null,
    });
  });

  socket.on('unsubscribe_status', (data) => {
    const { user_id } = data || {};
    if (user_id) socket.leave(`status:${user_id}`);
  });

  // ── get_online_status (bulk) ──────────────────────────────────────────────
  socket.on('get_online_status', async (data, ack) => {
    const { user_ids } = data || {};
    if (!ack || !Array.isArray(user_ids)) return;
    const result = {};
    for (const uid of user_ids) {
      const visible = await _canShowOnline(String(uid));
      result[String(uid)] = visible ? isOnline(String(uid)) : false;
    }
    ack(result);
  });

  // ── live_join / live_leave / live_message ────────────────────────────────────
  // Room-based chat + viewer list for live streams, used when the active
  // video provider (e.g. Agora) has no built-in signaling of its own.
  socket.on('live_join', (data) => {
    const { room_id, name } = data || {};
    if (!room_id) return;
    if (socket.liveRoomId && socket.liveRoomId !== String(room_id)) {
      _liveRoomLeave(socket);
    }
    const roomId = String(room_id);
    socket.join(`live:${roomId}`);
    socket.liveRoomId = roomId;
    if (!liveRooms.has(roomId)) liveRooms.set(roomId, new Map());
    liveRooms.get(roomId).set(userId, { id: userId, name: name || 'User' });
    io.to(`live:${roomId}`).emit('live_viewers', Array.from(liveRooms.get(roomId).values()));
  });

  socket.on('live_leave', (data) => {
    const roomId = (data && data.room_id) ? String(data.room_id) : undefined;
    _liveRoomLeave(socket, roomId);
  });

  socket.on('live_message', (data) => {
    const roomId = (data && data.room_id) ? String(data.room_id) : socket.liveRoomId;
    const text = data && data.text;
    if (!roomId || !text) return;
    const name = (liveRooms.get(roomId) && liveRooms.get(roomId).get(userId)?.name) || 'User';
    io.to(`live:${roomId}`).emit('live_message', { sender_id: userId, sender_name: name, text: String(text) });
  });

  // ── disconnect ───────────────────────────────────────────────────────────────
  socket.on('disconnect', () => {
    _liveRoomLeave(socket);
    removeOnline(userId, socket.id);
    _setActive(userId, socket.id, false);
  });
});

// ── Helpers ───────────────────────────────────────────────────────────────────

// Returns true if others are allowed to see this user's online status.
// Defaults to true if the column doesn't exist or query fails.
// Mirrors chat.php send_message: true when this message must not go through.
//  * "Paid chat only" for this sender (chat_ppm_overrides) or the receiver
//    sells chat packages: needs an active paid session; without "paid chat
//    only", friends pass unless "charge friends too" is on, and anyone has
//    5 free minutes.
//  * Receiver accepts DMs from subscribers only and the sender isn't one.
async function _mustPayOrSubscribe(senderId, receiverId, isFriend) {
  try {
    const [[pk]] = await db.query(
      'SELECT COUNT(*) AS n FROM chat_time_packages WHERE creator_id = ? AND is_active = 1', [receiverId]);
    let force = false;
    try {
      const [ov] = await db.query(
        'SELECT 1 FROM chat_ppm_overrides WHERE owner_id = ? AND target_id = ? LIMIT 1', [receiverId, senderId]);
      force = ov.length > 0;
    } catch (_) {}
    if (Number(pk.n) > 0 || force) {
      const [act] = await db.query(
        `SELECT 1 FROM chat_time_sessions WHERE buyer_id = ? AND seller_id = ?
           AND status = 'active' AND expires_at > NOW() LIMIT 1`, [senderId, receiverId]);
      if (!act.length) {
        // Only friends pass here. Free minutes are started as a real timed
        // session by chat.php (the app retries there when this says gated),
        // so free time can't turn into endless free chat after a paid
        // session ends.
        const [[cf]] = await db.query(
          'SELECT COALESCE(ppm_charge_friends, 0) AS cf FROM users WHERE id = ? LIMIT 1', [receiverId]);
        const friendPass = !force && isFriend && Number(cf.cf) !== 1;
        if (!friendPass) return true;
      }
    }
    const [[g]] = await db.query(
      'SELECT COALESCE(subscriber_only_dm, 0) AS gate FROM users WHERE id = ? LIMIT 1', [receiverId]);
    if (Number(g.gate) === 1) {
      try {
        const [sub] = await db.query(
          `SELECT 1 FROM user_subscriptions us JOIN subscription_plans sp ON sp.id = us.plan_id
            WHERE us.subscriber_id = ? AND sp.creator_id = ? AND us.status = 'active'
              AND (us.expires_at IS NULL OR us.expires_at > NOW()) LIMIT 1`, [senderId, receiverId]);
        if (!sub.length) return true;
      } catch (_) {}
    }
    return false;
  } catch (err) {
    // On a database hiccup let chat.php decide (it enforces the same rules).
    console.error('[gate]', err.message);
    return true;
  }
}

async function _canShowOnline(userId) {
  try {
    const [rows] = await db.query(
      'SELECT COALESCE(privacy_show_online, 1) AS v FROM users WHERE id = ? LIMIT 1',
      [userId]
    );
    return rows.length > 0 ? rows[0].v !== 0 : true;
  } catch (_) {
    return true;
  }
}

async function _getLastSeen(userId) {
  try {
    const [rows] = await db.query(
      'SELECT COALESCE(privacy_show_last_seen, 1) AS show_ls, last_seen FROM users WHERE id = ? LIMIT 1',
      [userId]
    );
    if (!rows.length || rows[0].show_ls === 0) return null;
    const ls = rows[0].last_seen;
    if (!ls) return null;
    // ISO-8601 UTC so the app parses it (String(Date) gave "Sun Nov 29 ..."
    // which the app couldn't read, so it always said "last seen just now").
    return ls instanceof Date ? ls.toISOString() : String(ls);
  } catch (_) {
    return null;
  }
}

async function _broadcastStatus(userId, online) {
  const visible = await _canShowOnline(userId);
  io.to(`status:${userId}`).emit('online_status', {
    user_id: userId,
    is_online: visible ? online : false,
    last_seen: (!online && visible) ? await _getLastSeen(userId) : null,
  });
}

function _formatMessage(row) {
  return {
    id: String(row.id),
    sender_id: String(row.sender_id),
    receiver_id: String(row.receiver_id),
    type: row.type || 'text',
    content: row.content || null,
    media_url: row.media_url || null,
    status: row.status || 'sent',
    created_at: row.created_at instanceof Date
      ? row.created_at.toISOString()
      : String(row.created_at),
    read_at: row.read_at
      ? (row.read_at instanceof Date ? row.read_at.toISOString() : String(row.read_at))
      : null,
  };
}

// ── Start ─────────────────────────────────────────────────────────────────────
const PORT = 3001;
// Nobody is connected right after a restart: clear stale online flags.
db.query('UPDATE users SET is_online = 0 WHERE is_online = 1').catch(() => {});

httpServer.listen(PORT, '127.0.0.1', () => {
  console.log(`[Goreto Socket] Listening on 127.0.0.1:${PORT}`);
});
