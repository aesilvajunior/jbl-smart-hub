(() => {
  const STORAGE_KEY = "jbl_smart_hub_pwa_v1";
  const isIOS = /iPad|iPhone|iPod/.test(navigator.userAgent) ||
    (navigator.platform === "MacIntel" && navigator.maxTouchPoints > 1);

  const defaultSettings = {
    provider: "gemini",
    model: "gemini-2.5-flash",
    apiKey: "",
    wakeWordsRaw: "aura, ei jbl, ok jbl, jarvis",
    city: "São Paulo",
    continuous: !isIOS,
    wakeLock: true,
    haUrl: "",
    haToken: "",
    webhooks: []
  };

  let settings = loadSettings();
  let hubRunning = false;
  let state = "standby"; // standby | wake | listening | thinking | speaking
  let recognition = null;
  let isCapturingCommand = false;
  let commandBuffer = "";
  let silenceTimer = null;
  let wakeLockSentinel = null;
  let audioCtx = null;
  let ttsUnlocked = false;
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
    openSettingsBtn: document.getElementById("openSettingsBtn"),
    closeSettingsBtn: document.getElementById("closeSettingsBtn"),
    settingsModal: document.getElementById("settingsModal"),
    setProvider: document.getElementById("setProvider"),
    setModel: document.getElementById("setModel"),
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

  function getWakeWords() {
    return settings.wakeWordsRaw
      .split(",")
      .map(s => normalize(s))
      .filter(Boolean);
  }

  function normalize(str) {
    return (str || "")
      .normalize("NFD")
      .replace(/[\u0300-\u036f]/g, "")
      .toLowerCase()
      .trim();
  }

  // MARK: - iOS Safari Audio & TTS Unlock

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
    if (!ttsUnlocked && "speechSynthesis" in window) {
      try {
        const u = new SpeechSynthesisUtterance(" ");
        u.lang = "pt-BR";
        u.volume = 0;
        u.rate = 10;
        window.speechSynthesis.speak(u);
        ttsUnlocked = true;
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
      if (hubRunning && settings.wakeLock && "wakeLock" in navigator) {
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
    if (document.visibilityState === "visible" && hubRunning) {
      updateWakeLock();
    }
  });

  // MARK: - Minimal UI State

  function setState(newState, mainText, subText = "") {
    state = newState;
    els.voiceOrb.dataset.state = newState;
    els.statusDot.classList.toggle("active", hubRunning || newState !== "standby");
    if (mainText !== undefined) els.whisperMain.textContent = mainText;
    if (subText !== undefined) els.whisperSub.textContent = subText;
  }

  // MARK: - Speech Recognition (iOS Safari Safe)

  const SpeechRecognition = window.SpeechRecognition || window.webkitSpeechRecognition;

  function stopRecognition(useStop = false) {
    clearTimeout(silenceTimer);
    silenceTimer = null;
    if (recognition) {
      const r = recognition;
      recognition = null;
      r.onend = null;
      r.onerror = null;
      r.onresult = null;
      try {
        if (useStop) r.stop();
        else r.abort();
      } catch {}
    }
  }

  function startRecognition(captureMode) {
    stopRecognition(false);

    if (!SpeechRecognition) {
      setState("standby", "voz indisponível neste navegador", "use o ícone de teclado abaixo");
      return;
    }

    isCapturingCommand = captureMode;
    commandBuffer = "";

    const rec = new SpeechRecognition();
    rec.lang = "pt-BR";
    rec.interimResults = true;
    rec.continuous = captureMode ? !isIOS : true;
    rec.maxAlternatives = 1;
    recognition = rec;

    if (captureMode) {
      setState("listening", "ouvindo...", "");
      scheduleSilenceFinish(6500);
    } else {
      const firstWake = getWakeWords()[0] || "aura";
      setState("wake", `diga “${firstWake}”`, "ou toque no orb");
    }

    rec.onresult = (event) => {
      let fullText = "";
      for (let i = 0; i < event.results.length; i++) {
        fullText += event.results[i][0].transcript + " ";
      }
      const cleaned = fullText.trim();
      if (!cleaned) return;

      if (!isCapturingCommand) {
        const norm = normalize(cleaned);
        for (const wake of getWakeWords()) {
          const idx = norm.indexOf(wake);
          if (idx !== -1) {
            playChime("wake");
            const remainder = norm.slice(idx + wake.length).trim();
            isCapturingCommand = true;
            commandBuffer = remainder;
            setState("listening", remainder ? `“${remainder}”` : "ouvindo...", "");
            scheduleSilenceFinish(remainder ? 2000 : 4500);
            return;
          }
        }
      } else {
        commandBuffer = cleaned;
        els.whisperMain.textContent = `“${cleaned}”`;
        const lastResult = event.results[event.results.length - 1];
        scheduleSilenceFinish(lastResult && lastResult.isFinal ? 700 : 1900);
      }
    };

    rec.onerror = (e) => {
      const errCode = e.error || "";
      if (errCode === "not-allowed" || errCode === "service-not-allowed") {
        hubRunning = false;
        stopRecognition(false);
        setState("standby", "microfone bloqueado no Safari", "ajuste em privacidade");
      } else if (errCode === "no-speech") {
        if (isCapturingCommand) {
          setState("standby", "toque para falar", "");
        }
      } else if (errCode && errCode !== "aborted") {
        setState("standby", "toque para falar", errCode);
      }
    };

    rec.onend = () => {
      if (recognition !== rec) return;
      if (isCapturingCommand && commandBuffer.trim()) {
        finishCommandCapture();
      } else if (isCapturingCommand) {
        isCapturingCommand = false;
        resumeIdle();
      } else if (hubRunning && settings.continuous && state !== "thinking" && state !== "speaking") {
        setTimeout(() => {
          if (hubRunning && state !== "thinking" && state !== "speaking") {
            startRecognition(false);
          }
        }, 500);
      } else if (!hubRunning) {
        setState("standby", "toque para falar", "");
      }
    };

    try {
      rec.start();
    } catch {
      setState("standby", "toque para falar", "");
    }
  }

  function scheduleSilenceFinish(ms) {
    clearTimeout(silenceTimer);
    silenceTimer = setTimeout(() => finishCommandCapture(), ms);
  }

  function finishCommandCapture() {
    if (!isCapturingCommand) return;
    const text = commandBuffer.trim();
    isCapturingCommand = false;
    stopRecognition(true);

    if (!text) {
      playChime("error");
      resumeIdle();
      return;
    }
    handleCommand(text);
  }

  function startCommandCapture() {
    unlockIOSAudioSync();
    window.speechSynthesis?.cancel();
    if (!hubRunning) {
      hubRunning = true;
      updateWakeLock();
      if (settings.haUrl && settings.haToken) syncHomeAssistant();
    }
    startRecognition(true);
  }

  function interruptAll() {
    window.speechSynthesis?.cancel();
    stopRecognition(false);
    resumeIdle();
  }

  function resumeIdle() {
    if (!hubRunning) {
      setState("standby", "toque para falar", "");
      return;
    }
    if (settings.continuous) {
      startRecognition(false);
    } else {
      stopRecognition(false);
      setState("standby", "toque para falar", "");
    }
  }

  // MARK: - Speech Synthesis (TTS)

  function speak(text, onDone) {
    const clean = (text || "").replace(/[*#`]/g, "").trim();
    if (!clean || !("speechSynthesis" in window)) {
      onDone?.();
      return;
    }

    stopRecognition(true);
    setState("speaking", clean, "");

    const delay = isIOS ? 350 : 50;
    setTimeout(() => {
      window.speechSynthesis.cancel();
      const utter = new SpeechSynthesisUtterance(clean);
      utter.lang = "pt-BR";
      utter.rate = 1.02;
      utter.volume = 1.0;

      const voices = window.speechSynthesis.getVoices();
      const ptVoice =
        voices.find(v => v.lang.toLowerCase().startsWith("pt-br") && /luciana|fernanda|google|enhanced/i.test(v.name)) ||
        voices.find(v => v.lang.toLowerCase().startsWith("pt"));
      if (ptVoice) utter.voice = ptVoice;

      let finished = false;
      const done = () => {
        if (finished) return;
        finished = true;
        onDone?.();
      };

      utter.onend = done;
      utter.onerror = done;
      window.speechSynthesis.speak(utter);

      setTimeout(done, Math.max(4500, clean.length * 120));
    }, delay);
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
      chip.innerHTML = `<span>${formatRemaining(t.endAt - Date.now())} · </span><button aria-label="Cancelar">×</button>`;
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
        const msg = `O timer ${t.label} terminou.`;
        setTimeout(() => speak(msg, resumeIdle), 1600);
      }
    }
    renderTimers();
  }, 1000);

  // MARK: - Weather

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
      summary: `Em ${place.name} faz ${Math.round(c.temperature_2m)} graus, sensação de ${Math.round(c.apparent_temperature)}, ${desc}.`
    };
  }

  // MARK: - Home Assistant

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

  // MARK: - Assistant Brain

  function extractSeconds(text) {
    const re = /(\d+)\s*(hora|horas|minuto|minutos|min|segundo|segundos|seg)/g;
    let total = 0;
    let m;
    while ((m = re.exec(text)) !== null) {
      const val = parseInt(m[1], 10);
      const unit = m[2];
      if (unit.startsWith("hora")) total += val * 3600;
      else if (unit.startsWith("min")) total += val * 60;
      else total += val;
    }
    return total > 0 ? total : null;
  }

  function formatSpokenDuration(secs) {
    if (secs >= 3600) {
      const h = Math.floor(secs / 3600);
      const m = Math.floor((secs % 3600) / 60);
      return m > 0 ? `${h} hora(s) e ${m} minuto(s)` : `${h} hora(s)`;
    }
    if (secs >= 60) {
      const m = Math.floor(secs / 60);
      const s = secs % 60;
      return s > 0 ? `${m} minuto(s) e ${s} segundo(s)` : `${m} minuto(s)`;
    }
    return `${secs} segundo(s)`;
  }

  async function tryLocalIntent(text) {
    const norm = normalize(text);

    if (norm.includes("que horas") || norm === "horas" || norm.includes("horario atual")) {
      const now = new Date().toLocaleTimeString("pt-BR", { hour: "2-digit", minute: "2-digit" });
      return { reply: `Agora são ${now}.`, tool: "" };
    }

    if (norm.includes("cancelar timer") || norm.includes("cancela o timer") || norm.includes("parar timer")) {
      const n = cancelAllTimers();
      return { reply: n > 0 ? `Cancelei ${n} timer.` : "Nenhum timer ativo.", tool: "" };
    }

    if (norm.includes("timer") || norm.includes("temporizador") || norm.includes("cronometro")) {
      const secs = extractSeconds(norm);
      if (secs) {
        addTimer(secs, "timer");
        return { reply: `Timer de ${formatSpokenDuration(secs)} iniciado.`, tool: "" };
      }
    }

    if (!settings.apiKey.trim() && (norm.includes("clima") || norm.includes("tempo") || norm.includes("temperatura"))) {
      try {
        const w = await fetchWeather(settings.city);
        return { reply: w.summary, tool: w.city };
      } catch {
        return { reply: "Não consegui consultar o clima agora.", tool: "" };
      }
    }

    return null;
  }

  function buildSystemPrompt() {
    const nowStr = new Date().toLocaleString("pt-BR", { dateStyle: "full", timeStyle: "short" });
    const haList = haDevices.length
      ? haDevices.slice(0, 40).map(d => `- ${d.id} (${d.name}): ${d.state}`).join("\n")
      : "Nenhum dispositivo Home Assistant.";
    const hookList = settings.webhooks.length
      ? settings.webhooks.map(h => `- ${h.name}`).join("\n")
      : "Nenhum webhook.";

    return `Você é Aura, uma assistente inteligente minimalista conectada à JBL Go 2, respondendo em português do Brasil.
Suas respostas serão faladas em voz alta: seja natural, calma e concisa (1 a 2 frases curtas, sem markdown).
Data e hora atual: ${nowStr}. Cidade padrão: ${settings.city}.

Dispositivos Home Assistant:
${haList}

Webhooks locais:
${hookList}

SEMPRE responda em JSON válido:
{
  "reply": "texto curto para falar",
  "action": "none" | "set_timer" | "cancel_timers" | "get_weather" | "home_assistant" | "run_shortcut" | "trigger_webhook",
  "params": {}
}`;
  }

  async function callAI(userText) {
    const systemPrompt = buildSystemPrompt();
    const apiKey = settings.apiKey.trim();

    if (settings.provider === "gemini") {
      const model = settings.model.trim() || "gemini-2.5-flash";
      const contents = history.slice(-6).map(h => ({
        role: h.role === "assistant" ? "model" : "user",
        parts: [{ text: h.text }]
      }));
      contents.push({ role: "user", parts: [{ text: userText }] });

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
    } else {
      const model = settings.model.trim() || "gpt-4o-mini";
      const messages = [
        { role: "system", content: systemPrompt },
        ...history.slice(-6).map(h => ({ role: h.role, content: h.text })),
        { role: "user", content: userText }
      ];
      const res = await fetch("https://api.openai.com/v1/chat/completions", {
        method: "POST",
        headers: {
          "Content-Type": "application/json",
          Authorization: `Bearer ${apiKey}`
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
  }

  async function interpretAndRun(rawText) {
    const clean = rawText.replace(/```json|```/g, "").trim();
    let parsed;
    try {
      parsed = JSON.parse(clean);
    } catch {
      return { reply: clean, tool: "" };
    }

    const reply = parsed.reply || "Pronto.";
    const action = parsed.action || "none";
    const p = parsed.params || {};

    if (action === "set_timer") {
      const secs = Number(p.seconds) || 60;
      addTimer(secs, p.label || "timer");
      return { reply, tool: "" };
    }
    if (action === "cancel_timers") {
      cancelAllTimers();
      return { reply, tool: "" };
    }
    if (action === "get_weather") {
      try {
        const w = await fetchWeather(p.city || settings.city);
        return { reply: w.summary, tool: w.city };
      } catch {
        return { reply: "Não consegui consultar o clima.", tool: "" };
      }
    }
    if (action === "home_assistant") {
      const info = await callHomeAssistant(p.domain || "homeassistant", p.service || "toggle", p.entity_id || "");
      return { reply, tool: info };
    }
    if (action === "run_shortcut" && p.name) {
      window.location.href = `shortcuts://run-shortcut?name=${encodeURIComponent(p.name)}`;
      return { reply, tool: p.name };
    }
    if (action === "trigger_webhook" && p.name) {
      const hook = settings.webhooks.find(h => normalize(h.name).includes(normalize(p.name)));
      if (!hook) return { reply: `Webhook ${p.name} não encontrado.`, tool: "" };
      try {
        await fetch(hook.url, { method: "POST", mode: "no-cors" });
        return { reply, tool: hook.name };
      } catch {
        return { reply: `Falha ao acionar ${hook.name}.`, tool: "" };
      }
    }
    return { reply, tool: "" };
  }

  async function handleCommand(text) {
    playChime("accepted");
    setState("thinking", "pensando...", "");

    let result = await tryLocalIntent(text);
    if (!result) {
      if (!settings.apiKey.trim()) {
        result = {
          reply: "Adicione sua chave do Gemini nos ajustes para conversar comigo.",
          tool: "toque em ••• no topo"
        };
      } else {
        try {
          const raw = await callAI(text);
          result = await interpretAndRun(raw);
          history.push({ role: "user", text }, { role: "assistant", text: result.reply });
          if (history.length > 12) history = history.slice(-12);
        } catch (err) {
          result = {
            reply: "Não consegui falar com a inteligência artificial agora.",
            tool: err.message
          };
        }
      }
    }

    if (result.tool) els.whisperSub.textContent = result.tool;
    speak(result.reply, resumeIdle);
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
    if (hubRunning) resumeIdle();
  }

  els.setProvider.addEventListener("change", () => {
    els.setModel.value = els.setProvider.value === "gemini" ? "gemini-2.5-flash" : "gpt-4o-mini";
  });

  els.openSettingsBtn.onclick = openSettings;
  els.closeSettingsBtn.onclick = closeSettings;

  els.testAiBtn.onclick = async () => {
    settings.provider = els.setProvider.value;
    settings.model = els.setModel.value.trim() || (settings.provider === "gemini" ? "gemini-2.5-flash" : "gpt-4o-mini");
    settings.apiKey = els.setApiKey.value.trim();
    saveSettings();

    if (!settings.apiKey) {
      els.aiTestStatus.textContent = "Cole sua chave do Google AI Studio primeiro.";
      return;
    }

    els.aiTestStatus.textContent = "Testando...";
    try {
      const raw = await callAI("Diga apenas: Aura conectada com sucesso!");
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
    playChime("wake");
    els.settingsModal.classList.remove("open");
    speak("Olá, eu sou a Aura. Sua JBL está pronta.", resumeIdle);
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

  // MARK: - Orb & Optional Keyboard Drawer

  els.voiceOrb.onclick = () => {
    els.textForm.classList.remove("open");
    if (state === "listening" || state === "speaking") {
      interruptAll();
    } else {
      startCommandCapture();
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
    stopRecognition(false);
    window.speechSynthesis?.cancel();
    handleCommand(val);
  };

  if ("speechSynthesis" in window) {
    window.speechSynthesis.getVoices();
  }

  if ("serviceWorker" in navigator) {
    navigator.serviceWorker.register("./sw.js").catch(() => {});
  }
})();
