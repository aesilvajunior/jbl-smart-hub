(() => {
  const STORAGE_KEY = "jbl_smart_hub_pwa_v1";
  const isIOS = /iPad|iPhone|iPod/.test(navigator.userAgent) ||
    (navigator.platform === "MacIntel" && navigator.maxTouchPoints > 1);

  const defaultSettings = {
    provider: "gemini",
    model: "gemini-2.5-flash",
    voice: "Aoede",
    apiKey: "",
    wakeWordsRaw: "aura, ei jbl, ok jbl, jarvis",
    city: "São Paulo",
    continuous: false,
    wakeLock: true,
    haUrl: "",
    haToken: "",
    webhooks: []
  };

  let settings = loadSettings();
  let state = "standby"; // standby | listening | thinking | speaking
  let wakeLockSentinel = null;
  let audioCtx = null;
  let playerUnlocked = false;
  let ttsFallbackUnlocked = false;
  let currentAudioURL = null;

  // MediaRecorder + VAD state
  let mediaStream = null;
  let mediaRecorder = null;
  let recordedChunks = [];
  let recordedMimeType = "audio/mp4";
  let vadFrameId = null;
  let vadAnalyser = null;
  let vadSource = null;
  let speechDetected = false;
  let lastSoundAt = 0;
  let recordingStartAt = 0;
  let maxRecordTimer = null;

  let activeTimers = [];
  let haDevices = [];
  let history = [];

  const els = {
    statusDot: document.getElementById("statusDot"),
    voiceOrb: document.getElementById("voiceOrb"),
    whisperMain: document.getElementById("whisperMain"),
    whisperSub: document.getElementById("whisperSub"),
    timersStrip: document.getElementById("timersStrip"),
    toggleKeyboardBtn: document.getElementById("toggleKeyboardBtn"),
    textForm: document.getElementById("textForm"),
    textInput: document.getElementById("textInput"),
    auraPlayer: document.getElementById("auraPlayer"),
    openSettingsBtn: document.getElementById("openSettingsBtn"),
    closeSettingsBtn: document.getElementById("closeSettingsBtn"),
    settingsModal: document.getElementById("settingsModal"),
    setProvider: document.getElementById("setProvider"),
    setModel: document.getElementById("setModel"),
    setVoice: document.getElementById("setVoice"),
    setApiKey: document.getElementById("setApiKey"),
    testAiBtn: document.getElementById("testAiBtn"),
    testAudioBtn: document.getElementById("testAudioBtn"),
    aiTestStatus: document.getElementById("aiTestStatus"),
    setWakeWords: document.getElementById("setWakeWords"),
    setCity: document.getElementById("setCity"),
    setContinuous: document.getElementById("setContinuous"),
    setWakeLock: document.getElementById("setWakeLock"),
    setHaUrl: document.getElementById("setHaUrl"),
    setHaToken: document.getElementById("setHaToken"),
    syncHaBtn: document.getElementById("syncHaBtn"),
    haStatus: document.getElementById("haStatus"),
    webhooksList: document.getElementById("webhooksList"),
    newHookName: document.getElementById("newHookName"),
    newHookUrl: document.getElementById("newHookUrl"),
    addHookBtn: document.getElementById("addHookBtn")
  };

  function loadSettings() {
    try {
      const raw = localStorage.getItem(STORAGE_KEY);
      return raw ? { ...defaultSettings, ...JSON.parse(raw) } : { ...defaultSettings };
    } catch {
      return { ...defaultSettings };
    }
  }

  function saveSettings() {
    localStorage.setItem(STORAGE_KEY, JSON.stringify(settings));
  }

  function normalize(str) {
    return (str || "")
      .normalize("NFD")
      .replace(/[\u0300-\u036f]/g, "")
      .toLowerCase()
      .trim();
  }

  // MARK: - iOS Safari Audio Unlock (HTMLAudioElement + AudioContext)

  function makeSilentWavURL() {
    const sampleRate = 8000;
    const numSamples = 400; // 50ms
    const buffer = new ArrayBuffer(44 + numSamples * 2);
    const view = new DataView(buffer);
    const writeStr = (off, s) => { for (let i = 0; i < s.length; i++) view.setUint8(off + i, s.charCodeAt(i)); };
    writeStr(0, "RIFF");
    view.setUint32(4, 36 + numSamples * 2, true);
    writeStr(8, "WAVE");
    writeStr(12, "fmt ");
    view.setUint32(16, 16, true);
    view.setUint16(20, 1, true);
    view.setUint16(22, 1, true);
    view.setUint32(24, sampleRate, true);
    view.setUint32(28, sampleRate * 2, true);
    view.setUint16(32, 2, true);
    view.setUint16(34, 16, true);
    writeStr(36, "data");
    view.setUint32(40, numSamples * 2, true);
    return URL.createObjectURL(new Blob([buffer], { type: "audio/wav" }));
  }

  function ensureAudioContext() {
    if (!audioCtx) {
      const Ctx = window.AudioContext || window.webkitAudioContext;
      if (Ctx) audioCtx = new Ctx();
    }
    if (audioCtx && audioCtx.state === "suspended") {
      audioCtx.resume().catch(() => {});
    }
  }

  function unlockIOSAudioSync() {
    ensureAudioContext();

    // Desbloqueia o <audio> persistente sincronamente no toque (crucial no iOS Safari!)
    if (!playerUnlocked && els.auraPlayer) {
      const silentURL = makeSilentWavURL();
      els.auraPlayer.src = silentURL;
      els.auraPlayer.play()
        .then(() => {
          playerUnlocked = true;
          URL.revokeObjectURL(silentURL);
        })
        .catch(() => {});
    }

    if (!ttsFallbackUnlocked && "speechSynthesis" in window) {
      try {
        const u = new SpeechSynthesisUtterance(" ");
        u.lang = "pt-BR";
        u.volume = 0;
        u.rate = 10;
        window.speechSynthesis.speak(u);
        ttsFallbackUnlocked = true;
      } catch {}
    }
  }

  function playChime(type) {
    ensureAudioContext();
    if (!audioCtx) return;

    const sequences = {
      wake: [[587.33, 0.08], [880.0, 0.13]],
      accepted: [[880.0, 0.07], [659.25, 0.10]],
      error: [[329.63, 0.11], [246.94, 0.15]],
      alarm: [
        [880.0, 0.14], [0, 0.07],
        [880.0, 0.14], [0, 0.07],
        [1174.66, 0.25], [0, 0.15],
        [880.0, 0.14], [0, 0.07],
        [1174.66, 0.30]
      ]
    };

    const notes = sequences[type] || sequences.wake;
    let time = audioCtx.currentTime + 0.02;

    for (const [freq, dur] of notes) {
      if (freq > 0) {
        const osc = audioCtx.createOscillator();
        const gain = audioCtx.createGain();
        osc.type = "sine";
        osc.frequency.setValueAtTime(freq, time);
        gain.gain.setValueAtTime(0.0001, time);
        gain.gain.exponentialRampToValueAtTime(type === "alarm" ? 0.36 : 0.18, time + 0.02);
        gain.gain.exponentialRampToValueAtTime(0.0001, time + dur);
        osc.connect(gain);
        gain.connect(audioCtx.destination);
        osc.start(time);
        osc.stop(time + dur + 0.01);
      }
      time += dur;
    }
  }

  // MARK: - Wake Lock

  async function updateWakeLock() {
    try {
      if (settings.wakeLock && "wakeLock" in navigator) {
        if (!wakeLockSentinel) {
          wakeLockSentinel = await navigator.wakeLock.request("screen");
          wakeLockSentinel.addEventListener("release", () => { wakeLockSentinel = null; });
        }
      } else if (wakeLockSentinel) {
        await wakeLockSentinel.release();
        wakeLockSentinel = null;
      }
    } catch {}
  }

  document.addEventListener("visibilitychange", () => {
    if (document.visibilityState === "visible") updateWakeLock();
  });

  // MARK: - UI State

  function setState(newState, mainText, subText = "") {
    state = newState;
    els.voiceOrb.dataset.state = newState;
    els.statusDot.classList.toggle("active", newState !== "standby");
    if (newState !== "listening") {
      els.voiceOrb.style.setProperty("--level", "0");
    }
    if (mainText !== undefined) els.whisperMain.textContent = mainText;
    if (subText !== undefined) els.whisperSub.textContent = subText;
  }

  // MARK: - Reliable iOS Voice Capture (MediaRecorder + Real-Time VAD)

  function pickRecorderMimeType() {
    if (typeof MediaRecorder === "undefined") return "";
    const candidates = [
      "audio/mp4",
      "audio/webm;codecs=opus",
      "audio/webm",
      "audio/ogg;codecs=opus"
    ];
    for (const mime of candidates) {
      if (MediaRecorder.isTypeSupported(mime)) return mime;
    }
    return "";
  }

  function cleanupMic() {
    cancelAnimationFrame(vadFrameId);
    vadFrameId = null;
    clearTimeout(maxRecordTimer);
    maxRecordTimer = null;

    if (vadSource) {
      try { vadSource.disconnect(); } catch {}
      vadSource = null;
    }
    vadAnalyser = null;

    if (mediaStream) {
      mediaStream.getTracks().forEach(t => t.stop());
      mediaStream = null;
    }
    els.voiceOrb.style.setProperty("--level", "0");
  }

  async function startVoiceRecording() {
    stopPlayback();

    if (!settings.apiKey.trim()) {
      setState("standby", "adicione sua chave do Gemini em •••", "necessária para voz natural");
      return;
    }

    if (!navigator.mediaDevices || !navigator.mediaDevices.getUserMedia) {
      setState("standby", "microfone indisponível neste navegador", "abra pelo Safari em HTTPS");
      return;
    }

    setState("listening", "ouvindo...", "toque no orb para enviar");
    playChime("wake");

    try {
      mediaStream = await navigator.mediaDevices.getUserMedia({
        audio: {
          echoCancellation: true,
          noiseSuppression: true,
          autoGainControl: true
        }
      });
    } catch (err) {
      setState("standby", "permissão de microfone negada", "libere em Ajustes > Safari > Microfone");
      return;
    }

    recordedChunks = [];
    recordedMimeType = pickRecorderMimeType();

    try {
      mediaRecorder = recordedMimeType
        ? new MediaRecorder(mediaStream, { mimeType: recordedMimeType })
        : new MediaRecorder(mediaStream);
    } catch {
      mediaRecorder = new MediaRecorder(mediaStream);
    }

    mediaRecorder.ondataavailable = (e) => {
      if (e.data && e.data.size > 0) recordedChunks.push(e.data);
    };

    mediaRecorder.onstop = () => {
      const mime = (mediaRecorder && mediaRecorder.mimeType) || recordedMimeType || "audio/mp4";
      const blob = new Blob(recordedChunks, { type: mime });
      cleanupMic();

      if (blob.size < 1200) {
        setState("standby", "toque para falar", "não ouvi áudio suficiente");
        return;
      }
      processRecordedAudio(blob, mime);
    };

    // Analisador em tempo real para animar o orb + detectar silêncio automático
    ensureAudioContext();
    if (audioCtx) {
      vadSource = audioCtx.createMediaStreamSource(mediaStream);
      vadAnalyser = audioCtx.createAnalyser();
      vadAnalyser.fftSize = 512;
      vadSource.connect(vadAnalyser);
    }

    speechDetected = false;
    recordingStartAt = Date.now();
    lastSoundAt = Date.now();
    mediaRecorder.start(250);

    // Limite máximo de 15 segundos por comando
    maxRecordTimer = setTimeout(() => stopVoiceRecording(), 15000);

    monitorAudioLevel();
  }

  function monitorAudioLevel() {
    if (!vadAnalyser || state !== "listening") return;
    const data = new Uint8Array(vadAnalyser.fftSize);
    vadAnalyser.getByteTimeDomainData(data);

    let sum = 0;
    for (let i = 0; i < data.length; i++) {
      const v = (data[i] - 128) / 128;
      sum += v * v;
    }
    const rms = Math.sqrt(sum / data.length);
    const visualLevel = Math.min(1, rms * 6.5);
    els.voiceOrb.style.setProperty("--level", visualLevel.toFixed(3));

    const now = Date.now();
    if (rms > 0.025) {
      speechDetected = true;
      lastSoundAt = now;
      els.whisperSub.textContent = "captando voz...";
    } else if (speechDetected && now - lastSoundAt > 1600 && now - recordingStartAt > 1200) {
      // Usuário terminou de falar -> envia automaticamente!
      stopVoiceRecording();
      return;
    }

    vadFrameId = requestAnimationFrame(monitorAudioLevel);
  }

  function stopVoiceRecording() {
    if (mediaRecorder && mediaRecorder.state === "recording") {
      try {
        mediaRecorder.stop();
      } catch {
        cleanupMic();
        setState("standby", "toque para falar", "");
      }
    } else {
      cleanupMic();
    }
  }

  function blobToBase64(blob) {
    return new Promise((resolve, reject) => {
      const reader = new FileReader();
      reader.onloadend = () => {
        const res = String(reader.result || "");
        const idx = res.indexOf(",");
        resolve(idx >= 0 ? res.slice(idx + 1) : res);
      };
      reader.onerror = reject;
      reader.readAsDataURL(blob);
    });
  }

  // MARK: - Natural Neural TTS (Gemini 2.5 Flash TTS / OpenAI TTS + Fallback)

  function stopPlayback() {
    if (els.auraPlayer) {
      els.auraPlayer.pause();
      els.auraPlayer.currentTime = 0;
    }
    if (currentAudioURL) {
      URL.revokeObjectURL(currentAudioURL);
      currentAudioURL = null;
    }
    window.speechSynthesis?.cancel();
  }

  function pcmBase64ToWavBlob(base64PCM, sampleRate = 24000) {
    const bin = atob(base64PCM);
    const pcmLen = bin.length;
    const buffer = new ArrayBuffer(44 + pcmLen);
    const view = new DataView(buffer);
    const bytes = new Uint8Array(buffer);

    const writeStr = (off, s) => { for (let i = 0; i < s.length; i++) view.setUint8(off + i, s.charCodeAt(i)); };
    writeStr(0, "RIFF");
    view.setUint32(4, 36 + pcmLen, true);
    writeStr(8, "WAVE");
    writeStr(12, "fmt ");
    view.setUint32(16, 16, true);
    view.setUint16(20, 1, true); // PCM
    view.setUint16(22, 1, true); // Mono
    view.setUint32(24, sampleRate, true);
    view.setUint32(28, sampleRate * 2, true);
    view.setUint16(32, 2, true);
    view.setUint16(34, 16, true);
    writeStr(36, "data");
    view.setUint32(40, pcmLen, true);

    for (let i = 0; i < pcmLen; i++) {
      bytes[44 + i] = bin.charCodeAt(i);
    }
    return new Blob([buffer], { type: "audio/wav" });
  }

  async function synthesizeGeminiNeuralTTS(text) {
    const apiKey = settings.apiKey.trim();
    const voiceName = settings.voice || "Aoede";
    const url = `https://generativelanguage.googleapis.com/v1beta/models/gemini-2.5-flash-preview-tts:generateContent?key=${encodeURIComponent(apiKey)}`;

    const res = await fetch(url, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({
        contents: [
          {
            parts: [
              { text: `Fale em português do Brasil de forma natural, calorosa, fluida e humana: ${text}` }
            ]
          }
        ],
        generationConfig: {
          temperature: 1.0,
          responseModalities: ["AUDIO"],
          speechConfig: {
            voiceConfig: {
              prebuiltVoiceConfig: { voiceName }
            }
          }
        }
      })
    });

    if (!res.ok) throw new Error(`TTS HTTP ${res.status}`);
    const data = await res.json();
    const inline = data.candidates?.[0]?.content?.parts?.[0]?.inlineData;
    if (!inline?.data) throw new Error("Áudio vazio do Gemini TTS");
    return pcmBase64ToWavBlob(inline.data, 24000);
  }

  async function synthesizeOpenAITTS(text) {
    const res = await fetch("https://api.openai.com/v1/audio/speech", {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        Authorization: `Bearer ${settings.apiKey.trim()}`
      },
      body: JSON.stringify({
        model: "tts-1",
        voice: "nova",
        input: text
      })
    });
    if (!res.ok) throw new Error(`OpenAI TTS HTTP ${res.status}`);
    return await res.blob();
  }

  function playBlobOnJBL(blob, onDone) {
    stopPlayback();
    currentAudioURL = URL.createObjectURL(blob);
    els.auraPlayer.src = currentAudioURL;
    els.auraPlayer.volume = 1.0;

    let finished = false;
    const done = () => {
      if (finished) return;
      finished = true;
      onDone?.();
    };

    els.auraPlayer.onended = done;
    els.auraPlayer.onerror = done;

    // Pausa curta no iOS para garantir retorno HFP -> A2DP de alta qualidade na JBL Go 2
    const delay = isIOS ? 250 : 20;
    setTimeout(() => {
      els.auraPlayer.play().catch(() => {
        // Se Safari bloquear autoplay por algum motivo, cai para speechSynthesis
        done();
      });
    }, delay);
  }

  function speakFallbackRobot(text, onDone) {
    if (!("speechSynthesis" in window)) {
      onDone?.();
      return;
    }
    window.speechSynthesis.cancel();
    const utter = new SpeechSynthesisUtterance(text);
    utter.lang = "pt-BR";
    utter.rate = 1.02;
    const voices = window.speechSynthesis.getVoices();
    const pt = voices.find(v => v.lang.toLowerCase().startsWith("pt-br") && /luciana|fernanda|google|enhanced/i.test(v.name)) ||
      voices.find(v => v.lang.toLowerCase().startsWith("pt"));
    if (pt) utter.voice = pt;

    let finished = false;
    const done = () => { if (!finished) { finished = true; onDone?.(); } };
    utter.onend = done;
    utter.onerror = done;
    window.speechSynthesis.speak(utter);
    setTimeout(done, Math.max(4500, text.length * 120));
  }

  async function speakNatural(text, subNote = "") {
    const clean = (text || "").replace(/[*#`]/g, "").trim();
    if (!clean) {
      setState("standby", "toque para falar", "");
      return;
    }

    const onFinished = () => {
      if (state === "speaking") {
        setState("standby", "toque para falar", "");
      }
    };

    // Usa voz neural natural se houver chave de API
    if (settings.apiKey.trim()) {
      setState("thinking", clean, "gerando voz natural...");
      try {
        const audioBlob = settings.provider === "openai"
          ? await synthesizeOpenAITTS(clean)
          : await synthesizeGeminiNeuralTTS(clean);
        setState("speaking", clean, subNote);
        playBlobOnJBL(audioBlob, onFinished);
        return;
      } catch (err) {
        // Fallback silencioso para speechSynthesis se TTS neural falhar/429
        setState("speaking", clean, subNote || "voz local (fallback)");
        speakFallbackRobot(clean, onFinished);
        return;
      }
    }

    setState("speaking", clean, subNote);
    speakFallbackRobot(clean, onFinished);
  }

  // MARK: - Timers

  function addTimer(seconds, label) {
    const secs = Math.max(1, Math.round(seconds));
    activeTimers.push({
      id: Date.now() + Math.random(),
      label: label || "timer",
      endAt: Date.now() + secs * 1000
    });
    renderTimers();
  }

  function cancelAllTimers() {
    const count = activeTimers.length;
    activeTimers = [];
    renderTimers();
    return count;
  }

  function formatRemaining(ms) {
    const total = Math.max(0, Math.ceil(ms / 1000));
    const h = Math.floor(total / 3600);
    const m = Math.floor((total % 3600) / 60);
    const s = total % 60;
    const pad = n => String(n).padStart(2, "0");
    return h > 0 ? `${pad(h)}:${pad(m)}:${pad(s)}` : `${pad(m)}:${pad(s)}`;
  }

  function renderTimers() {
    els.timersStrip.innerHTML = "";
    for (const t of activeTimers) {
      const chip = document.createElement("div");
      chip.className = "timer-chip";
      chip.innerHTML = `<span></span><button aria-label="Cancelar">×</button>`;
      chip.querySelector("span").textContent = `${formatRemaining(t.endAt - Date.now())} · ${t.label}`;
      chip.querySelector("button").onclick = () => {
        activeTimers = activeTimers.filter(x => x.id !== t.id);
        renderTimers();
      };
      els.timersStrip.appendChild(chip);
    }
  }

  setInterval(() => {
    if (!activeTimers.length) return;
    const now = Date.now();
    const expired = activeTimers.filter(t => t.endAt <= now);
    if (expired.length) {
      activeTimers = activeTimers.filter(t => t.endAt > now);
      for (const t of expired) {
        playChime("alarm");
        setTimeout(() => speakNatural(`Atenção, o timer ${t.label} terminou.`), 1600);
      }
    }
    renderTimers();
  }, 1000);

  // MARK: - Weather & Smart Home

  async function fetchWeather(city) {
    const q = encodeURIComponent(city || settings.city || "São Paulo");
    const geoRes = await fetch(`https://geocoding-api.open-meteo.com/v1/search?name=${q}&count=1&language=pt&format=json`);
    const geo = await geoRes.json();
    const place = geo.results?.[0];
    if (!place) throw new Error("Cidade não encontrada.");

    const fcRes = await fetch(`https://api.open-meteo.com/v1/forecast?latitude=${place.latitude}&longitude=${place.longitude}&current=temperature_2m,apparent_temperature,weather_code&timezone=auto`);
    const fc = await fcRes.json();
    const c = fc.current;

    const codeMap = {
      0: "céu limpo", 1: "poucas nuvens", 2: "poucas nuvens", 3: "tempo nublado",
      45: "neblina", 48: "neblina", 51: "garoa", 53: "garoa", 55: "garoa",
      61: "chuva", 63: "chuva", 65: "chuva forte", 80: "pancadas de chuva",
      81: "pancadas de chuva", 82: "pancadas de chuva", 95: "tempestade"
    };
    const desc = codeMap[c.weather_code] || "tempo estável";
    return {
      city: place.name,
      summary: `Em ${place.name} faz ${Math.round(c.temperature_2m)} graus, sensação de ${Math.round(c.apparent_temperature)}, com ${desc}.`
    };
  }

  async function syncHomeAssistant() {
    const base = settings.haUrl.trim().replace(/\/+$/, "");
    if (!base || !settings.haToken.trim()) {
      els.haStatus.textContent = "Configure URL e Token.";
      return;
    }
    els.haStatus.textContent = "Conectando...";
    try {
      const res = await fetch(`${base}/api/states`, {
        headers: { Authorization: `Bearer ${settings.haToken.trim()}` }
      });
      if (!res.ok) throw new Error(`HTTP ${res.status}`);
      const items = await res.json();
      const allowed = new Set(["light", "switch", "fan", "climate", "scene", "script", "cover", "media_player"]);
      haDevices = items
        .filter(i => allowed.has((i.entity_id || "").split(".")[0]))
        .map(i => ({
          id: i.entity_id,
          domain: i.entity_id.split(".")[0],
          name: i.attributes?.friendly_name || i.entity_id,
          state: i.state
        }));
      els.haStatus.textContent = `${haDevices.length} dispositivos sincronizados.`;
    } catch (err) {
      els.haStatus.textContent = `Erro: ${err.message}`;
    }
  }

  async function callHomeAssistant(domain, service, entityId) {
    const base = settings.haUrl.trim().replace(/\/+$/, "");
    if (!base || !settings.haToken.trim()) return "Home Assistant não configurado.";
    try {
      const res = await fetch(`${base}/api/services/${domain}/${service}`, {
        method: "POST",
        headers: {
          Authorization: `Bearer ${settings.haToken.trim()}`,
          "Content-Type": "application/json"
        },
        body: JSON.stringify(entityId ? { entity_id: entityId } : {})
      });
      if (!res.ok) return `Erro HTTP ${res.status}.`;
      return `${entityId} atualizado`;
    } catch (err) {
      return `Erro HA: ${err.message}`;
    }
  }

  // MARK: - AI Brain (Audio Multimodal + Text)

  function buildSystemPrompt() {
    const nowStr = new Date().toLocaleString("pt-BR", { dateStyle: "full", timeStyle: "short" });
    const haList = haDevices.length
      ? haDevices.slice(0, 40).map(d => `- ${d.id} (${d.name}): ${d.state}`).join("\n")
      : "Nenhum dispositivo Home Assistant.";
    const hookList = settings.webhooks.length
      ? settings.webhooks.map(h => `- ${h.name}`).join("\n")
      : "Nenhum webhook.";

    return `Você é Aura, uma assistente inteligente minimalista conectada à JBL Go 2, falando em português do Brasil.
Suas respostas serão faladas em voz alta com voz humana: seja natural, simpática e curta (1 a 2 frases, sem markdown).
Data e hora atual: ${nowStr}. Cidade padrão: ${settings.city}.

Dispositivos Home Assistant:
${haList}

Webhooks locais:
${hookList}

SEMPRE responda em JSON válido com este formato:
{
  "transcript": "o que o usuário disse (se veio áudio)",
  "reply": "texto curto e natural para falar",
  "action": "none" | "set_timer" | "cancel_timers" | "get_weather" | "home_assistant" | "run_shortcut" | "trigger_webhook",
  "params": {}
}`;
  }

  async function callGemini({ text = null, audioBase64 = null, audioMime = "audio/mp4" }) {
    const apiKey = settings.apiKey.trim();
    const model = settings.model.trim() || "gemini-2.5-flash";
    const systemPrompt = buildSystemPrompt();

    const contents = history.slice(-6).map(h => ({
      role: h.role === "assistant" ? "model" : "user",
      parts: [{ text: h.text }]
    }));

    const userParts = [];
    if (audioBase64) {
      // Remove parâmetros extras como ";codecs=opus" que alguns endpoints rejeitam
      const cleanMime = audioMime.split(";")[0] || "audio/mp4";
      userParts.push({ inline_data: { mime_type: cleanMime, data: audioBase64 } });
      userParts.push({ text: "Ouça o áudio do usuário em português do Brasil, transcreva em 'transcript' e responda no JSON especificado." });
    } else {
      userParts.push({ text });
    }
    contents.push({ role: "user", parts: userParts });

    const res = await fetch(`https://generativelanguage.googleapis.com/v1beta/models/${model}:generateContent?key=${encodeURIComponent(apiKey)}`, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({
        system_instruction: { parts: [{ text: systemPrompt }] },
        contents,
        generationConfig: { temperature: 0.4, responseMimeType: "application/json" }
      })
    });
    if (!res.ok) throw new Error(`Gemini HTTP ${res.status}`);
    const data = await res.json();
    return data.candidates?.[0]?.content?.parts?.[0]?.text || "{}";
  }

  async function callOpenAIText(userText) {
    const model = settings.model.trim() || "gpt-4o-mini";
    const messages = [
      { role: "system", content: buildSystemPrompt() },
      ...history.slice(-6).map(h => ({ role: h.role, content: h.text })),
      { role: "user", content: userText }
    ];
    const res = await fetch("https://api.openai.com/v1/chat/completions", {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        Authorization: `Bearer ${settings.apiKey.trim()}`
      },
      body: JSON.stringify({
        model,
        messages,
        temperature: 0.4,
        response_format: { type: "json_object" }
      })
    });
    if (!res.ok) throw new Error(`OpenAI HTTP ${res.status}`);
    const data = await res.json();
    return data.choices?.[0]?.message?.content || "{}";
  }

  async function transcribeOpenAIAudio(blob, mime) {
    const form = new FormData();
    const ext = mime.includes("webm") ? "webm" : "m4a";
    form.append("file", blob, `voice.${ext}`);
    form.append("model", "whisper-1");
    form.append("language", "pt");
    const res = await fetch("https://api.openai.com/v1/audio/transcriptions", {
      method: "POST",
      headers: { Authorization: `Bearer ${settings.apiKey.trim()}` },
      body: form
    });
    if (!res.ok) throw new Error(`Whisper HTTP ${res.status}`);
    const data = await res.json();
    return (data.text || "").trim();
  }

  async function interpretAndRun(rawText) {
    const clean = rawText.replace(/```json|```/g, "").trim();
    let parsed;
    try {
      parsed = JSON.parse(clean);
    } catch {
      return { transcript: "", reply: clean, tool: "" };
    }

    const transcript = parsed.transcript || "";
    const reply = parsed.reply || "Pronto.";
    const action = parsed.action || "none";
    const p = parsed.params || {};

    if (action === "set_timer") {
      const secs = Number(p.seconds) || 60;
      addTimer(secs, p.label || "timer");
      return { transcript, reply, tool: "" };
    }
    if (action === "cancel_timers") {
      cancelAllTimers();
      return { transcript, reply, tool: "" };
    }
    if (action === "get_weather") {
      try {
        const w = await fetchWeather(p.city || settings.city);
        return { transcript, reply: w.summary, tool: w.city };
      } catch {
        return { transcript, reply: "Não consegui consultar o clima agora.", tool: "" };
      }
    }
    if (action === "home_assistant") {
      const info = await callHomeAssistant(p.domain || "homeassistant", p.service || "toggle", p.entity_id || "");
      return { transcript, reply, tool: info };
    }
    if (action === "run_shortcut" && p.name) {
      window.location.href = `shortcuts://run-shortcut?name=${encodeURIComponent(p.name)}`;
      return { transcript, reply, tool: p.name };
    }
    if (action === "trigger_webhook" && p.name) {
      const hook = settings.webhooks.find(h => normalize(h.name).includes(normalize(p.name)));
      if (!hook) return { transcript, reply: `Webhook ${p.name} não encontrado.`, tool: "" };
      try {
        await fetch(hook.url, { method: "POST", mode: "no-cors" });
        return { transcript, reply, tool: hook.name };
      } catch {
        return { transcript, reply: `Falha ao acionar ${hook.name}.`, tool: "" };
      }
    }
    return { transcript, reply, tool: "" };
  }

  async function processRecordedAudio(blob, mime) {
    playChime("accepted");
    setState("thinking", "entendendo...", "");

    try {
      let raw;
      if (settings.provider === "openai") {
        const spokenText = await transcribeOpenAIAudio(blob, mime);
        if (!spokenText) {
          setState("standby", "toque para falar", "não entendi o áudio");
          return;
        }
        els.whisperMain.textContent = `“${spokenText}”`;
        raw = await callOpenAIText(spokenText);
      } else {
        const base64 = await blobToBase64(blob);
        raw = await callGemini({ audioBase64: base64, audioMime: mime });
      }

      const result = await interpretAndRun(raw);
      if (result.transcript) {
        history.push({ role: "user", text: result.transcript }, { role: "assistant", text: result.reply });
        if (history.length > 12) history = history.slice(-12);
      }
      await speakNatural(result.reply, result.tool);
    } catch (err) {
      playChime("error");
      setState("standby", "erro ao processar voz", err.message);
    }
  }

  async function handleTextCommand(text) {
    playChime("accepted");
    setState("thinking", "pensando...", "");

    if (!settings.apiKey.trim()) {
      await speakNatural("Adicione sua chave do Gemini nos ajustes para conversar comigo.", "toque em •••");
      return;
    }

    try {
      const raw = settings.provider === "openai"
        ? await callOpenAIText(text)
        : await callGemini({ text });
      const result = await interpretAndRun(raw);
      history.push({ role: "user", text }, { role: "assistant", text: result.reply });
      if (history.length > 12) history = history.slice(-12);
      await speakNatural(result.reply, result.tool);
    } catch (err) {
      playChime("error");
      setState("standby", "erro ao consultar IA", err.message);
    }
  }

  // MARK: - Settings Modal

  function renderWebhooksSettings() {
    els.webhooksList.innerHTML = "";
    settings.webhooks.forEach((h, idx) => {
      const row = document.createElement("div");
      row.className = "webhook-item";
      row.innerHTML = `<div><strong></strong><div style="color:var(--muted)"></div></div><button type="button">Excluir</button>`;
      row.querySelector("strong").textContent = h.name;
      row.querySelector("div div").textContent = h.url;
      row.querySelector("button").onclick = () => {
        settings.webhooks.splice(idx, 1);
        saveSettings();
        renderWebhooksSettings();
      };
      els.webhooksList.appendChild(row);
    });
  }

  function openSettings() {
    els.setProvider.value = settings.provider;
    els.setModel.value = settings.model;
    if (els.setVoice) els.setVoice.value = settings.voice || "Aoede";
    els.setApiKey.value = settings.apiKey;
    els.setWakeWords.value = settings.wakeWordsRaw;
    els.setCity.value = settings.city;
    els.setContinuous.checked = settings.continuous;
    els.setWakeLock.checked = settings.wakeLock;
    els.setHaUrl.value = settings.haUrl;
    els.setHaToken.value = settings.haToken;
    els.aiTestStatus.textContent = "";
    renderWebhooksSettings();
    els.settingsModal.classList.add("open");
  }

  function closeSettings() {
    settings.provider = els.setProvider.value;
    settings.model = els.setModel.value.trim() || (settings.provider === "gemini" ? "gemini-2.5-flash" : "gpt-4o-mini");
    if (els.setVoice) settings.voice = els.setVoice.value;
    settings.apiKey = els.setApiKey.value.trim();
    settings.wakeWordsRaw = els.setWakeWords.value.trim() || defaultSettings.wakeWordsRaw;
    settings.city = els.setCity.value.trim() || "São Paulo";
    settings.continuous = els.setContinuous.checked;
    settings.wakeLock = els.setWakeLock.checked;
    settings.haUrl = els.setHaUrl.value.trim();
    settings.haToken = els.setHaToken.value.trim();
    saveSettings();
    els.settingsModal.classList.remove("open");
    updateWakeLock();
  }

  els.setProvider.addEventListener("change", () => {
    els.setModel.value = els.setProvider.value === "gemini" ? "gemini-2.5-flash" : "gpt-4o-mini";
  });

  els.openSettingsBtn.onclick = openSettings;
  els.closeSettingsBtn.onclick = closeSettings;

  els.testAiBtn.onclick = async () => {
    closeSettings();
    openSettings();
    if (!settings.apiKey) {
      els.aiTestStatus.textContent = "Cole sua chave do Google AI Studio primeiro.";
      return;
    }
    els.aiTestStatus.textContent = "Testando...";
    try {
      const raw = settings.provider === "openai"
        ? await callOpenAIText("Diga apenas: Aura conectada com sucesso!")
        : await callGemini({ text: "Diga apenas: Aura conectada com sucesso!" });
      const res = await interpretAndRun(raw);
      els.aiTestStatus.textContent = `✓ ${res.reply}`;
      els.aiTestStatus.style.color = "var(--green)";
    } catch (err) {
      els.aiTestStatus.textContent = `✕ ${err.message}`;
      els.aiTestStatus.style.color = "var(--red)";
    }
  };

  els.testAudioBtn.onclick = () => {
    unlockIOSAudioSync();
    settings.provider = els.setProvider.value;
    if (els.setVoice) settings.voice = els.setVoice.value;
    settings.apiKey = els.setApiKey.value.trim();
    saveSettings();
    els.settingsModal.classList.remove("open");
    speakNatural("Olá! Eu sou a Aura. Agora minha voz está natural e pronta para conversar na sua JBL.");
  };

  els.syncHaBtn.onclick = () => {
    settings.haUrl = els.setHaUrl.value.trim();
    settings.haToken = els.setHaToken.value.trim();
    saveSettings();
    syncHomeAssistant();
  };

  els.addHookBtn.onclick = () => {
    const name = els.newHookName.value.trim();
    const url = els.newHookUrl.value.trim();
    if (!name || !url) return;
    settings.webhooks.push({ name, url });
    saveSettings();
    els.newHookName.value = "";
    els.newHookUrl.value = "";
    renderWebhooksSettings();
  };

  // MARK: - Orb Tap & Keyboard Drawer

  els.voiceOrb.onclick = () => {
    unlockIOSAudioSync();
    updateWakeLock();
    els.textForm.classList.remove("open");

    if (state === "listening") {
      // Toque novamente para enviar imediatamente
      stopVoiceRecording();
    } else if (state === "speaking") {
      stopPlayback();
      setState("standby", "toque para falar", "");
    } else if (state === "standby") {
      startVoiceRecording();
    }
  };

  els.toggleKeyboardBtn.onclick = () => {
    const open = els.textForm.classList.toggle("open");
    if (open) els.textInput.focus();
  };

  els.textForm.onsubmit = (e) => {
    e.preventDefault();
    const val = els.textInput.value.trim();
    if (!val) return;
    els.textInput.value = "";
    els.textForm.classList.remove("open");
    unlockIOSAudioSync();
    stopPlayback();
    handleTextCommand(val);
  };

  if ("speechSynthesis" in window) {
    window.speechSynthesis.getVoices();
  }

  if ("serviceWorker" in navigator) {
    navigator.serviceWorker.register("./sw.js").catch(() => {});
  }
})();
