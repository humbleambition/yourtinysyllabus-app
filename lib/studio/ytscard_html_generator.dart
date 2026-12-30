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
      let sfxGain = null;
      let activeMusicId = null;
      let musicStep = 0;
      const activeMusicNodes = new Set();
      const activeSfxNodes = new Set();

      function ensureCtx() {
        if (!ctx) {
          const AC = window.AudioContext || window.webkitAudioContext;
          if (AC) ctx = new AC();
        }
        if (ctx && !sfxGain) {
          sfxGain = ctx.createGain();
          sfxGain.gain.value = 1.0;
          sfxGain.connect(ctx.destination);
        }
        if (ctx && ctx.state === 'suspended') {
          ctx.resume().catch(() => {});
        }
        return ctx;
      }

      function withRunningCtx(fn) {
        const c = ensureCtx();
        if (!c) return;
        if (c.state === 'suspended') {
          c.resume().then(() => {
            if (ctx === c && c.state === 'running') fn(c);
          }).catch(() => {});
        } else {
          fn(c);
        }
      }

      function trackNode(set, node) {
        set.add(node);
        node.onended = () => {
          set.delete(node);
          try { node.disconnect(); } catch (_) {}
        };
      }

      function tone(freq, dur, type = 'sine', vol = 0.25, delay = 0, endFreq = null) {
        withRunningCtx((c) => {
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
          gain.connect(sfxGain || c.destination);
          trackNode(activeSfxNodes, osc);
          osc.start(now);
          osc.stop(now + dur + 0.02);
        });
      }

      function noiseBurst(dur, vol = 0.18, delay = 0, highpass = 800) {
        withRunningCtx((c) => {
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
          gain.connect(sfxGain || c.destination);
          trackNode(activeSfxNodes, src);
          src.start(c.currentTime + delay);
        });
      }

      function playSfx(id) {
        if (!id) return;
        switch (id) {
          case 'boing':
            tone(180, 0.38, 'sine', 0.36, 0, 620);
            tone(320, 0.28, 'triangle', 0.20, 0.08, 220);
            break;
          case 'giggle':
            tone(540, 0.09, 'sine', 0.28, 0.00, 680);
            tone(660, 0.09, 'sine', 0.28, 0.10, 820);
            tone(580, 0.10, 'sine', 0.28, 0.21, 760);
            tone(720, 0.12, 'sine', 0.25, 0.33, 940);
            break;
          case 'bark':
            tone(290, 0.11, 'sawtooth', 0.24, 0.0, 140);
            noiseBurst(0.08, 0.16, 0.01, 600);
            tone(310, 0.13, 'sawtooth', 0.24, 0.16, 150);
            break;
          case 'trumpet':
            tone(523.25, 0.14, 'sawtooth', 0.20, 0.00);
            tone(659.25, 0.14, 'sawtooth', 0.20, 0.13);
            tone(783.99, 0.30, 'sawtooth', 0.24, 0.26);
            break;
          case 'pop':
            tone(260, 0.08, 'sine', 0.38, 0.0, 880);
            break;
          case 'applause':
            for (let i = 0; i < 6; i++) {
              noiseBurst(0.07, 0.18, i * 0.075, 1100);
            }
            break;
          case 'whoosh':
            noiseBurst(0.32, 0.24, 0.0, 400);
            tone(420, 0.28, 'sine', 0.15, 0.0, 110);
            break;
          default:
            tone(520, 0.15, 'sine', 0.28, 0, 740);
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

        const scheduleNote = () => {
          if (!ctx || !musicGain || activeMusicId !== trackId) return;
          if (ctx.state !== 'running') {
            ctx.resume().catch(() => {});
            return;
          }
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
          trackNode(activeMusicNodes, osc);
          osc.start(now);
          osc.stop(now + pat.tempoMs / 1000);
        };

        scheduleNote();
        musicTimer = setInterval(scheduleNote, pat.tempoMs);
      }

      function stopMusic() {
        if (musicTimer) {
          clearInterval(musicTimer);
          musicTimer = null;
        }
        activeMusicId = null;
        activeMusicNodes.forEach((node) => {
          try { node.stop(); } catch (_) {}
          try { node.disconnect(); } catch (_) {}
        });
        activeMusicNodes.clear();
        if (musicGain) {
          try { musicGain.disconnect(); } catch (_) {}
          musicGain = null;
        }
      }

      function stopSfx() {
        activeSfxNodes.forEach((node) => {
          try { node.stop(); } catch (_) {}
          try { node.disconnect(); } catch (_) {}
        });
        activeSfxNodes.clear();
      }

      function pauseAll() {
        stopMusic();
        stopSfx();
        if (ctx && ctx.state === 'running') {
          ctx.suspend().catch(() => {});
        }
      }

      function dispose() {
        pauseAll();
        if (ctx) {
          try { ctx.close(); } catch (_) {}
          ctx = null;
          sfxGain = null;
        }
      }

      return {
        playSfx,
        startMusic,
        stopMusic,
        stopSfx,
        pauseAll,
        dispose,
        ensureCtx,
        withRunningCtx,
        get activeMusicId() { return activeMusicId; },
      };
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
<meta name="viewport" content="width=device-width,initial-scale=1,maximum-scale=1,user-scalable=no,viewport-fit=cover" />
<title>$escapedTitle</title>
<style>
  * { box-sizing: border-box; user-select: none; -webkit-user-select: none; -webkit-touch-callout: none; }
  html, body {
    margin: 0; padding: 0; width: 100%; height: 100%;
    overflow: hidden; background: #0B0D12;
    font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, sans-serif;
  }
  #stage {
    position: fixed;
    top: env(safe-area-inset-top, 0px);
    right: env(safe-area-inset-right, 0px);
    bottom: env(safe-area-inset-bottom, 0px);
    left: env(safe-area-inset-left, 0px);
    overflow: hidden;
    background: #111827;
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
  #voice-pill {
    position: absolute; bottom: 24px; right: 18px;
    background: rgba(234, 88, 12, 0.94); color: #fff;
    border: 3px solid rgba(255, 255, 255, 0.92);
    border-radius: 999px; padding: 10px 16px;
    font-size: 15px; font-weight: 800; cursor: pointer;
    z-index: 24; display: none;
    box-shadow: 0 6px 18px rgba(0, 0, 0, 0.32);
  }
  #doodles-canvas {
    position: absolute; inset: 0; width: 100%; height: 100%;
    pointer-events: none; z-index: 10;
  }
  #text-layer {
    position: absolute; inset: 0; pointer-events: none; z-index: 14;
  }
  .text-overlay {
    position: absolute; transform: translate(-50%, -50%);
    font-weight: 800; text-align: center; white-space: pre-wrap;
    max-width: 84%; padding: 4px 10px; border-radius: 10px;
    text-shadow: 0 2px 8px rgba(0, 0, 0, 0.72);
  }
  #stickers-layer, #hotspots-layer {
    position: absolute; inset: 0; pointer-events: none;
  }
  #hotspots-layer { z-index: 15; }
  #stickers-layer { z-index: 12; }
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
    cursor: pointer; z-index: 15; pointer-events: auto;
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
  <canvas id="doodles-canvas"></canvas>
  <div id="title-pill" style="display:none"></div>
  <div id="stickers-layer"></div>
  <div id="text-layer"></div>
  <div id="hotspots-layer"></div>
  <button id="voice-pill" type="button" aria-label="Play voice greeting">🔊 Listen</button>
  <canvas id="peekaboo-canvas" style="display:none"></canvas>
  <div id="peekaboo-hint" style="display:none">Rub the clouds for Peekaboo!</div>
