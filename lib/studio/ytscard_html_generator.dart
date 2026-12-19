import 'dart:convert';

import '../models/parent_studio_card.dart';

/// Generates a self-contained, 100% offline playable HTML5 `index.html` for a
/// Parent Studio `.ytscard` bundle (both Photo Studio and Video Studio cards).
class YtsCardHtmlGenerator {
  const YtsCardHtmlGenerator._();

  static String generate(ParentStudioCardManifest manifest) {
    final safeConfigJson = jsonEncode(manifest.toJson())
        .replaceAll('</', '<\\/')
        .replaceAll('\u2028', '\\u2028')
        .replaceAll('\u2029', '\\u2029');
    final escapedTitle = _escapeHtml(
      manifest.title.isEmpty ? 'Made by You' : manifest.title,
    );

    if (manifest.type == StudioCardType.video) {
      return _buildVideoHtml(escapedTitle, safeConfigJson);
    }
    return _buildPhotoHtml(escapedTitle, safeConfigJson);
  }

  static String _escapeHtml(String input) {
    return input
        .replaceAll('&', '&amp;')
        .replaceAll('<', '&lt;')
        .replaceAll('>', '&gt;')
        .replaceAll('"', '&quot;')
        .replaceAll("'", '&#39;');
  }

  static const String _sharedAudioEngineJs = r'''
    const AudioEngine = (() => {
      let ctx = null;
      let musicTimer = null;
      let musicGain = null;
      let activeMusicId = null;
      let musicStep = 0;

      function ensureCtx() {
        if (!ctx) {
          const AC = window.AudioContext || window.webkitAudioContext;
          if (AC) ctx = new AC();
        }
        if (ctx && ctx.state === 'suspended') {
          ctx.resume().catch(() => {});
        }
        return ctx;
      }

      function tone(freq, dur, type = 'sine', vol = 0.25, delay = 0, endFreq = null) {
        const c = ensureCtx();
        if (!c) return;
        const now = c.currentTime + delay;
        const osc = c.createOscillator();
        const gain = c.createGain();
        osc.type = type;
        osc.frequency.setValueAtTime(freq, now);
        if (endFreq !== null) {
          osc.frequency.exponentialRampToValueAtTime(Math.max(20, endFreq), now + dur);
        }
        gain.gain.setValueAtTime(0.001, now);
        gain.gain.linearRampToValueAtTime(vol, now + 0.015);
        gain.gain.exponentialRampToValueAtTime(0.001, now + dur);
        osc.connect(gain);
        gain.connect(c.destination);
        osc.start(now);
        osc.stop(now + dur + 0.02);
      }

      function noiseBurst(dur, vol = 0.18, delay = 0, highpass = 800) {
        const c = ensureCtx();
        if (!c) return;
        const bufferSize = Math.max(1, Math.floor(c.sampleRate * dur));
        const buffer = c.createBuffer(1, bufferSize, c.sampleRate);
        const data = buffer.getChannelData(0);
        for (let i = 0; i < bufferSize; i++) {
          data[i] = (Math.random() * 2 - 1) * (1 - i / bufferSize);
        }
        const src = c.createBufferSource();
        src.buffer = buffer;
        const filter = c.createBiquadFilter();
        filter.type = 'highpass';
        filter.frequency.value = highpass;
        const gain = c.createGain();
        gain.gain.value = vol;
        src.connect(filter);
        filter.connect(gain);
        gain.connect(c.destination);
        src.start(c.currentTime + delay);
      }

      function playSfx(id) {
        if (!id) return;
        switch (id) {
          case 'boing':
            tone(180, 0.38, 'sine', 0.32, 0, 620);
            tone(320, 0.28, 'triangle', 0.18, 0.08, 220);
            break;
          case 'giggle':
            tone(540, 0.09, 'sine', 0.25, 0.00, 680);
            tone(660, 0.09, 'sine', 0.25, 0.10, 820);
            tone(580, 0.10, 'sine', 0.25, 0.21, 760);
            tone(720, 0.12, 'sine', 0.22, 0.33, 940);
            break;
          case 'bark':
            tone(290, 0.11, 'sawtooth', 0.22, 0.0, 140);
            noiseBurst(0.08, 0.14, 0.01, 600);
            tone(310, 0.13, 'sawtooth', 0.22, 0.16, 150);
            break;
          case 'trumpet':
            tone(523.25, 0.14, 'sawtooth', 0.18, 0.00);
            tone(659.25, 0.14, 'sawtooth', 0.18, 0.13);
            tone(783.99, 0.30, 'sawtooth', 0.22, 0.26);
            break;
          case 'pop':
            tone(260, 0.08, 'sine', 0.35, 0.0, 880);
            break;
          case 'applause':
            for (let i = 0; i < 6; i++) {
              noiseBurst(0.07, 0.15, i * 0.075, 1100);
            }
            break;
          case 'whoosh':
            noiseBurst(0.32, 0.22, 0.0, 400);
            tone(420, 0.28, 'sine', 0.12, 0.0, 110);
            break;
          default:
            tone(520, 0.15, 'sine', 0.25, 0, 740);
        }
      }

      const MUSIC_PATTERNS = {
        upbeat: { tempoMs: 260, type: 'triangle', notes: [523, 659, 784, 659, 880, 784, 659, 587] },
        silly:  { tempoMs: 240, type: 'square',   notes: [392, 523, 349, 494, 330, 440, 294, 587] },
        calm:   { tempoMs: 520, type: 'sine',     notes: [392, 440, 494, 587, 523, 494, 440, 392] },
        adventure: { tempoMs: 280, type: 'triangle', notes: [440, 523, 659, 659, 587, 659, 784, 880] },
      };

      function startMusic(trackId, volume = 0.35) {
        stopMusic();
        if (!trackId || !MUSIC_PATTERNS[trackId]) return;
        const c = ensureCtx();
        if (!c) return;
        activeMusicId = trackId;
        const pat = MUSIC_PATTERNS[trackId];
        musicStep = 0;
        musicGain = c.createGain();
        musicGain.gain.value = Math.max(0.02, Math.min(0.4, volume * 0.25));
        musicGain.connect(c.destination);

        musicTimer = setInterval(() => {
          if (!ctx || ctx.state !== 'running') return;
          const freq = pat.notes[musicStep % pat.notes.length];
          musicStep++;
          const now = ctx.currentTime;
          const osc = ctx.createOscillator();
          const env = ctx.createGain();
          osc.type = pat.type;
          osc.frequency.setValueAtTime(freq, now);
          env.gain.setValueAtTime(0.001, now);
          env.gain.linearRampToValueAtTime(1.0, now + 0.02);
          env.gain.exponentialRampToValueAtTime(0.001, now + pat.tempoMs / 1100);
          osc.connect(env);
          env.connect(musicGain);
          osc.start(now);
          osc.stop(now + pat.tempoMs / 1000);
        }, pat.tempoMs);
      }

      function stopMusic() {
        if (musicTimer) {
          clearInterval(musicTimer);
          musicTimer = null;
        }
        activeMusicId = null;
      }

      function pauseAll() {
        stopMusic();
      }

      return { playSfx, startMusic, stopMusic, pauseAll, ensureCtx, get activeMusicId() { return activeMusicId; } };
    })();

    function postBridge(type, extra = {}) {
      try {
        if (window.YtsBridge && window.YtsBridge.postMessage) {
          window.YtsBridge.postMessage(JSON.stringify(Object.assign({ type, cardId: CONFIG.id }, extra)));
        }
      } catch (_) {}
    }
  ''';

