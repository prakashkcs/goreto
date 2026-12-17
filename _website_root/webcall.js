/* Goreto web random video chat — landing page widget.
 *
 * Pairs two visitors through the socket server's /webcall namespace and
 * connects them peer-to-peer with WebRTC. Each side sends a snapshot of the
 * OTHER person's video to the server every few seconds; nudity ends the chat
 * and bans that person. The stranger's video stays blurred until the first
 * snapshot passes.
 */
(function () {
  'use strict';

  var $ = function (id) { return document.getElementById(id); };
  var stage = $('wcStage');
  if (!stage || !window.RTCPeerConnection || !navigator.mediaDevices) {
    if (stage) stage.setAttribute('data-state', 'unsupported');
    return;
  }

  var remoteV = $('wcRemote');
  var localV = $('wcLocal');
  var agree = $('wcAgree');
  var btnStart = $('wcStart');
  var btnNext = $('wcNext');
  var btnStop = $('wcStop');
  var btnMic = $('wcMic');
  var btnCam = $('wcCam');
  var btnReport = $('wcReport');
  var reportMenu = $('wcReportMenu');
  var toastEl = $('wcToast');
  var onlineEls = document.querySelectorAll('[data-wc-online]');

  var SCAN_URL = '/ekloadmin/api/v1/webcall_scan.php';
  var SCAN_EVERY_MS = 5000;

  var socket = null;
  var pc = null;
  var localStream = null;
  var room = null;
  var running = false;
  var pendingCands = [];
  var ice = [{ urls: 'stun:stun.l.google.com:19302' }];
  var scanTimer = null;
  var unblurTimer = null;
  var connectTimer = null;
  var micOn = true;
  var camOn = true;
  var toastTimer = null;

  function setState(s) {
    stage.setAttribute('data-state', s);
    document.body.setAttribute('data-wc', s);
  }

  function toast(msg, kind) {
    toastEl.textContent = msg;
    toastEl.className = 'wc-toast show' + (kind ? ' ' + kind : '');
    clearTimeout(toastTimer);
    toastTimer = setTimeout(function () { toastEl.className = 'wc-toast'; }, 3200);
  }

  function setOnline(n) {
    var v = Math.max(1, n | 0);
    for (var i = 0; i < onlineEls.length; i++) onlineEls[i].textContent = v.toLocaleString();
  }

  function veil(on) {
    stage.classList.toggle('wc-veiled', !!on);
  }

  async function ensureMedia() {
    if (localStream) return localStream;
    localStream = await navigator.mediaDevices.getUserMedia({
      video: { width: { ideal: 640 }, height: { ideal: 480 }, facingMode: 'user' },
      audio: { echoCancellation: true, noiseSuppression: true, autoGainControl: true },
    });
    localV.srcObject = localStream;
    applyTrackState();
    return localStream;
  }

  function releaseMedia() {
    if (!localStream) return;
    localStream.getTracks().forEach(function (t) { t.stop(); });
    localStream = null;
    localV.srcObject = null;
  }

  function applyTrackState() {
    if (!localStream) return;
    localStream.getAudioTracks().forEach(function (t) { t.enabled = micOn; });
    localStream.getVideoTracks().forEach(function (t) { t.enabled = camOn; });
    btnMic.classList.toggle('off', !micOn);
    btnCam.classList.toggle('off', !camOn);
    btnMic.setAttribute('aria-pressed', String(!micOn));
    btnCam.setAttribute('aria-pressed', String(!camOn));
  }

  function connectSocket() {
    if (socket) return;
    socket = window.io('/webcall', { path: '/socket.io/', transports: ['websocket', 'polling'] });

    socket.on('hello', function (m) {
      if (m && Array.isArray(m.ice) && m.ice.length) ice = m.ice;
      if (m) setOnline(m.online);
    });
    socket.on('online', setOnline);
    socket.on('waiting', function (m) { if (m) setOnline(m.online); });
    socket.on('matched', function (m) { if (running && m) startPeer(m.room, !!m.initiator); });
    socket.on('signal', onSignal);
    socket.on('partner_left', function (m) {
      var why = (m && m.why) || '';
      closePeer();
      if (!running) return;
      if (why === 'banned') toast('That chat was ended by our safety system.', 'warn');
      else toast('Stranger left. Finding someone new…', '');
      setTimeout(function () { if (running) find(); }, 500);
    });
    socket.on('need_agree', function () { stop(); askAgree(); });
    socket.on('banned', function (m) { showBanned(m && m.minutes); });
    socket.on('connect_error', function (err) {
      if (err && err.message === 'banned') {
        showBanned(err.data && err.data.minutes);
      } else if (running) {
        setState('searching');
      }
    });
    socket.on('connect', function () { if (running && !pc) find(); });
  }

  function showBanned(minutes) {
    running = false;
    closePeer();
    releaseMedia();
    if (socket) { socket.disconnect(); socket = null; }
    var m = $('wcBannedMin');
    if (m) m.textContent = minutes ? String(minutes) : '60';
    setState('banned');
  }

  function askAgree() {
    var box = agree.closest('.wc-agree');
    box.classList.remove('shake');
    void box.offsetWidth;
    box.classList.add('shake');
    agree.focus();
  }

  async function start() {
    if (!agree.checked) { askAgree(); return; }
    setState('starting');
    try {
      await ensureMedia();
    } catch (e) {
      setState('nocam');
      return;
    }
    running = true;
    connectSocket();
    find();
  }

  function find() {
    closePeer();
    setState('searching');
    if (socket && socket.connected) socket.emit('find', { agree: true });
  }

  function next() {
    if (!running) { start(); return; }
    find();
  }

  function stop() {
    running = false;
    if (socket && socket.connected) socket.emit('stop');
    closePeer();
    releaseMedia();
    setState('idle');
  }

  function startPeer(r, initiator) {
    closePeer();
    room = r;
    pendingCands = [];
    setState('connecting');
    veil(true);

    pc = new RTCPeerConnection({ iceServers: ice });
    localStream.getTracks().forEach(function (t) { pc.addTrack(t, localStream); });
    pc.ontrack = function (e) {
      if (remoteV.srcObject !== e.streams[0]) {
        remoteV.srcObject = e.streams[0];
        var p = remoteV.play();
        if (p && p.catch) p.catch(function () {});
      }
    };
    pc.onicecandidate = function (e) {
      if (e.candidate && socket) socket.emit('signal', { t: 'cand', c: e.candidate });
    };
    pc.onconnectionstatechange = function () {
      if (!pc) return;
      var s = pc.connectionState;
      if (s === 'connected') {
        clearTimeout(connectTimer);
        setState('connected');
        startScans();
      } else if (s === 'failed') {
        toast('Could not connect. Trying someone else…', 'warn');
        find();
      }
    };
    // Give up on a pairing that never connects.
    connectTimer = setTimeout(function () {
      if (pc && pc.connectionState !== 'connected' && running) find();
    }, 15000);

    if (initiator) {
      pc.createOffer()
        .then(function (o) { return pc.setLocalDescription(o); })
        .then(function () { socket.emit('signal', { t: 'sdp', d: pc.localDescription }); })
        .catch(function () { find(); });
    }
  }

  async function onSignal(m) {
    if (!pc || !m) return;
    try {
      if (m.t === 'sdp' && m.d) {
        await pc.setRemoteDescription(m.d);
        while (pendingCands.length) await pc.addIceCandidate(pendingCands.shift()).catch(function () {});
        if (m.d.type === 'offer') {
          var a = await pc.createAnswer();
          await pc.setLocalDescription(a);
          socket.emit('signal', { t: 'sdp', d: pc.localDescription });
        }
      } else if (m.t === 'cand' && m.c) {
        if (pc.remoteDescription) await pc.addIceCandidate(m.c).catch(function () {});
        else pendingCands.push(m.c);
      }
    } catch (_) { /* a bad message just means this pairing fails */ }
  }

  function closePeer() {
    clearInterval(scanTimer); scanTimer = null;
    clearTimeout(unblurTimer); unblurTimer = null;
    clearTimeout(connectTimer); connectTimer = null;
    if (pc) {
      pc.ontrack = pc.onicecandidate = pc.onconnectionstatechange = null;
      try { pc.close(); } catch (_) {}
      pc = null;
    }
    room = null;
    remoteV.srcObject = null;
    reportMenu.hidden = true;
    veil(false);
  }

  // ── Safety snapshots of the stranger's video ──
  var canvas = document.createElement('canvas');

  function startScans() {
    clearInterval(scanTimer);
    // If the scanner can't be reached, don't keep the video blurred forever.
    unblurTimer = setTimeout(function () { veil(false); }, 9000);
    setTimeout(scanOnce, 1200);
    scanTimer = setInterval(scanOnce, SCAN_EVERY_MS);
  }

  function scanOnce() {
    if (!pc || !room || !socket || !remoteV.videoWidth) return;
    var w = 320;
    var h = Math.round(remoteV.videoHeight * (w / remoteV.videoWidth)) || 240;
    canvas.width = w; canvas.height = h;
    try { canvas.getContext('2d').drawImage(remoteV, 0, 0, w, h); } catch (_) { return; }
    var forRoom = room;
    canvas.toBlob(function (blob) {
      if (!blob || forRoom !== room) return;
      var fd = new FormData();
      fd.append('frame', blob, 'f.jpg');
      fd.append('room', forRoom);
      fd.append('sid', socket.id || '');
      fetch(SCAN_URL, { method: 'POST', body: fd, credentials: 'omit' })
        .then(function (r) { return r.json(); })
        .then(function (j) {
          if (forRoom !== room) return;
          if (j && j.verdict === 'rejected') {
            veil(true);
            toast('Nudity detected. That person has been removed.', 'warn');
          } else if (j && (j.verdict === 'ok' || j.verdict === 'skipped')) {
            clearTimeout(unblurTimer);
            veil(false);
          }
        })
        .catch(function () {});
    }, 'image/jpeg', 0.7);
  }

  // ── Controls ──
  btnStart.addEventListener('click', start);
  btnNext.addEventListener('click', next);
  btnStop.addEventListener('click', stop);
  btnMic.addEventListener('click', function () { micOn = !micOn; applyTrackState(); });
  btnCam.addEventListener('click', function () { camOn = !camOn; applyTrackState(); });
  btnReport.addEventListener('click', function (e) {
    e.stopPropagation();
    if (!pc) return;
    reportMenu.hidden = !reportMenu.hidden;
  });
  reportMenu.addEventListener('click', function (e) {
    var b = e.target.closest('button[data-reason]');
    if (!b) return;
    reportMenu.hidden = true;
    if (socket) socket.emit('report', { reason: b.getAttribute('data-reason') });
    toast('Thanks — reported and skipped.', '');
    setTimeout(function () { if (running) find(); }, 400);
  });
  document.addEventListener('click', function () { reportMenu.hidden = true; });
  $('wcRetryCam').addEventListener('click', start);

  // Keyboard: Esc stops, Right arrow / N skips (when not typing).
  document.addEventListener('keydown', function (e) {
    if (!running || /input|textarea/i.test((e.target && e.target.tagName) || '')) return;
    if (e.key === 'Escape') stop();
    else if (e.key === 'ArrowRight' || e.key === 'n' || e.key === 'N') next();
  });

  window.addEventListener('pagehide', function () {
    if (socket) socket.emit('stop');
    releaseMedia();
  });

  // Connect right away so the "online now" count shows before Start.
  setState('idle');
  if (window.io) connectSocket();
})();