</div>
<script>
  const CONFIG = $safeConfigJson;
  $_sharedAudioEngineJs

  const stageEl = document.getElementById('stage');
  const photoEl = document.getElementById('photo');
  const doodlesCanvas = document.getElementById('doodles-canvas');
  const titlePill = document.getElementById('title-pill');
  const voicePill = document.getElementById('voice-pill');
  const stickersLayer = document.getElementById('stickers-layer');
  const textLayer = document.getElementById('text-layer');
  const hotspotsLayer = document.getElementById('hotspots-layer');
  const activeAudios = new Set();
  const activeVoiceSources = new Set();
  const decodedBufferCache = new Map();

  function stopAllClips() {
    activeAudios.forEach((a) => {
      try {
        a.pause();
        a.currentTime = 0;
        a.removeAttribute('src');
        a.load();
      } catch (_) {}
    });
    activeAudios.clear();
    activeVoiceSources.forEach((src) => {
      try { src.stop(); } catch (_) {}
      try { src.disconnect(); } catch (_) {}
    });
    activeVoiceSources.clear();
    AudioEngine.pauseAll();
  }

  function playViaWebAudio(resolvedUrl) {
    const c = AudioEngine.ensureCtx();
    if (!c || typeof fetch !== 'function') return;
    const playBuf = (decoded) => {
      AudioEngine.withRunningCtx((ctx) => {
        const src = ctx.createBufferSource();
        src.buffer = decoded;
        src.connect(ctx.destination);
        activeVoiceSources.add(src);
        src.onended = () => {
          activeVoiceSources.delete(src);
          try { src.disconnect(); } catch (_) {}
        };
        src.start(0);
      });
    };
    if (decodedBufferCache.has(resolvedUrl)) {
      playBuf(decodedBufferCache.get(resolvedUrl));
      return;
    }
    fetch(resolvedUrl)
      .then((res) => res.arrayBuffer())
      .then((arr) => c.decodeAudioData(arr.slice(0)))
      .then((decoded) => {
        decodedBufferCache.set(resolvedUrl, decoded);
        playBuf(decoded);
      })
      .catch(() => {});
  }

  function playClip(src) {
    if (!src) return;
    stopAllClips();
    AudioEngine.ensureCtx();
    let resolvedUrl = src;
    try {
      resolvedUrl = new URL(src, window.location.href).href;
    } catch (_) {}
    const audio = new Audio();
    audio.preload = 'auto';
    audio.playsInline = true;
    audio.setAttribute('playsinline', '');
    audio.setAttribute('webkit-playsinline', '');
    audio.volume = 1.0;
    audio.src = resolvedUrl;
    activeAudios.add(audio);
    const cleanup = () => {
      activeAudios.delete(audio);
      try { audio.removeAttribute('src'); } catch (_) {}
    };
    audio.addEventListener('ended', cleanup);
    audio.addEventListener('error', () => {
      cleanup();
      playViaWebAudio(resolvedUrl);
    });
    const playPromise = audio.play();
    if (playPromise && typeof playPromise.catch === 'function') {
      playPromise.catch(() => {
        cleanup();
        playViaWebAudio(resolvedUrl);
      });
    }
  }

  // Configure photo & crop/rotation with orientation-safe 90/270 framing
  photoEl.src = CONFIG.media_file;
  const crop = CONFIG.crop || {};
  photoEl.style.objectFit = crop.fit_mode === 'contain' ? 'contain' : 'cover';
  const turns = ((crop.rotation_quarter_turns || 0) % 4 + 4) % 4;
  function updatePhotoTransform() {
    const rect = stageEl.getBoundingClientRect();
    if (turns === 1 || turns === 3) {
      photoEl.style.width = Math.max(1, rect.height) + 'px';
      photoEl.style.height = Math.max(1, rect.width) + 'px';
    } else {
      photoEl.style.width = '100%';
      photoEl.style.height = '100%';
    }
    photoEl.style.transform = turns !== 0 ? ('rotate(' + (turns * 90) + 'deg)') : 'none';
  }
  updatePhotoTransform();

  // Apply photo filter preset
  const FILTER_CSS = {
    none: 'none',
    warm: 'sepia(0.28) saturate(1.22) brightness(1.04)',
    bright: 'brightness(1.16) contrast(1.06) saturate(1.12)',
    pastel: 'saturate(0.86) brightness(1.10) contrast(0.92)',
    bw: 'grayscale(1) contrast(1.12)',
  };
  photoEl.style.filter = FILTER_CSS[CONFIG.photo_filter || 'none'] || 'none';

  // Render doodles in normalized stage coordinates
  function drawDoodles() {
    const strokes = CONFIG.doodles || [];
    if (!doodlesCanvas || strokes.length === 0) return;
    const rect = stageEl.getBoundingClientRect();
    const dpr = Math.min(window.devicePixelRatio || 1, 3);
    const w = doodlesCanvas.width = Math.max(1, Math.round(rect.width * dpr));
    const h = doodlesCanvas.height = Math.max(1, Math.round(rect.height * dpr));
    const dc = doodlesCanvas.getContext('2d');
    dc.clearRect(0, 0, w, h);
    dc.lineCap = 'round';
    dc.lineJoin = 'round';
    strokes.forEach((stroke) => {
      const pts = stroke.points || [];
      if (pts.length === 0) return;
      dc.strokeStyle = stroke.color_hex || '#FACC15';
      dc.fillStyle = stroke.color_hex || '#FACC15';
      dc.lineWidth = Math.max(2, (stroke.stroke_width || 6) * dpr);
      if (pts.length === 1) {
        dc.beginPath();
        dc.arc(pts[0].x * w, pts[0].y * h, dc.lineWidth / 2, 0, Math.PI * 2);
        dc.fill();
        return;
      }
      dc.beginPath();
      dc.moveTo(pts[0].x * w, pts[0].y * h);
      for (let i = 1; i < pts.length; i++) {
        dc.lineTo(pts[i].x * w, pts[i].y * h);
      }
      dc.stroke();
    });
  }
  drawDoodles();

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

  // Always expose a tap-to-hear voice button when a photo voice clip exists,
  // even when the title is blank.
  if (CONFIG.voice_label_file) {
    voicePill.style.display = 'inline-flex';
    voicePill.addEventListener('click', (ev) => {
      ev.stopPropagation();
      postBridge('interaction');
      playClip(CONFIG.voice_label_file);
    });
  }

  // Render text overlays
  (CONFIG.text_overlays || []).forEach((t) => {
    const el = document.createElement('div');
    el.className = 'text-overlay';
    el.textContent = t.text || '';
    el.style.left = (t.x * 100) + '%';
    el.style.top = (t.y * 100) + '%';
    el.style.color = t.color_hex || '#FFFFFF';
    el.style.fontSize = (t.font_size || 24) + 'px';
    textLayer.appendChild(el);
  });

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

  // Render interactive tap-zone hotspots aligned to #stage normalized coordinates
  const hotspotButtons = [];
  function layoutHotspots() {
    const rect = stageEl.getBoundingClientRect();
    const shortest = Math.max(1, Math.min(rect.width, rect.height));
    hotspotButtons.forEach(({ btn, h }) => {
      const diameterPx = Math.max(40, Math.min(shortest * 0.44, (h.radius || 0.09) * 2 * shortest));
      btn.style.left = (h.x * 100) + '%';
      btn.style.top = (h.y * 100) + '%';
      btn.style.width = diameterPx + 'px';
      btn.style.height = diameterPx + 'px';
    });
  }

  (CONFIG.hotspots || []).forEach((h) => {
    const btn = document.createElement('button');
    btn.type = 'button';
    btn.className = 'hotspot';
    btn.setAttribute('aria-label', h.label || 'Sound hotspot');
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
    hotspotButtons.push({ btn, h });
  });
  layoutHotspots();

  // Optional Peekaboo / Hide-and-Find rub-to-reveal overlay with DPR + safe-area
  // + orientation-preserving normalized coordinate mapping.
  if (CONFIG.peekaboo_enabled) {
    const canvas = document.getElementById('peekaboo-canvas');
    const hint = document.getElementById('peekaboo-hint');
    canvas.style.display = 'block';
    hint.style.display = 'block';
    const c2d = canvas.getContext('2d');
    let rubbing = false;
    let revealed = false;
    let strokeCount = 0;
    let lastNorm = null;
    const wipeStrokes = [];
    const coveredCells = new Set();
    const revealedTargets = new Set();

    function getStageRect() {
      return canvas.getBoundingClientRect();
    }

    function mapPointerToNormalized(clientX, clientY) {
      const rect = getStageRect();
      if (rect.width <= 0 || rect.height <= 0) return null;
      const nx = Math.max(0, Math.min(1, (clientX - rect.left) / rect.width));
      const ny = Math.max(0, Math.min(1, (clientY - rect.top) / rect.height));
      return { nx, ny, rect };
    }

    function computeBrushRadiusPx(rect) {
      const cssRadius = Math.max(42, Math.min(rect.width, rect.height) * 0.12);
      const scaleX = canvas.width / Math.max(1, rect.width);
      const scaleY = canvas.height / Math.max(1, rect.height);
      return cssRadius * ((scaleX + scaleY) * 0.5);
    }

    function paintEraseSegment(fromNorm, toNorm, rect) {
      const radiusPx = computeBrushRadiusPx(rect);
      const x1 = fromNorm.nx * canvas.width;
      const y1 = fromNorm.ny * canvas.height;
      const x2 = toNorm.nx * canvas.width;
      const y2 = toNorm.ny * canvas.height;
      c2d.save();
      c2d.globalCompositeOperation = 'destination-out';
      c2d.lineCap = 'round';
      c2d.lineJoin = 'round';
      c2d.strokeStyle = 'rgba(0,0,0,1)';
      c2d.fillStyle = 'rgba(0,0,0,1)';
      c2d.lineWidth = radiusPx * 2;
      c2d.beginPath();
      c2d.moveTo(x1, y1);
      c2d.lineTo(x2, y2);
      c2d.stroke();
      c2d.beginPath();
      c2d.arc(x2, y2, radiusPx, 0, Math.PI * 2);
      c2d.fill();
      c2d.restore();
    }

    function drawClouds() {
      const rect = getStageRect();
      if (rect.width <= 0 || rect.height <= 0) return;
      const dpr = Math.min(window.devicePixelRatio || 1, 3);
      const w = canvas.width = Math.max(1, Math.round(rect.width * dpr));
      const h = canvas.height = Math.max(1, Math.round(rect.height * dpr));
      c2d.globalCompositeOperation = 'source-over';
      const grad = c2d.createLinearGradient(0, 0, 0, h);
      grad.addColorStop(0, '#BAE6FD');
      grad.addColorStop(1, '#E0E7FF');
      c2d.fillStyle = grad;
      c2d.fillRect(0, 0, w, h);

      // Playful clouds & bubbles scaled with canvas backing store
      for (let i = 0; i < 18; i++) {
        const cx = ((i * 97) % 100) / 100 * w;
        const cy = ((i * 61) % 100) / 100 * h;
        const r = (34 + (i % 4) * 18) * dpr;
        c2d.fillStyle = i % 2 === 0 ? 'rgba(255,255,255,0.92)' : 'rgba(255,255,255,0.65)';
        c2d.beginPath();
        c2d.arc(cx, cy, r, 0, Math.PI * 2);
        c2d.fill();
      }

      // Replay normalized wipe strokes so orientation/resize preserves exact alignment
      for (const seg of wipeStrokes) {
        paintEraseSegment(seg.from, seg.to, rect);
      }
    }

    function checkTargetsAt(norm, rect) {
      const cssRadius = Math.max(42, Math.min(rect.width, rect.height) * 0.12);
      const shortest = Math.min(rect.width, rect.height);
      (CONFIG.hotspots || []).forEach((h) => {
        if (revealedTargets.has(h.id)) return;
        const dx = (norm.nx - h.x) * rect.width;
        const dy = (norm.ny - h.y) * rect.height;
        const targetRadius = (h.radius || 0.09) * shortest;
        if (Math.hypot(dx, dy) <= cssRadius + targetRadius) {
          revealedTargets.add(h.id);
        }
      });
    }

    function eraseAt(clientX, clientY, isStart) {
      if (revealed) return;
      const mapped = mapPointerToNormalized(clientX, clientY);
      if (!mapped) return;
      const cur = { nx: mapped.nx, ny: mapped.ny };
      const from = (!isStart && lastNorm) ? lastNorm : cur;
      wipeStrokes.push({ from, to: cur });
      lastNorm = cur;
      paintEraseSegment(from, cur, mapped.rect);
      const gx = Math.min(7, Math.floor(cur.nx * 8));
      const gy = Math.min(7, Math.floor(cur.ny * 8));
      coveredCells.add(gx + ',' + gy);
      checkTargetsAt(cur, mapped.rect);
      strokeCount++;
      if (strokeCount % 6 === 0) {
        AudioEngine.playSfx('pop');
      }
      const totalTargets = (CONFIG.hotspots || []).length;
      const allTargetsWiped = totalTargets > 0 && revealedTargets.size >= totalTargets && coveredCells.size >= 8;
      if (strokeCount >= 22 || coveredCells.size >= 24 || allTargetsWiped) {
        finishPeekaboo();
      }
    }

    function finishPeekaboo() {
      if (revealed) return;
      revealed = true;
      rubbing = false;
      lastNorm = null;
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

    let rubFailSafe = null;
    function armRubFailSafe() {
      if (rubFailSafe) clearTimeout(rubFailSafe);
      rubFailSafe = setTimeout(endRub, 4000);
    }
    function endRub() {
      if (rubFailSafe) { clearTimeout(rubFailSafe); rubFailSafe = null; }
      if (!rubbing) return;
      rubbing = false;
      lastNorm = null;
      postBridge('unlock_swipe');
    }
    canvas.addEventListener('pointerdown', (e) => {
      if (revealed) return;
      rubbing = true;
      lastNorm = null;
      armRubFailSafe();
      AudioEngine.ensureCtx();
      postBridge('interaction');
      postBridge('lock_swipe');
      canvas.setPointerCapture && canvas.setPointerCapture(e.pointerId);
      eraseAt(e.clientX, e.clientY, true);
    });
    canvas.addEventListener('pointermove', (e) => {
      if (!rubbing || revealed) return;
      armRubFailSafe();
      eraseAt(e.clientX, e.clientY, false);
    });
    canvas.addEventListener('pointerup', endRub);
    canvas.addEventListener('pointercancel', endRub);
    canvas.addEventListener('lostpointercapture', endRub);
    window.addEventListener('blur', endRub);
    window.addEventListener('pagehide', endRub);
    document.addEventListener('visibilitychange', () => {
      if (document.hidden) endRub();
    });

    const handleLayoutSync = () => {
      updatePhotoTransform();
      drawDoodles();
      layoutHotspots();
      if (!revealed) drawClouds();
    };
    window.addEventListener('resize', handleLayoutSync);
    window.addEventListener('orientationchange', handleLayoutSync);
    if (window.visualViewport) {
      window.visualViewport.addEventListener('resize', handleLayoutSync);
    }
    if (typeof ResizeObserver === 'function') {
      new ResizeObserver(handleLayoutSync).observe(stageEl);
    }
    drawClouds();
  } else {
    const handlePhotoLayout = () => {
      updatePhotoTransform();
      drawDoodles();
      layoutHotspots();
    };
    window.addEventListener('resize', handlePhotoLayout);
    window.addEventListener('orientationchange', handlePhotoLayout);
    if (typeof ResizeObserver === 'function') {
      new ResizeObserver(handlePhotoLayout).observe(stageEl);
    }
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
  window.addEventListener('pagehide', window.ytsOnInactive);
  window.addEventListener('beforeunload', () => {
    stopAllClips();
    AudioEngine.dispose();
  });
  document.addEventListener('visibilitychange', () => {
    if (document.hidden) window.ytsOnInactive();
  });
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
<meta name="viewport" content="width=device-width,initial-scale=1,maximum-scale=1,user-scalable=no,viewport-fit=cover" />
<title>$escapedTitle</title>
<style>
  * { box-sizing: border-box; user-select: none; -webkit-user-select: none; }
  html, body {
    margin: 0; padding: 0; width: 100%; height: 100%;
    overflow: hidden; background: #0B0D12;
    font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, sans-serif;
  }
  #stage {
    position: fixed;
    top: env(safe-area-inset-top, 0px);
    right: env(safe-area-inset-right, 0px);
    bottom: env(safe-area-inset-bottom, 0px);
    left: env(safe-area-inset-left, 0px);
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
  let lastTickMs = startSec * 1000;
  let rafId = null;

  if (CONFIG.title && CONFIG.title.trim().length > 0) {
    titlePill.textContent = CONFIG.title;
    titlePill.style.display = 'block';
  }

  video.src = CONFIG.media_file;
  video.muted = muted;

  function cancelSfxLoop() {
    if (rafId !== null) {
      cancelAnimationFrame(rafId);
      rafId = null;
    }
  }

  function triggerSfxUpTo(curMs) {
    if (curMs < lastTickMs - 200) {
      firedSfxIds.clear();
      lastTickMs = curMs;
    }
    for (const ev of sfxEvents) {
      if (!firedSfxIds.has(ev.id) && curMs >= ev.timestamp_ms && lastTickMs - 150 <= ev.timestamp_ms) {
        firedSfxIds.add(ev.id);
        AudioEngine.playSfx(ev.sfx_id);
      }
    }
    lastTickMs = curMs;
  }

  function sfxTickLoop() {
    if (!isActive || video.paused || video.ended) {
      rafId = null;
      return;
    }
    triggerSfxUpTo(video.currentTime * 1000);
    rafId = requestAnimationFrame(sfxTickLoop);
  }

  function startSfxLoop() {
    cancelSfxLoop();
    if (sfxEvents.length > 0 && isActive) {
      rafId = requestAnimationFrame(sfxTickLoop);
    }
  }

  function seekToStartAndPlay() {
    firedSfxIds.clear();
    lastTickMs = startSec * 1000;
    replayBtn.style.display = 'none';
    AudioEngine.ensureCtx();
    try {
      if (Math.abs(video.currentTime - startSec) > 0.08) {
        video.currentTime = startSec;
      }
    } catch (_) {}
    video.play().catch(() => {});
    if (musicTrackId) {
      AudioEngine.startMusic(musicTrackId, musicVolume);
    }
    startSfxLoop();
  }

  function pausePlayback() {
    cancelSfxLoop();
    try { video.pause(); } catch (_) {}
    AudioEngine.pauseAll();
  }

  video.addEventListener('loadedmetadata', () => {
    try { video.currentTime = startSec; } catch (_) {}
    if (isActive) {
      seekToStartAndPlay();
    }
  });

  video.addEventListener('play', () => {
    if (!isActive) {
      pausePlayback();
      return;
    }
    AudioEngine.ensureCtx();
    if (musicTrackId && AudioEngine.activeMusicId !== musicTrackId) {
      AudioEngine.startMusic(musicTrackId, musicVolume);
    }
    startSfxLoop();
  });

  video.addEventListener('timeupdate', () => {
    if (!isActive) return;
    const curMs = video.currentTime * 1000;
    triggerSfxUpTo(curMs);
    if (endSec !== null && video.currentTime >= endSec) {
      if (!reportedComplete) {
        reportedComplete = true;
        postBridge('complete');
      }
      if (loopClip) {
        firedSfxIds.clear();
        lastTickMs = startSec * 1000;
        video.currentTime = startSec;
        video.play().catch(() => {});
      } else {
        pausePlayback();
        replayBtn.style.display = 'block';
      }
    }
  });

  video.addEventListener('ended', () => {
    if (!reportedComplete) {
      reportedComplete = true;
      postBridge('complete');
    }
    if (loopClip && isActive) {
      seekToStartAndPlay();
    } else {
      pausePlayback();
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
  window.addEventListener('pagehide', window.ytsOnInactive);
  window.addEventListener('beforeunload', () => {
    isActive = false;
    pausePlayback();
    AudioEngine.dispose();
  });
  document.addEventListener('visibilitychange', () => {
    if (document.hidden) window.ytsOnInactive();
  });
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
