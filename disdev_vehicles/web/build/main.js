// DisDev Vehicles (disdev_vehicles) - DisDev Studio, MIT License - https://discord.gg/DrSNm7w7tP
// Centred prompt inside a trunk. Messages of client/trunk_inside.lua:
//   { action: 'trunkPrompt', data: { visible: boolean, state?: 'exit' | 'force' | 'locked', key?: string, label?: string } }
// 'locked' = greyed, no key cap. Never takes the focus, no request back to Lua.
// Break in (client/theft_screen.lua):
//   { action: 'lock', data: { token, stages: ('easy'|'medium'|'hard')[], title, help, quit } }  lock game, keyboard
//     focus: a needle goes round once per round, any key stops it, inside the lit part the round is won; X gives up.
//     Same design as the lock of DisDev Convoy Heist. Answer: POST lockOver { token, won }.
//   { action: 'lockHide', data: { token? } }
//   { action: 'progress', data: { visible, ms?, label?, quit? } }  progress ring of the key cloner (no focus).
// Beacon of a stolen vehicle (client/beacon.lua), never the focus:
//   { action: 'beacon', data: { visible, state?: 'idle' | 'active', title?, text? } }
// Mileage chip above it (client/mileage.lua shows and hides it), never the focus:
//   { action: 'mileage', data: { visible, title?, text? } }  text already formatted (« 12 345 km »)
// Seatbelt sound of this player only (client/seatbelt.lua), never the focus:
//   { action: 'beltSound', data: { on: boolean, volume: number 0-1 } }  on = buckle click, off = release + webbing
//   rolling back. Made by Web Audio (filtered noise and short tones): no sound file is shipped.
(function () {
  'use strict';
  var root = document.getElementById('prompt');
  var cap = document.getElementById('cap');
  var key = document.getElementById('key');
  var label = document.getElementById('label');

  function density() {
    var u = window.innerHeight / 1080;
    if (!(u > 0)) u = 1;
    return Math.min(2, Math.max(0.8, u));
  }
  function applyDensity() {
    document.documentElement.style.fontSize = 16 * density() + 'px';
  }
  applyDensity();
  window.addEventListener('resize', applyDensity);

  // a string of the Lua side, cut to max characters ('' for anything else)
  function text(value, max) {
    return typeof value === 'string' ? value.slice(0, max) : '';
  }

  // ------------------------------------------------------------------ prompt inside a trunk
  function showPrompt(data) {
    if (!data || data.visible !== true) {
      root.hidden = true;
      return;
    }
    var locked = data.state === 'locked';
    var keyText = text(data.key, 12);
    key.textContent = keyText;
    cap.hidden = locked || keyText === '';
    cap.classList.toggle('is-pill', keyText.length > 1);
    label.textContent = text(data.label, 64);
    root.classList.toggle('is-disabled', locked);
    root.hidden = false;
  }

  // ------------------------------------------------------------------ lock game
  var LAP_MS = 1440;
  var SPECS = {
    easy: { area: 50, lap: LAP_MS },
    medium: { area: 40, lap: LAP_MS / 1.5 },
    hard: { area: 25, lap: LAP_MS / 1.75 },
  };
  var FIRST_ANGLE = 120; // the lit part never starts sooner: time to see it
  var ROUND_MS = 350;
  var END_MS = 500;
  var READY_MS = 300;
  var MAX_FRAME_MS = 50;
  var IGNORED = { Escape: 1, Tab: 1, Shift: 1, Control: 1, Alt: 1, Meta: 1, CapsLock: 1, AltGraph: 1, ContextMenu: 1 };
  var RESOURCE = typeof window.GetParentResourceName === 'function' ? window.GetParentResourceName() : 'disdev_vehicles';

  var lockEl = document.getElementById('lock');
  var zoneEl = document.getElementById('lock-zone');
  var needleEl = document.getElementById('lock-needle');
  var roundsEl = document.getElementById('lock-rounds');
  var shackleEl = document.getElementById('lock-shackle');
  var game = null;

  function pointAt(angle) {
    var a = ((angle - 90) * Math.PI) / 180;
    return 100 + 82 * Math.cos(a) + ' ' + (100 + 82 * Math.sin(a));
  }
  function arc(from, width) {
    return 'M ' + pointAt(from) + ' A 82 82 0 0 1 ' + pointAt(from + width);
  }
  function post(name, body) {
    fetch('https://' + RESOURCE + '/' + name, { method: 'POST', body: JSON.stringify(body) }).catch(function () {});
  }
  function keyAction(key) {
    if (typeof key !== 'string') return null;
    if (key.toLowerCase() === 'x') return 'quit';
    if (IGNORED[key] || /^F\d+$/.test(key)) return null;
    return 'stop';
  }
  function drawRounds() {
    roundsEl.textContent = '';
    if (game.stages.length < 2) return;
    for (var i = 0; i < game.stages.length; i++) {
      var dot = document.createElement('span');
      if (i < game.passed) dot.className = 'is-on';
      roundsEl.appendChild(dot);
    }
  }
  function setPhase(phase) {
    lockEl.classList.remove('is-turn', 'is-hit', 'is-miss');
    lockEl.classList.add('is-' + phase);
    var open = game && game.passed >= game.stages.length;
    shackleEl.setAttribute('d', open ? 'M8 11V7a4 4 0 0 1 7.5-2' : 'M8 11V7a4 4 0 0 1 8 0v4');
  }
  function stopGame() {
    if (!game) return;
    window.cancelAnimationFrame(game.frame);
    window.clearTimeout(game.timer);
    window.removeEventListener('keydown', onKey, true);
  }
  function hideLock() {
    stopGame();
    game = null;
    lockEl.hidden = true;
  }
  function finish(won) {
    var g = game;
    if (!g) return;
    stopGame();
    g.timer = window.setTimeout(function () {
      if (game !== g) return;
      post('lockOver', { token: g.token, won: won });
      hideLock();
    }, END_MS);
  }
  function startRound() {
    var g = game;
    g.spec = SPECS[g.stages[g.round]] || SPECS.medium;
    g.start = FIRST_ANGLE + Math.random() * (360 - g.spec.area - FIRST_ANGLE);
    g.elapsed = 0;
    g.last = Date.now();
    g.turning = true;
    zoneEl.setAttribute('d', arc(g.start, g.spec.area));
    setPhase('turn');
    drawRounds();
    var turn = function () {
      if (game !== g || !g.turning) return;
      if (draw(g) >= 360) endRound(false);
      else g.frame = window.requestAnimationFrame(turn);
    };
    g.frame = window.requestAnimationFrame(turn);
  }
  function draw(g) {
    var now = Date.now();
    if (g.ready) g.elapsed += Math.min(MAX_FRAME_MS, Math.max(0, now - g.last));
    g.last = now;
    var angle = (g.elapsed / g.spec.lap) * 360;
    needleEl.setAttribute('transform', 'rotate(' + Math.min(360, angle) + ' 100 100)');
    return angle;
  }
  function endRound(hit) {
    var g = game;
    if (!g || !g.turning) return;
    g.turning = false;
    window.cancelAnimationFrame(g.frame);
    if (hit) g.passed += 1;
    setPhase(hit ? 'hit' : 'miss');
    drawRounds();
    if (!hit) return finish(false);
    if (g.passed >= g.stages.length) return finish(true);
    g.timer = window.setTimeout(function () {
      if (game !== g) return;
      g.round += 1;
      startRound();
    }, ROUND_MS);
  }
  function onKey(e) {
    var g = game;
    if (!g) return;
    e.preventDefault();
    if (e.repeat || !g.turning) return;
    var what = keyAction(e.key);
    if (what === 'quit') endRound(false);
    else if (what === 'stop' && g.ready) {
      var angle = draw(g);
      endRound(angle >= g.start && angle <= g.start + g.spec.area);
    }
  }
  function showLock(data) {
    hideLock();
    if (!data || typeof data.token !== 'string') return;
    var stages = Array.isArray(data.stages) ? data.stages.slice(0, 6) : [];
    if (stages.length === 0) stages = ['medium'];
    document.getElementById('lock-title').textContent = text(data.title, 64);
    document.getElementById('lock-help').textContent = text(data.help, 160);
    document.getElementById('lock-quit').textContent = text(data.quit, 32);
    game = { token: data.token, stages: stages, round: 0, passed: 0, ready: false, frame: 0, timer: 0 };
    lockEl.hidden = false;
    window.addEventListener('keydown', onKey, true);
    startRound();
    // on screen first: two frames (laid out, then painted), then a short look at the dial
    var g = game;
    window.requestAnimationFrame(function () {
      window.requestAnimationFrame(function () {
        window.setTimeout(function () {
          if (game === g) g.ready = true;
        }, READY_MS);
      });
    });
  }

  // ------------------------------------------------------------------ progress ring of the key cloner
  var progressEl = document.getElementById('progress');
  var fillEl = document.getElementById('progress-fill');
  var CIRCUMFERENCE = 2 * Math.PI * 42;
  var progressFrame = 0;

  function showProgress(data) {
    window.cancelAnimationFrame(progressFrame);
    if (!data || data.visible !== true) {
      progressEl.hidden = true;
      return;
    }
    var ms = Math.max(500, Math.min(120000, Number(data.ms) || 0));
    document.getElementById('progress-label').textContent = text(data.label, 64);
    document.getElementById('progress-quit').textContent = text(data.quit, 32);
    fillEl.style.strokeDasharray = String(CIRCUMFERENCE);
    var started = Date.now();
    var step = function () {
      var part = Math.min(1, (Date.now() - started) / ms);
      fillEl.style.strokeDashoffset = String(CIRCUMFERENCE * (1 - part));
      if (part < 1) progressFrame = window.requestAnimationFrame(step);
    };
    progressEl.hidden = false;
    step();
  }

  // lockHide without a token (resource stopping) hides any game; with one, only that game
  function onLockHide(data) {
    if (!data || !data.token || (game && data.token === game.token)) hideLock();
  }

  // ------------------------------------------------------------------ beacon on the HUD
  var beaconEl = document.getElementById('beacon');

  function showBeacon(data) {
    if (!data || data.visible !== true) {
      beaconEl.hidden = true;
      return;
    }
    document.getElementById('beacon-title').textContent = text(data.title, 40);
    document.getElementById('beacon-sub').textContent = text(data.text, 64);
    beaconEl.classList.toggle('is-active', data.state === 'active');
    beaconEl.hidden = false;
  }

  // ------------------------------------------------------------------ mileage chip on the HUD
  var mileageEl = document.getElementById('mileage');

  function showMileage(data) {
    if (!data || data.visible !== true) {
      mileageEl.hidden = true;
      return;
    }
    document.getElementById('mileage-title').textContent = text(data.title, 40);
    document.getElementById('mileage-sub').textContent = text(data.text, 32);
    mileageEl.hidden = false;
  }

  // ---------------------------------------------------------------- seatbelt sound (Web Audio, no file)
  var audio = null;
  var noise = null;

  function audioContext() {
    if (!audio) {
      var Ctx = window.AudioContext || window.webkitAudioContext;
      if (!Ctx) return null;
      audio = new Ctx();
      // half a second of white noise, reused by every click and by the webbing
      noise = audio.createBuffer(1, Math.floor(audio.sampleRate * 0.5), audio.sampleRate);
      var samples = noise.getChannelData(0);
      for (var i = 0; i < samples.length; i++) samples[i] = Math.random() * 2 - 1;
    }
    if (audio.state === 'suspended') audio.resume();
    return audio;
  }

  // a burst of noise through a band-pass filter: the metal of the buckle (freqTo sweeps it: the webbing)
  function burst(out, at, length, freq, freqTo, q, level) {
    var src = audio.createBufferSource();
    src.buffer = noise;
    var band = audio.createBiquadFilter();
    band.type = 'bandpass';
    band.Q.value = q;
    band.frequency.setValueAtTime(freq, at);
    if (freqTo) band.frequency.exponentialRampToValueAtTime(freqTo, at + length);
    var gain = audio.createGain();
    gain.gain.setValueAtTime(0.0001, at);
    gain.gain.exponentialRampToValueAtTime(level, at + Math.min(0.004, length / 4));
    gain.gain.exponentialRampToValueAtTime(0.0001, at + length);
    src.connect(band);
    band.connect(gain);
    gain.connect(out);
    src.start(at, Math.random() * 0.2, length + 0.02);
  }

  // a short tone fading out: the body of a click (low thunk) or the ring of the latch (high, quiet)
  function tone(out, at, length, hz, level) {
    var osc = audio.createOscillator();
    osc.type = 'sine';
    osc.frequency.setValueAtTime(hz, at);
    osc.frequency.exponentialRampToValueAtTime(hz * 0.8, at + length);
    var gain = audio.createGain();
    gain.gain.setValueAtTime(level, at);
    gain.gain.exponentialRampToValueAtTime(0.0001, at + length);
    osc.connect(gain);
    gain.connect(out);
    osc.start(at);
    osc.stop(at + length + 0.02);
  }

  function beltSound(data) {
    var volume = data && typeof data.volume === 'number' ? Math.max(0, Math.min(1, data.volume)) : 0;
    if (volume <= 0 || !audioContext()) return;
    var out = audio.createGain();
    out.gain.value = volume * 0.9;
    out.connect(audio.destination);
    var t = audio.currentTime + 0.01;
    if (data.on === true) {
      // the tongue slides in, then the latch snaps shut
      burst(out, t, 0.018, 3200, 0, 1.2, 0.5);
      tone(out, t, 0.03, 190, 0.25);
      burst(out, t + 0.085, 0.012, 5200, 0, 2.5, 0.9);
      tone(out, t + 0.085, 0.07, 2300, 0.06);
      tone(out, t + 0.085, 0.025, 260, 0.35);
    } else {
      // the button releases the tongue, the webbing rolls back into the pillar, the retractor stops
      burst(out, t, 0.012, 2600, 0, 1.5, 0.7);
      tone(out, t, 0.03, 170, 0.3);
      burst(out, t + 0.05, 0.36, 1400, 450, 0.9, 0.22);
      burst(out, t + 0.43, 0.014, 2000, 0, 1.5, 0.35);
      tone(out, t + 0.43, 0.025, 150, 0.2);
    }
    setTimeout(function () {
      out.disconnect();
    }, 800);
  }

  window.addEventListener('message', function (event) {
    var msg = event.data;
    if (!msg) return;
    if (msg.action === 'beacon') return showBeacon(msg.data);
    if (msg.action === 'mileage') return showMileage(msg.data);
    if (msg.action === 'beltSound') return beltSound(msg.data);
    if (msg.action === 'trunkPrompt') showPrompt(msg.data);
    else if (msg.action === 'lock') showLock(msg.data);
    else if (msg.action === 'lockHide') onLockHide(msg.data);
    else if (msg.action === 'progress') showProgress(msg.data);
  });
})();
