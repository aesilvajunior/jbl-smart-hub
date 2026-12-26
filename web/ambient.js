// Procedural Web Audio Ambient Sound Engine for Aura (zero external MP3s, seamless loop, sleep timer, auto-ducking)
window.AuraAmbientEngine = (() => {
  let ctx = null;
  let masterGain = null;
  let activeNodes = [];
  let crackleInterval = null;
  let sleepInterval = null;

  let currentSound = null; // { id, label, endAt }
  let isDucked = false;
  let onChangeCallback = null;

  const SOUNDS = {
    chuva: { id: "chuva", label: "chuva", aliases: ["chuva", "rain", "tempestade", "garoa"] },
    lareira: { id: "lareira", label: "lareira", aliases: ["lareira", "fogo", "fogueira", "fireplace"] },
    ruido_branco: { id: "ruido_branco", label: "ruído branco", aliases: ["ruido branco", "ruido", "white noise", "marrom", "ventilador"] },
    oceano: { id: "oceano", label: "oceano", aliases: ["oceano", "mar", "ondas", "praia", "ocean"] },
    relaxante: { id: "relaxante", label: "ambiente", aliases: ["relaxante", "lofi", "lo-fi", "calmo", "meditacao", "dormir", "ambiente"] }
  };

  function resolveSound(input) {
    const norm = String(input || "")
      .normalize("NFD")
      .replace(/[\u0300-\u036f]/g, "")
      .toLowerCase()
      .trim();
    for (const def of Object.values(SOUNDS)) {
      if (def.id === norm || def.aliases.some(a => norm.includes(a))) {
        return def;
      }
    }
    return SOUNDS.chuva;
  }

  function ensureContext(sharedCtx) {
    if (sharedCtx) {
      ctx = sharedCtx;
    } else if (!ctx) {
      const Ctx = window.AudioContext || window.webkitAudioContext;
      if (Ctx) ctx = new Ctx();
    }
    if (ctx && ctx.state === "suspended") {
      ctx.resume().catch(() => {});
    }
    return ctx;
  }

  function createNoiseBuffer(audioCtx, type = "pink", seconds = 4) {
    const len = audioCtx.sampleRate * seconds;
    const buffer = audioCtx.createBuffer(1, len, audioCtx.sampleRate);
    const out = buffer.getChannelData(0);
    if (type === "white") {
      for (let i = 0; i < len; i++) out[i] = Math.random() * 2 - 1;
    } else if (type === "brown") {
      let last = 0;
      for (let i = 0; i < len; i++) {
        const white = Math.random() * 2 - 1;
        out[i] = (last + 0.02 * white) / 1.02;
        last = out[i];
        out[i] *= 3.2;
      }
    } else {
      // Pink noise (Paul Kellet)
      let b0 = 0, b1 = 0, b2 = 0, b3 = 0, b4 = 0, b5 = 0, b6 = 0;
      for (let i = 0; i < len; i++) {
        const w = Math.random() * 2 - 1;
        b0 = 0.99886 * b0 + w * 0.0555179;
        b1 = 0.99332 * b1 + w * 0.0750759;
        b2 = 0.96900 * b2 + w * 0.1538520;
        b3 = 0.86650 * b3 + w * 0.3104856;
        b4 = 0.55000 * b4 + w * 0.5329522;
        b5 = -0.7616 * b5 - w * 0.0168980;
        out[i] = (b0 + b1 + b2 + b3 + b4 + b5 + b6 + w * 0.5362) * 0.11;
        b6 = w * 0.115926;
      }
    }
    return buffer;
  }

  function stopNodes() {
    clearInterval(crackleInterval);
    crackleInterval = null;
    clearInterval(sleepInterval);
    sleepInterval = null;
    for (const node of activeNodes) {
      try { if (node.stop) node.stop(); } catch {}
      try { node.disconnect(); } catch {}
    }
    activeNodes = [];
    if (masterGain) {
      try { masterGain.disconnect(); } catch {}
      masterGain = null;
    }
  }

  function play(soundName, durationMinutes = 0, sharedCtx = null) {
    const audioCtx = ensureContext(sharedCtx);
    if (!audioCtx) return null;

    stopNodes();

    const def = resolveSound(soundName);
    masterGain = audioCtx.createGain();
    const targetVol = isDucked ? 0.09 : 0.34;
    masterGain.gain.setValueAtTime(0.0001, audioCtx.currentTime);
    masterGain.gain.linearRampToValueAtTime(targetVol, audioCtx.currentTime + 1.2);
    masterGain.connect(audioCtx.destination);

    if (def.id === "chuva") {
      const src = audioCtx.createBufferSource();
      src.buffer = createNoiseBuffer(audioCtx, "pink", 4);
      src.loop = true;

      const bp = audioCtx.createBiquadFilter();
      bp.type = "bandpass";
      bp.frequency.value = 1150;
      bp.Q.value = 0.55;

      const low = audioCtx.createBiquadFilter();
      low.type = "lowpass";
      low.frequency.value = 3200;

      src.connect(bp);
      bp.connect(low);
      low.connect(masterGain);
      src.start();
      activeNodes.push(src, bp, low);
    } else if (def.id === "lareira") {
      const src = audioCtx.createBufferSource();
      src.buffer = createNoiseBuffer(audioCtx, "brown", 4);
      src.loop = true;

      const lp = audioCtx.createBiquadFilter();
      lp.type = "lowpass";
      lp.frequency.value = 280;

      src.connect(lp);
      lp.connect(masterGain);
      src.start();
      activeNodes.push(src, lp);

      // Estalos suaves aleatórios de brasa
      crackleInterval = setInterval(() => {
        if (!ctx || !masterGain || Math.random() > 0.42) return;
        const t = ctx.currentTime;
        const osc = ctx.createOscillator();
        const g = ctx.createGain();
        osc.type = "triangle";
        osc.frequency.setValueAtTime(1400 + Math.random() * 2400, t);
        g.gain.setValueAtTime(0.0001, t);
        g.gain.exponentialRampToValueAtTime(0.18 * Math.random(), t + 0.004);
        g.gain.exponentialRampToValueAtTime(0.0001, t + 0.035);
        osc.connect(g);
        g.connect(masterGain);
        osc.start(t);
        osc.stop(t + 0.04);
      }, 280);
    } else if (def.id === "oceano") {
      const src = audioCtx.createBufferSource();
      src.buffer = createNoiseBuffer(audioCtx, "brown", 5);
      src.loop = true;

      const lp = audioCtx.createBiquadFilter();
      lp.type = "lowpass";
      lp.frequency.value = 650;

      const waveGain = audioCtx.createGain();
      waveGain.gain.value = 0.55;

      const lfo = audioCtx.createOscillator();
      lfo.type = "sine";
      lfo.frequency.value = 0.11; // ~9s por onda
      const lfoDepth = audioCtx.createGain();
      lfoDepth.gain.value = 0.42;

      lfo.connect(lfoDepth);
      lfoDepth.connect(waveGain.gain);

      src.connect(lp);
      lp.connect(waveGain);
      waveGain.connect(masterGain);
      src.start();
      lfo.start();
      activeNodes.push(src, lp, waveGain, lfo, lfoDepth);
    } else if (def.id === "relaxante") {
      // Acorde ambiente quente (Fmaj9 suave)
      const freqs = [174.61, 220.0, 261.63, 329.63];
      for (const f of freqs) {
        const osc = audioCtx.createOscillator();
        const g = audioCtx.createGain();
        osc.type = "sine";
        osc.frequency.value = f;
        g.gain.value = 0.12;
        osc.connect(g);
        g.connect(masterGain);
        osc.start();
        activeNodes.push(osc, g);
      }
    } else {
      // Ruído branco / conforto suave
      const src = audioCtx.createBufferSource();
      src.buffer = createNoiseBuffer(audioCtx, "pink", 4);
      src.loop = true;

      const lp = audioCtx.createBiquadFilter();
      lp.type = "lowpass";
      lp.frequency.value = 1800;

      src.connect(lp);
      lp.connect(masterGain);
      src.start();
      activeNodes.push(src, lp);
    }

    const mins = Number(durationMinutes) || 0;
    const endAt = mins > 0 ? Date.now() + mins * 60 * 1000 : null;
    currentSound = { id: def.id, label: def.label, endAt };

    if (endAt) {
      sleepInterval = setInterval(() => {
        if (!currentSound) return;
        if (Date.now() >= currentSound.endAt) {
          stop(true);
        } else {
          notifyChange();
        }
      }, 1000);
    }

    notifyChange();
    return currentSound;
  }

  function stop(fade = false) {
    if (!currentSound) return;
    currentSound = null;
    if (fade && ctx && masterGain) {
      const now = ctx.currentTime;
      masterGain.gain.cancelScheduledValues(now);
      masterGain.gain.setValueAtTime(masterGain.gain.value, now);
      masterGain.gain.linearRampToValueAtTime(0.0001, now + 2.0);
      setTimeout(() => stopNodes(), 2100);
    } else {
      stopNodes();
    }
    notifyChange();
  }

  function setDucked(duck) {
    isDucked = Boolean(duck);
    if (ctx && masterGain) {
      const now = ctx.currentTime;
      masterGain.gain.cancelScheduledValues(now);
      masterGain.gain.linearRampToValueAtTime(isDucked ? 0.08 : 0.34, now + 0.3);
    }
  }

  function getState() {
    return currentSound;
  }

  function onChange(cb) {
    onChangeCallback = cb;
  }

  function notifyChange() {
    onChangeCallback?.(currentSound);
  }

  return { play, stop, setDucked, getState, onChange };
})();