  static String _buildPhotoHtml(String escapedTitle, String safeConfigJson) {
    return '''<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8" />
<meta name="viewport" content="width=device-width,initial-scale=1,maximum-scale=1,user-scalable=no" />
<title>$escapedTitle</title>
<style>
  * { box-sizing: border-box; user-select: none; -webkit-user-select: none; -webkit-touch-callout: none; }
  html, body {
    margin: 0; padding: 0; width: 100%; height: 100%;
    overflow: hidden; background: #0B0D12;
    font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, sans-serif;
  }
  #stage {
    position: relative; width: 100%; height: 100%;
    overflow: hidden; background: #111827;
  }
  #photo-wrap {
    position: absolute; inset: 0;
    display: flex; align-items: center; justify-content: center;
    overflow: hidden;
  }
  #photo {
    width: 100%; height: 100%;
    object-fit: cover;
    transform-origin: center center;
    pointer-events: none;
  }
  #title-pill {
    position: absolute; top: 18px; left: 50%; transform: translateX(-50%);
    background: rgba(15, 23, 42, 0.68);
    color: #fff; padding: 8px 18px; border-radius: 999px;
    font-size: 18px; font-weight: 700; letter-spacing: 0.2px;
    backdrop-filter: blur(8px); -webkit-backdrop-filter: blur(8px);
    z-index: 20; max-width: 84%; text-align: center;
    white-space: nowrap; overflow: hidden; text-overflow: ellipsis;
  }
  .sticker {
    position: absolute; transform: translate(-50%, -50%);
    font-size: 56px; line-height: 1; pointer-events: none;
    filter: drop-shadow(0 4px 10px rgba(0,0,0,0.35));
    z-index: 12;
  }
  .hotspot {
    position: absolute; transform: translate(-50%, -50%);
    border-radius: 999px;
    border: 4px solid rgba(255, 255, 255, 0.92);
    background: radial-gradient(circle, rgba(250, 204, 21, 0.35) 0%, rgba(250, 204, 21, 0.08) 70%);
    box-shadow: 0 0 0 6px rgba(250, 204, 21, 0.25), 0 0 24px rgba(250, 204, 21, 0.7);
    animation: pulseRing 2.2s ease-in-out infinite;
    cursor: pointer; z-index: 15;
    display: flex; align-items: center; justify-content: center;
    -webkit-tap-highlight-color: transparent;
  }
  .hotspot.bouncing {
    animation: tapBounce 0.45s cubic-bezier(0.34, 1.56, 0.64, 1);
  }
  .hotspot-label {
    background: rgba(15, 23, 42, 0.72); color: #fff;
    font-size: 12px; font-weight: 700; padding: 2px 8px; border-radius: 999px;
    pointer-events: none;
  }
  @keyframes pulseRing {
    0%, 100% { transform: translate(-50%, -50%) scale(1.0); opacity: 0.92; }
    50% { transform: translate(-50%, -50%) scale(1.09); opacity: 1.0; }
  }
  @keyframes tapBounce {
    0% { transform: translate(-50%, -50%) scale(1.0); }
    35% { transform: translate(-50%, -50%) scale(1.32); }
    70% { transform: translate(-50%, -50%) scale(0.92); }
    100% { transform: translate(-50%, -50%) scale(1.0); }
  }
  #peekaboo-canvas {
    position: absolute; inset: 0; width: 100%; height: 100%;
    z-index: 30; touch-action: none;
    transition: opacity 0.55s ease;
  }
  #peekaboo-hint {
    position: absolute; bottom: 28px; left: 50%; transform: translateX(-50%);
    background: rgba(79, 70, 229, 0.88); color: #fff;
    padding: 10px 20px; border-radius: 999px;
    font-size: 16px; font-weight: 700; z-index: 31;
    pointer-events: none; transition: opacity 0.4s ease;
  }
</style>
</head>
<body>
<div id="stage">
  <div id="photo-wrap">
    <img id="photo" alt="$escapedTitle" />
  </div>
  <div id="title-pill" style="display:none"></div>
  <div id="stickers-layer"></div>
  <div id="hotspots-layer"></div>
  <canvas id="peekaboo-canvas" style="display:none"></canvas>
  <div id="peekaboo-hint" style="display:none">Rub the clouds for Peekaboo!</div>
</div>
<script>
  const CONFIG = $safeConfigJson;
  $_sharedAudioEngineJs

  const photoEl = document.getElementById('photo');
  const titlePill = document.getElementById('title-pill');
  const stickersLayer = document.getElementById('stickers-layer');
  const hotspotsLayer = document.getElementById('hotspots-layer');
  const activeAudios = new Set();

  function stopAllClips() {
    activeAudios.forEach((a) => { try { a.pause(); a.currentTime = 0; } catch (_) {} });
    activeAudios.clear();
    AudioEngine.pauseAll();
  }

  function playClip(src) {
    if (!src) return;
    stopAllClips();
    const audio = new Audio(src);
    audio.playsInline = true;
    activeAudios.add(audio);
    audio.addEventListener('ended', () => activeAudios.delete(audio));
    audio.play().catch(() => {});
  }

  // Configure photo & crop/rotation
  photoEl.src = CONFIG.media_file;
  const crop = CONFIG.crop || {};
  photoEl.style.objectFit = crop.fit_mode === 'contain' ? 'contain' : 'cover';
  const turns = ((crop.rotation_quarter_turns || 0) % 4 + 4) % 4;
  if (turns !== 0) {
    photoEl.style.transform = 'rotate(' + (turns * 90) + 'deg)';
  }

  if (CONFIG.title && CONFIG.title.trim().length > 0) {
    titlePill.textContent = CONFIG.title;
    titlePill.style.display = 'block';
    if (CONFIG.voice_label_file) {
      titlePill.style.cursor = 'pointer';
      titlePill.addEventListener('click', () => {
        postBridge('interaction');
        playClip(CONFIG.voice_label_file);
      });
    }
  }

  // Render stickers
  (CONFIG.stickers || []).forEach((s) => {
    const el = document.createElement('div');
    el.className = 'sticker';
    el.textContent = s.glyph || '⭐';
    el.style.left = (s.x * 100) + '%';
    el.style.top = (s.y * 100) + '%';
    const scale = s.scale || 1.0;
    const rot = s.rotation_deg || 0;
    el.style.transform = 'translate(-50%, -50%) scale(' + scale + ') rotate(' + rot + 'deg)';
    stickersLayer.appendChild(el);
  });

  // Render interactive tap-zone hotspots
  (CONFIG.hotspots || []).forEach((h) => {
    const btn = document.createElement('button');
    btn.type = 'button';
    btn.className = 'hotspot';
    btn.setAttribute('aria-label', h.label || 'Sound hotspot');
    const sizePct = Math.max(8, Math.min(44, (h.radius || 0.09) * 200));
    btn.style.left = (h.x * 100) + '%';
    btn.style.top = (h.y * 100) + '%';
    btn.style.width = sizePct + 'vmin';
    btn.style.height = sizePct + 'vmin';
    if (h.label) {
      const span = document.createElement('span');
      span.className = 'hotspot-label';
      span.textContent = h.label;
      btn.appendChild(span);
    }
    btn.addEventListener('click', (ev) => {
      ev.stopPropagation();
      postBridge('interaction');
      btn.classList.remove('bouncing');
      void btn.offsetWidth;
      btn.classList.add('bouncing');
      if (h.audio_file) {
        playClip(h.audio_file);
      } else if (h.sfx_id) {
        AudioEngine.playSfx(h.sfx_id);
      } else {
        AudioEngine.playSfx('pop');
      }
    });
    hotspotsLayer.appendChild(btn);
  });

  // Optional Peekaboo rub/tap-to-reveal overlay
  if (CONFIG.peekaboo_enabled) {
    const canvas = document.getElementById('peekaboo-canvas');
    const hint = document.getElementById('peekaboo-hint');
    canvas.style.display = 'block';
    hint.style.display = 'block';
    const c2d = canvas.getContext('2d');
    let rubbing = false;
    let revealed = false;
    let strokeCount = 0;

    function drawClouds() {
      const w = canvas.width = window.innerWidth;
      const h = canvas.height = window.innerHeight;
      c2d.globalCompositeOperation = 'source-over';
      const grad = c2d.createLinearGradient(0, 0, 0, h);
      grad.addColorStop(0, '#BAE6FD');
      grad.addColorStop(1, '#E0E7FF');
      c2d.fillStyle = grad;
      c2d.fillRect(0, 0, w, h);

      // Playful clouds & bubbles
      for (let i = 0; i < 18; i++) {
        const cx = ((i * 97) % 100) / 100 * w;
        const cy = ((i * 61) % 100) / 100 * h;
        const r = 34 + (i % 4) * 18;
        c2d.fillStyle = i % 2 === 0 ? 'rgba(255,255,255,0.92)' : 'rgba(255,255,255,0.65)';
        c2d.beginPath();
        c2d.arc(cx, cy, r, 0, Math.PI * 2);
        c2d.fill();
      }
    }

    function eraseAt(clientX, clientY) {
      if (revealed) return;
      const rect = canvas.getBoundingClientRect();
      const x = clientX - rect.left;
      const y = clientY - rect.top;
      c2d.globalCompositeOperation = 'destination-out';
      c2d.beginPath();
      c2d.arc(x, y, Math.max(46, Math.min(rect.width, rect.height) * 0.12), 0, Math.PI * 2);
      c2d.fill();
      strokeCount++;
      if (strokeCount % 6 === 0) {
        AudioEngine.playSfx('pop');
      }
      if (strokeCount >= 22) {
        finishPeekaboo();
      }
    }

    function finishPeekaboo() {
      if (revealed) return;
      revealed = true;
      rubbing = false;
      postBridge('unlock_swipe');
      postBridge('complete');
      AudioEngine.playSfx('giggle');
      canvas.style.opacity = '0';
      hint.style.opacity = '0';
      setTimeout(() => {
        canvas.style.display = 'none';
        hint.style.display = 'none';
      }, 550);
    }

    canvas.addEventListener('pointerdown', (e) => {
      if (revealed) return;
      rubbing = true;
      postBridge('interaction');
      postBridge('lock_swipe');
      canvas.setPointerCapture && canvas.setPointerCapture(e.pointerId);
      eraseAt(e.clientX, e.clientY);
    });
    canvas.addEventListener('pointermove', (e) => {
      if (!rubbing || revealed) return;
      eraseAt(e.clientX, e.clientY);
    });
    function endRub() {
      if (!rubbing) return;
      rubbing = false;
      postBridge('unlock_swipe');
    }
    canvas.addEventListener('pointerup', endRub);
    canvas.addEventListener('pointercancel', endRub);
    window.addEventListener('resize', () => { if (!revealed) drawClouds(); });
    drawClouds();
  }

  window.ytsOnActive = function() {
    if (CONFIG.voice_label_file && !CONFIG.peekaboo_enabled) {
      playClip(CONFIG.voice_label_file);
    }
  };
  window.ytsOnInactive = function() {
    stopAllClips();
    postBridge('unlock_swipe');
  };
  window.addEventListener('yts:pause', stopAllClips);
  window.addEventListener('yts:idle', (e) => {
    if (e && e.detail && e.detail.state === 'asleep') {
      window.ytsOnInactive();
    }
  });
  postBridge('ready');
</script>
</body>
</html>''';
  }

  static String _buildVideoHtml(String escapedTitle, String safeConfigJson) {
    return '''<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8" />
<meta name="viewport" content="width=device-width,initial-scale=1,maximum-scale=1,user-scalable=no" />
<title>$escapedTitle</title>
<style>
  * { box-sizing: border-box; user-select: none; -webkit-user-select: none; }
  html, body {
    margin: 0; padding: 0; width: 100%; height: 100%;
    overflow: hidden; background: #0B0D12;
    font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, sans-serif;
  }
  #stage {
    position: relative; width: 100%; height: 100%;
    display: flex; align-items: center; justify-content: center;
    background: #0B0D12;
  }
  #video {
    width: 100%; height: 100%; object-fit: cover;
  }
  #title-pill {
    position: absolute; top: 18px; left: 50%; transform: translateX(-50%);
    background: rgba(15, 23, 42, 0.68);
    color: #fff; padding: 8px 18px; border-radius: 999px;
    font-size: 18px; font-weight: 700; z-index: 20;
    max-width: 84%; text-align: center;
    white-space: nowrap; overflow: hidden; text-overflow: ellipsis;
  }
  #replay-btn {
    position: absolute; bottom: 28px; left: 50%; transform: translateX(-50%);
    background: rgba(79, 70, 229, 0.92); color: #fff;
    border: none; padding: 12px 24px; border-radius: 999px;
    font-size: 16px; font-weight: 700; z-index: 22;
    display: none; cursor: pointer;
  }
</style>
</head>
<body>
<div id="stage">
  <video id="video" playsinline webkit-playsinline preload="auto"></video>
  <div id="title-pill" style="display:none"></div>
  <button id="replay-btn" type="button">Play Again</button>
</div>
<script>
  const CONFIG = $safeConfigJson;
  $_sharedAudioEngineJs

  const video = document.getElementById('video');
  const titlePill = document.getElementById('title-pill');
  const replayBtn = document.getElementById('replay-btn');

  const trim = CONFIG.video_trim || {};
  const startSec = Math.max(0, (trim.start_ms || 0) / 1000);
  const endSec = (typeof trim.end_ms === 'number' && trim.end_ms > (trim.start_ms || 0))
    ? trim.end_ms / 1000
    : null;
  const muted = !!trim.muted;
  const musicTrackId = trim.music_track_id || null;
  const musicVolume = typeof trim.music_volume === 'number' ? trim.music_volume : 0.35;
  const loopClip = trim.loop_clip !== false;
  const sfxEvents = (trim.sfx_events || []).slice().sort((a, b) => a.timestamp_ms - b.timestamp_ms);

  let isActive = true;
  let firedSfxIds = new Set();
  let reportedComplete = false;

  if (CONFIG.title && CONFIG.title.trim().length > 0) {
    titlePill.textContent = CONFIG.title;
    titlePill.style.display = 'block';
  }

  video.src = CONFIG.media_file;
  video.muted = muted;

  function seekToStartAndPlay() {
    firedSfxIds.clear();
    replayBtn.style.display = 'none';
    try {
      if (Math.abs(video.currentTime - startSec) > 0.08) {
        video.currentTime = startSec;
      }
    } catch (_) {}
    video.play().catch(() => {});
    if (musicTrackId) {
      AudioEngine.startMusic(musicTrackId, musicVolume);
    }
  }

  function pausePlayback() {
    try { video.pause(); } catch (_) {}
    AudioEngine.pauseAll();
  }

  video.addEventListener('loadedmetadata', () => {
    try { video.currentTime = startSec; } catch (_) {}
    if (isActive) {
      seekToStartAndPlay();
    }
  });

  video.addEventListener('timeupdate', () => {
    const curMs = video.currentTime * 1000;
    for (const ev of sfxEvents) {
      if (!firedSfxIds.has(ev.id) && curMs >= ev.timestamp_ms && curMs < ev.timestamp_ms + 450) {
        firedSfxIds.add(ev.id);
        AudioEngine.playSfx(ev.sfx_id);
      }
    }
    if (endSec !== null && video.currentTime >= endSec) {
      if (!reportedComplete) {
        reportedComplete = true;
        postBridge('complete');
      }
      if (loopClip) {
        firedSfxIds.clear();
        video.currentTime = startSec;
        video.play().catch(() => {});
      } else {
        video.pause();
        AudioEngine.stopMusic();
        replayBtn.style.display = 'block';
      }
    }
  });

  video.addEventListener('ended', () => {
    if (!reportedComplete) {
      reportedComplete = true;
      postBridge('complete');
    }
    if (loopClip) {
      seekToStartAndPlay();
    } else {
      AudioEngine.stopMusic();
      replayBtn.style.display = 'block';
    }
  });

  replayBtn.addEventListener('click', () => {
    postBridge('interaction');
    AudioEngine.ensureCtx();
    seekToStartAndPlay();
  });

  video.addEventListener('click', () => {
    postBridge('interaction');
    AudioEngine.ensureCtx();
    if (video.paused) {
      seekToStartAndPlay();
    }
  });

  window.ytsOnActive = function() {
    isActive = true;
    seekToStartAndPlay();
  };
  window.ytsOnInactive = function() {
    isActive = false;
    pausePlayback();
  };
  window.addEventListener('yts:pause', pausePlayback);
  window.addEventListener('yts:idle', (e) => {
    if (e && e.detail && e.detail.state === 'asleep') {
      window.ytsOnInactive();
    }
  });
  postBridge('ready');
</script>
</body>
</html>''';
  }
}
