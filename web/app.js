(() => {
  const STORAGE_KEY = "jbl_smart_hub_pwa_v1";
  const LIVE_ENDPOINT = "wss://generativelanguage.googleapis.com/ws/google.ai.generativelanguage.v1beta.GenerativeService.BidiGenerateContent";
  const FALLBACK_MODELS = [
    "gemini-2.5-flash-native-audio-preview-12-2025",
    "gemini-live-1",
    "gemini-3.1-flash-live-preview"
  ];

  const defaultSettings = {
    liveModel: "gemini-2.5-flash-native-audio-preview-12-2025",
    voice: "Aoede",
    apiKey: "",
    city: "São Paulo",
    wakeLock: true,
    haUrl: "",
    haToken: "",
    webhooks: []
  };

  let settings = loadSettings();
  let state = "standby"; // standby | wake (connecting) | listening | thinking | speaking
  let ws = null;
  let setupComplete = false;
  let activeModelIndex = 0;

  // Web Audio streaming (16 kHz in -> 24 kHz out)
  let audioCtx = null;
  let micStream = null;
  let micSource = null;
  let micProcessor = null;
  let nextPlayTime = 0;
  let scheduledSources = [];
  let speakingEndTimer = null;
  let wakeLockSentinel = null;

  let activeTimers = [];
  let haDevices = [];

  const els = {
    voiceOrb: document.getElementById("voiceOrb"),
    whisperMain: document.getElementById("whisperMain"),
    whisperSub: document.getElementById("whisperSub"),
    statusPills: document.getElementById("statusPills"),
    micToggleBtn: document.getElementById("micToggleBtn"),
    closeSessionBtn: document.getElementById("closeSessionBtn"),
    toggleKeyboardBtn: document.getElementById("toggleKeyboardBtn"),
    textForm: document.getElementById("textForm"),
    textInput: document.getElementById("textInput"),
    openSettingsBtn: document.getElementById("openSettingsBtn"),
    closeSettingsBtn: document.getElementById("closeSettingsBtn"),
    settingsModal: document.getElementById("settingsModal"),
    setApiKey: document.getElementById("setApiKey"),
    setLiveModel: document.getElementById("setLiveModel"),
    setVoice: document.getElementById("setVoice"),
    testAudioBtn: document.getElementById("testAudioBtn"),
    aiTestStatus: document.getElementById("aiTestStatus"),
    setUserName: document.getElementById("setUserName"),
    setCity: document.getElementById("setCity"),
    setWakeLock: document.getElementById("setWakeLock"),
    memorySummary: document.getElementById("memorySummary"),
    clearMemoryBtn: document.getElementById("clearMemoryBtn"),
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

  function ensureAudioContext() {
    if (!audioCtx) {
      const Ctx = window.AudioContext || window.webkitAudioContext;
      if (Ctx) audioCtx = new Ctx();
    }
    if (audioCtx && audioCtx.state === "suspended") {
      audioCtx.resume().catch(() => {});
    }
    return audioCtx;
  }

  function playChime(type) {
    const ctx = ensureAudioContext();
    if (!ctx) return;
    const seqs = {
      connect: [[523.25, 0.08], [783.99, 0.14]],
      disconnect: [[659.25, 0.08], [440.0, 0.12]],
      error: [[329.63, 0.10], [246.94, 0.14]],
      alarm: [
        [880.0, 0.14], [0, 0.07],
        [880.0, 0.14], [0, 0.07],
        [1174.66, 0.25], [0, 0.15],
        [880.0, 0.14], [0, 0.07],
        [1174.66, 0.30]
      ]
    };
    const notes = seqs[type] || seqs.connect;
    let t = ctx.currentTime + 0.02;
    for (const [freq, dur] of notes) {
      if (freq > 0) {
        const osc = ctx.createOscillator();
        const g = ctx.createGain();
        osc.type = "sine";
        osc.frequency.setValueAtTime(freq, t);
        g.gain.setValueAtTime(0.0001, t);
        g.gain.exponentialRampToValueAtTime(type === "alarm" ? 0.36 : 0.16, t + 0.02);
        g.gain.exponentialRampToValueAtTime(0.0001, t + dur);
        osc.connect(g);
        g.connect(ctx.destination);
        osc.start(t);
        osc.stop(t + dur + 0.01);
      }
      t += dur;
    }
  }

  // MARK: - Wake Lock

  async function updateWakeLock() {
    try {
      const shouldKeep = settings.wakeLock && (state !== "standby" || Boolean(window.AuraAmbientEngine.getState()));
      if (shouldKeep && "wakeLock" in navigator) {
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

  // MARK: - UI State & Footer Pills

  function setState(newState, mainText, subText) {
    state = newState;
    els.voiceOrb.dataset.state = newState;
    if (els.micToggleBtn) {
      els.micToggleBtn.classList.toggle("active", newState !== "standby");
    }
    if (newState === "standby") {
      els.voiceOrb.style.setProperty("--level", "0");
    }
    if (mainText !== undefined) els.whisperMain.textContent = mainText;
    if (subText !== undefined) els.whisperSub.textContent = subText;
    updateWakeLock();
  }

  function formatRemaining(ms) {
    const total = Math.max(0, Math.ceil(ms / 1000));
    const h = Math.floor(total / 3600);
    const m = Math.floor((total % 3600) / 60);
    const s = total % 60;
    const pad = n => String(n).padStart(2, "0");
    return h > 0 ? `${pad(h)}:${pad(m)}:${pad(s)}` : `${pad(m)}:${pad(s)}`;
  }

  function renderPills() {
    els.statusPills.innerHTML = "";

    const ambient = window.AuraAmbientEngine.getState();
    if (ambient) {
      const chip = document.createElement("div");
      chip.className = "timer-chip";
      const timePart = ambient.endAt ? ` · ${formatRemaining(ambient.endAt - Date.now())}` : "";
      chip.innerHTML = `<span></span><button aria-label="Parar som">×</button>`;
      chip.querySelector("span").textContent = `${ambient.label}${timePart}`;
      chip.querySelector("button").onclick = () => window.AuraAmbientEngine.stop(true);
      els.statusPills.appendChild(chip);
    }

    for (const t of activeTimers) {
      const chip = document.createElement("div");
      chip.className = "timer-chip";
      chip.innerHTML = `<span></span><button aria-label="Cancelar timer">×</button>`;
      chip.querySelector("span").textContent = `${formatRemaining(t.endAt - Date.now())} · ${t.label}`;
      chip.querySelector("button").onclick = () => {
        activeTimers = activeTimers.filter(x => x.id !== t.id);
        renderPills();
      };
      els.statusPills.appendChild(chip);
    }
  }

  window.AuraAmbientEngine.onChange(() => {
    renderPills();
    updateWakeLock();
  });

  setInterval(() => {
    if (!activeTimers.length && !window.AuraAmbientEngine.getState()) return;
    const now = Date.now();
    const expired = activeTimers.filter(t => t.endAt <= now);
    if (expired.length) {
      activeTimers = activeTimers.filter(t => t.endAt > now);
      for (const t of expired) {
        playChime("alarm");
        if (ws && ws.readyState === WebSocket.OPEN && setupComplete) {
          sendLiveText(`O timer "${t.label}" acabou de disparar. Avise o usuário de forma breve e simpática.`);
        } else {
          setState("standby", `timer "${t.label}" terminou`, "");
        }
      }
    }
    renderPills();
  }, 1000);

  // MARK: - PCM Audio Utilities (Downsample to 16 kHz Int16 & Play 24 kHz Int16)

  function downsampleTo16kInt16(float32Data, inputSampleRate) {
    if (inputSampleRate === 16000) {
      const out = new Int16Array(float32Data.length);
      for (let i = 0; i < float32Data.length; i++) {
        const s = Math.max(-1, Math.min(1, float32Data[i]));
        out[i] = s < 0 ? s * 0x8000 : s * 0x7FFF;
      }
      return out;
    }
    const ratio = inputSampleRate / 16000;
    const newLen = Math.floor(float32Data.length / ratio);
    const out = new Int16Array(newLen);
    for (let i = 0; i < newLen; i++) {
      const start = Math.floor(i * ratio);
      const end = Math.min(float32Data.length, Math.floor((i + 1) * ratio));
      let sum = 0;
      for (let j = start; j < end; j++) sum += float32Data[j];
      const avg = end > start ? sum / (end - start) : 0;
      const s = Math.max(-1, Math.min(1, avg));
      out[i] = s < 0 ? s * 0x8000 : s * 0x7FFF;
    }
    return out;
  }

  function arrayBufferToBase64(buffer) {
    const bytes = new Uint8Array(buffer);
    let binary = "";
    const chunk = 0x8000;
    for (let i = 0; i < bytes.length; i += chunk) {
      binary += String.fromCharCode.apply(null, bytes.subarray(i, i + chunk));
    }
    return btoa(binary);
  }

  function clearAudioPlaybackQueue() {
    for (const src of scheduledSources) {
      try { src.stop(); } catch {}
      try { src.disconnect(); } catch {}
    }
    scheduledSources = [];
    nextPlayTime = 0;
    clearTimeout(speakingEndTimer);
    speakingEndTimer = null;
    window.AuraAmbientEngine.setDucked(false);
  }

  function playPCM24kBase64(base64) {
    const ctx = ensureAudioContext();
    if (!ctx) return;

    const bin = atob(base64);
    const len = bin.length;
    const sampleCount = len / 2;
    const audioBuffer = ctx.createBuffer(1, sampleCount, 24000);
    const channel = audioBuffer.getChannelData(0);

    let sumSq = 0;
    for (let i = 0; i < sampleCount; i++) {
      const lo = bin.charCodeAt(i * 2);
      const hi = bin.charCodeAt(i * 2 + 1);
      let val = (hi << 8) | lo;
      if (val >= 0x8000) val -= 0x10000;
      const f = val / 32768;
      channel[i] = f;
      sumSq += f * f;
    }

    const rms = Math.sqrt(sumSq / Math.max(1, sampleCount));
    els.voiceOrb.style.setProperty("--level", Math.min(1, rms * 5.5).toFixed(3));

    const src = ctx.createBufferSource();
    src.buffer = audioBuffer;
    src.connect(ctx.destination);

    const now = ctx.currentTime;
    if (nextPlayTime < now + 0.03) {
      nextPlayTime = now + 0.04;
    }
    src.start(nextPlayTime);
    nextPlayTime += audioBuffer.duration;
    scheduledSources.push(src);

    window.AuraAmbientEngine.setDucked(true);
    if (state !== "speaking") {
      setState("speaking");
    }

    src.onended = () => {
      scheduledSources = scheduledSources.filter(s => s !== src);
      if (scheduledSources.length === 0) {
        clearTimeout(speakingEndTimer);
        speakingEndTimer = setTimeout(() => {
          if (scheduledSources.length === 0 && ws && ws.readyState === WebSocket.OPEN) {
            window.AuraAmbientEngine.setDucked(false);
            setState("listening", "ouvindo...", "toque para encerrar");
          }
        }, 260);
      }
    };
  }

  // MARK: - System Prompt & Tool Declarations (Complete Schemas!)

  function buildSystemInstruction() {
    const nowStr = new Date().toLocaleString("pt-BR", { dateStyle: "full", timeStyle: "short" });
    const memory = window.AuraMemory.formatForPrompt();
    const haList = haDevices.length
      ? haDevices.slice(0, 30).map(d => `- ${d.id} (${d.name}): ${d.state}`).join("\n")
      : "";

    return `Você é a May (se pronuncia "Mei", homenagem carinhosa à gatinha do usuário), uma assistente inteligente minimalista e acolhedora rodando na caixinha JBL Go 2 do usuário.
Fale sempre em português do Brasil de forma natural, humana, descontraída e objetiva (respostas curtas e gostosas de ouvir, sem listas longas).
Data e hora atual: ${nowStr}. Cidade padrão: ${settings.city}.

${memory}
${haList ? `\nDispositivos Home Assistant:\n${haList}` : ""}

Instruções especiais:
- Quando o usuário disser "bom dia" ou pedir o briefing matinal: consulte o clima usando get_weather e use a busca do Google para trazer 2 ou 3 notícias importantes do dia em um resumo leve e rápido.
- Quando o usuário pedir som ambiente (chuva, lareira, ruído branco, oceano, relaxante), com ou sem tempo para desligar, chame play_ambient_sound.
- Quando o usuário pedir para tocar algo no Spotify, chame open_spotify.
- Quando o usuário revelar o nome, preferências ou pedir para você lembrar algo, chame remember_fact.
- Quando o usuário se despedir ("tchau May", "tchau Mei", "pode desligar", "encerrar"), despeça-se brevemente e chame end_session.`;
  }

  function buildToolsConfig() {
    const declarations = [
      {
        name: "set_timer",
        description: "Inicia um timer ou alarme regressivo em segundos.",
        parameters: {
          type: "OBJECT",
          properties: {
            seconds: { type: "INTEGER", description: "Duração do timer em segundos." },
            label: { type: "STRING", description: "Nome curto do timer (ex: café, macarrão)." }
          },
          required: ["seconds", "label"]
        }
      },
      {
        name: "cancel_timers",
        description: "Cancela todos os timers ativos.",
        parameters: {
          type: "OBJECT",
          properties: {
            confirm: { type: "BOOLEAN", description: "Sempre true para confirmar o cancelamento." }
          },
          required: ["confirm"]
        }
      },
      {
        name: "get_weather",
        description: "Consulta a temperatura e condição climática atual de uma cidade.",
        parameters: {
          type: "OBJECT",
          properties: {
            city: { type: "STRING", description: "Nome da cidade (use a cidade padrão se não informada)." }
          },
          required: ["city"]
        }
      },
      {
        name: "play_ambient_sound",
        description: "Toca um som ambiente relaxante em loop na JBL Go 2, opcionalmente com sleep timer.",
        parameters: {
          type: "OBJECT",
          properties: {
            sound: { type: "STRING", description: "Tipo de som: chuva, lareira, ruido_branco, oceano ou relaxante." },
            duration_minutes: { type: "INTEGER", description: "Minutos até desligar automaticamente (0 para tocar sem limite)." }
          },
          required: ["sound", "duration_minutes"]
        }
      },
      {
        name: "stop_ambient_sound",
        description: "Para o som ambiente que está tocando.",
        parameters: {
          type: "OBJECT",
          properties: {
            confirm: { type: "BOOLEAN", description: "Sempre true." }
          },
          required: ["confirm"]
        }
      },
      {
        name: "open_spotify",
        description: "Abre o Spotify no iPhone buscando uma música, artista ou playlist.",
        parameters: {
          type: "OBJECT",
          properties: {
            query: { type: "STRING", description: "Nome da música, artista ou playlist para buscar no Spotify." }
          },
          required: ["query"]
        }
      },
      {
        name: "run_apple_shortcut",
        description: "Executa um Atalho da Apple (Shortcuts) no iPhone pelo nome.",
        parameters: {
          type: "OBJECT",
          properties: {
            name: { type: "STRING", description: "Nome exato do Atalho no app Atalhos do iPhone." }
          },
          required: ["name"]
        }
      },
      {
        name: "remember_fact",
        description: "Salva uma informação pessoal ou preferência do usuário na memória permanente local.",
        parameters: {
          type: "OBJECT",
          properties: {
            fact: { type: "STRING", description: "Fato curto para lembrar (ex: Gosta de jazz, Nome é Carlos)." }
          },
          required: ["fact"]
        }
      },
      {
        name: "forget_fact",
        description: "Remove uma informação da memória local do usuário.",
        parameters: {
          type: "OBJECT",
          properties: {
            query: { type: "STRING", description: "Palavra-chave do fato a remover." }
          },
          required: ["query"]
        }
      },
      {
        name: "end_session",
        description: "Encerra a sessão de conversa em tempo real quando o usuário se despedir.",
        parameters: {
          type: "OBJECT",
          properties: {
            confirm: { type: "BOOLEAN", description: "Sempre true." }
          },
          required: ["confirm"]
        }
      }
    ];

    if (settings.haUrl && settings.haToken) {
      declarations.push({
        name: "home_assistant_control",
        description: "Controla um dispositivo no Home Assistant (luzes, tomadas, ventiladores, cenas).",
        parameters: {
          type: "OBJECT",
          properties: {
            domain: { type: "STRING", description: "Domínio (light, switch, scene, etc)." },
            service: { type: "STRING", description: "Serviço (turn_on, turn_off, toggle)." },
            entity_id: { type: "STRING", description: "ID da entidade no Home Assistant." }
          },
          required: ["domain", "service", "entity_id"]
        }
      });
    }

    if (settings.webhooks.length > 0) {
      declarations.push({
        name: "trigger_webhook",
        description: "Aciona um webhook HTTP local cadastrado nos ajustes.",
        parameters: {
          type: "OBJECT",
          properties: {
            name: { type: "STRING", description: "Nome do webhook cadastrado." }
          },
          required: ["name"]
        }
      });
    }

    return [
      { googleSearch: {} },
      { functionDeclarations: declarations }
    ];
  }

  // MARK: - Tool Execution

  async function fetchWeather(city) {
    const q = encodeURIComponent(city || settings.city || "São Paulo");
    const geoRes = await fetch(`https://geocoding-api.open-meteo.com/v1/search?name=${q}&count=1&language=pt&format=json`);
    const geo = await geoRes.json();
    const place = geo.results?.[0];
    if (!place) return "Cidade não encontrada.";

    const fcRes = await fetch(`https://api.open-meteo.com/v1/forecast?latitude=${place.latitude}&longitude=${place.longitude}&current=temperature_2m,apparent_temperature,weather_code&timezone=auto`);
    const fc = await fcRes.json();
    const c = fc.current;
    const codeMap = {
      0: "céu limpo", 1: "poucas nuvens", 2: "poucas nuvens", 3: "tempo nublado",
      45: "neblina", 51: "garoa", 61: "chuva", 63: "chuva", 65: "chuva forte",
      80: "pancadas de chuva", 95: "tempestade"
    };
    const desc = codeMap[c.weather_code] || "tempo estável";
    return `${place.name}: ${Math.round(c.temperature_2m)}°C, sensação de ${Math.round(c.apparent_temperature)}°C, ${desc}.`;
  }

  async function executeToolCall(call) {
    const args = call.args || {};
    switch (call.name) {
      case "set_timer": {
        const secs = Math.max(1, Number(args.seconds) || 60);
        const label = args.label || "timer";
        activeTimers.push({ id: Date.now() + Math.random(), label, endAt: Date.now() + secs * 1000 });
        renderPills();
        return `Timer "${label}" iniciado por ${secs} segundos.`;
      }
      case "cancel_timers": {
        const n = activeTimers.length;
        activeTimers = [];
        renderPills();
        return n > 0 ? `${n} timer(s) cancelado(s).` : "Não havia timers ativos.";
      }
      case "get_weather": {
        try {
          return await fetchWeather(args.city || settings.city);
        } catch {
          return "Não foi possível consultar o clima agora.";
        }
      }
      case "play_ambient_sound": {
        const sound = window.AuraAmbientEngine.play(args.sound || "chuva", Number(args.duration_minutes) || 0, ensureAudioContext());
        if (!sound) return "Não consegui iniciar o som ambiente.";
        return args.duration_minutes > 0
          ? `Tocando som de ${sound.label} por ${args.duration_minutes} minutos.`
          : `Tocando som de ${sound.label}.`;
      }
      case "stop_ambient_sound": {
        window.AuraAmbientEngine.stop(true);
        return "Som ambiente desligado.";
      }
      case "open_spotify": {
        const q = encodeURIComponent(args.query || "");
        window.location.href = `spotify:search:${q}`;
        return `Abrindo Spotify com a busca "${args.query}".`;
      }
      case "run_apple_shortcut": {
        const n = encodeURIComponent(args.name || "");
        window.location.href = `shortcuts://run-shortcut?name=${n}`;
        return `Executando Atalho "${args.name}".`;
      }
      case "remember_fact": {
        window.AuraMemory.remember(args.fact);
        return `Salvo na memória: ${args.fact}`;
      }
      case "forget_fact": {
        const removed = window.AuraMemory.forget(args.query);
        return removed > 0 ? "Informação removida da memória." : "Não encontrei isso na memória.";
      }
      case "end_session": {
        setTimeout(() => disconnectLiveSession(true), 2200);
        return "Sessão será encerrada após sua despedida.";
      }
      case "home_assistant_control": {
        const base = settings.haUrl.trim().replace(/\/+$/, "");
        try {
          const res = await fetch(`${base}/api/services/${args.domain}/${args.service}`, {
            method: "POST",
            headers: {
              Authorization: `Bearer ${settings.haToken.trim()}`,
              "Content-Type": "application/json"
            },
            body: JSON.stringify({ entity_id: args.entity_id })
          });
          return res.ok ? `Comando ${args.service} enviado para ${args.entity_id}.` : `Erro HTTP ${res.status}.`;
        } catch (err) {
          return `Erro Home Assistant: ${err.message}`;
        }
      }
      case "trigger_webhook": {
        const hook = settings.webhooks.find(h => h.name.toLowerCase().includes(String(args.name || "").toLowerCase()));
        if (!hook) return "Webhook não encontrado.";
        try {
          await fetch(hook.url, { method: "POST", mode: "no-cors" });
          return `Webhook "${hook.name}" acionado.`;
        } catch {
          return "Erro ao acionar webhook.";
        }
      }
      default:
        return "Ferramenta desconhecida.";
    }
  }

  // MARK: - Gemini Live WebSocket Lifecycle

  async function startLiveSession(modelOverride = null) {
    const apiKey = settings.apiKey.trim();
    if (!apiKey) {
      setState("standby", "adicione sua chave do Gemini em •••", "toque no canto superior direito");
      return;
    }

    const ctx = ensureAudioContext();
    setState("wake", "conectando...", "");

    // 1. Pede microfone primeiro (no fluxo do gesto do usuário)
    try {
      micStream = await navigator.mediaDevices.getUserMedia({
        audio: {
          echoCancellation: true,
          noiseSuppression: true,
          autoGainControl: true,
          channelCount: 1
        }
      });
    } catch {
      setState("standby", "microfone bloqueado no Safari", "libere em Ajustes > Safari > Microfone");
      return;
    }

    // 2. Abre WebSocket Gemini Live
    const modelName = modelOverride || settings.liveModel || FALLBACK_MODELS[0];
    setupComplete = false;
    let transcriptAccumulator = "";

    ws = new WebSocket(`${LIVE_ENDPOINT}?key=${encodeURIComponent(apiKey)}`);

    ws.onopen = () => {
      const setupMsg = {
        setup: {
          model: `models/${modelName}`,
          generationConfig: {
            responseModalities: ["AUDIO"],
            speechConfig: {
              voiceConfig: {
                prebuiltVoiceConfig: { voiceName: settings.voice || "Aoede" }
              }
            }
          },
          outputAudioTranscription: {},
          systemInstruction: {
            parts: [{ text: buildSystemInstruction() }]
          },
          tools: buildToolsConfig()
        }
      };
      ws.send(JSON.stringify(setupMsg));
    };

    ws.onmessage = async (event) => {
      let textData = event.data;
      if (textData instanceof Blob) {
        textData = await textData.text();
      }
      let msg;
      try {
        msg = JSON.parse(textData);
      } catch {
        return;
      }

      if (msg.setupComplete) {
        setupComplete = true;
        playChime("connect");
        startMicStreaming(ctx);
        setState("listening", "ouvindo...", "pode falar · toque para encerrar");
        return;
      }

      // Interrupção natural (barge-in): usuário falou enquanto Aura respondia
      if (msg.serverContent?.interrupted) {
        clearAudioPlaybackQueue();
        transcriptAccumulator = "";
        setState("listening", "ouvindo...", "pode falar");
        return;
      }

      // Transcrição do que a Aura está falando (sussurro discreto abaixo do orb)
      const outTrans = msg.serverContent?.outputTranscription?.text;
      if (outTrans) {
        transcriptAccumulator += outTrans;
        els.whisperMain.textContent = transcriptAccumulator.trim();
      }

      // Chunks de áudio 24 kHz PCM da Aura
      const parts = msg.serverContent?.modelTurn?.parts || [];
      for (const part of parts) {
        if (part.inlineData?.data && String(part.inlineData.mimeType || "").startsWith("audio/pcm")) {
          playPCM24kBase64(part.inlineData.data);
        }
      }

      if (msg.serverContent?.turnComplete) {
        transcriptAccumulator = "";
      }

      // Function Calling (ferramentas em tempo real)
      if (msg.toolCall?.functionCalls?.length) {
        const responses = [];
        for (const call of msg.toolCall.functionCalls) {
          els.whisperSub.textContent = call.name.replace(/_/g, " ");
          const result = await executeToolCall(call);
          responses.push({
            id: call.id,
            name: call.name,
            response: { result }
          });
        }
        if (ws && ws.readyState === WebSocket.OPEN) {
          ws.send(JSON.stringify({ toolResponse: { functionResponses: responses } }));
        }
      }
    };

    ws.onerror = () => {
      // onclose trata o feedback
    };

    ws.onclose = (ev) => {
      const wasSetup = setupComplete;
      cleanupLiveResources();

      // Se o modelo selecionado não estiver disponível (1008), tenta o próximo fallback automaticamente
      if (!wasSetup && ev.code === 1008 && activeModelIndex + 1 < FALLBACK_MODELS.length) {
        activeModelIndex += 1;
        const nextModel = FALLBACK_MODELS[activeModelIndex];
        setState("wake", "tentando modelo alternativo...", nextModel);
        startLiveSession(nextModel);
        return;
      }

      if (ev.code !== 1000 && ev.code !== 1005) {
        playChime("error");
        setState("standby", "toque para conversar", `conexão encerrada (${ev.code})`);
      } else {
        setState("standby", "toque para conversar", "");
      }
    };
  }

  function startMicStreaming(ctx) {
    if (!micStream || !ctx) return;
    micSource = ctx.createMediaStreamSource(micStream);
    // ScriptProcessorNode é suportado em 100% do Safari iOS sem precisar de Worklet externo
    micProcessor = ctx.createScriptProcessor(4096, 1, 1);

    micProcessor.onaudioprocess = (e) => {
      if (!ws || ws.readyState !== WebSocket.OPEN || !setupComplete) return;
      const input = e.inputBuffer.getChannelData(0);

      // Calcula RMS para animar o orb quando o usuário fala
      let sum = 0;
      for (let i = 0; i < input.length; i++) sum += input[i] * input[i];
      const rms = Math.sqrt(sum / input.length);
      if (state === "listening") {
        els.voiceOrb.style.setProperty("--level", Math.min(1, rms * 6.5).toFixed(3));
      }

      const pcm16 = downsampleTo16kInt16(input, ctx.sampleRate);
      const base64 = arrayBufferToBase64(pcm16.buffer);

      ws.send(JSON.stringify({
        realtimeInput: {
          audio: {
            mimeType: "audio/pcm;rate=16000",
            data: base64
          }
        }
      }));
    };

    // Conecta a um nó silencioso para manter o processamento ativo sem eco local
    const zeroGain = ctx.createGain();
    zeroGain.gain.value = 0;
    micSource.connect(micProcessor);
    micProcessor.connect(zeroGain);
    zeroGain.connect(ctx.destination);
  }

  function sendLiveText(text) {
    if (ws && ws.readyState === WebSocket.OPEN && setupComplete) {
      ws.send(JSON.stringify({
        realtimeInput: { text }
      }));
    }
  }

  function cleanupLiveResources() {
    setupComplete = false;
    clearAudioPlaybackQueue();
    if (micProcessor) {
      try { micProcessor.disconnect(); } catch {}
      micProcessor.onaudioprocess = null;
      micProcessor = null;
    }
    if (micSource) {
      try { micSource.disconnect(); } catch {}
      micSource = null;
    }
    if (micStream) {
      micStream.getTracks().forEach(t => t.stop());
      micStream = null;
    }
    ws = null;
  }

  function disconnectLiveSession(playByeChime = true) {
    if (playByeChime) playChime("disconnect");
    if (ws) {
      const socket = ws;
      ws = null;
      try { socket.close(1000, "user_end"); } catch {}
    }
    cleanupLiveResources();
    setState("standby", "toque para conversar", "");
  }

  // MARK: - Home Assistant Sync

  async function syncHomeAssistant() {
    const base = settings.haUrl.trim().replace(/\/+$/, "");
    if (!base || !settings.haToken.trim()) {
      els.haStatus.textContent = "Informe URL e Token.";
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
          name: i.attributes?.friendly_name || i.entity_id,
          state: i.state
        }));
      els.haStatus.textContent = `${haDevices.length} dispositivos sincronizados.`;
    } catch (err) {
      els.haStatus.textContent = `Erro: ${err.message}`;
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

  function renderMemorySummary() {
    const mem = window.AuraMemory.load();
    els.setUserName.value = mem.userName;
    els.memorySummary.textContent = mem.facts.length
      ? `${mem.facts.length} memória(s): ${mem.facts.slice(-3).join(" · ")}`
      : "Nenhuma memória salva ainda. Diga à Aura o que quer que ela lembre.";
  }

  function openSettings() {
    els.setApiKey.value = settings.apiKey;
    els.setLiveModel.value = settings.liveModel || defaultSettings.liveModel;
    els.setVoice.value = settings.voice || "Aoede";
    els.setCity.value = settings.city;
    els.setWakeLock.checked = settings.wakeLock;
    els.setHaUrl.value = settings.haUrl;
    els.setHaToken.value = settings.haToken;
    els.aiTestStatus.textContent = "";
    renderMemorySummary();
    renderWebhooksSettings();
    els.settingsModal.classList.add("open");
  }

  function closeSettings() {
    settings.apiKey = els.setApiKey.value.trim();
    settings.liveModel = els.setLiveModel.value;
    settings.voice = els.setVoice.value;
    settings.city = els.setCity.value.trim() || "São Paulo";
    settings.wakeLock = els.setWakeLock.checked;
    settings.haUrl = els.setHaUrl.value.trim();
    settings.haToken = els.setHaToken.value.trim();
    saveSettings();
    window.AuraMemory.setUserName(els.setUserName.value.trim());
    els.settingsModal.classList.remove("open");
    updateWakeLock();
  }

  els.openSettingsBtn.onclick = openSettings;
  els.closeSettingsBtn.onclick = closeSettings;

  els.testAudioBtn.onclick = () => {
    playChime("connect");
    els.aiTestStatus.textContent = "✓ Sinal sonoro enviado para a JBL Go 2!";
    els.aiTestStatus.style.color = "var(--green)";
  };

  els.clearMemoryBtn.onclick = () => {
    window.AuraMemory.clearAll();
    renderMemorySummary();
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

  // MARK: - Orb Tap & Optional Text Drawer

  function toggleLiveFromUser() {
    els.textForm.classList.remove("open");
    ensureAudioContext();
    activeModelIndex = 0;

    if (ws || state !== "standby") {
      disconnectLiveSession(true);
    } else {
      startLiveSession();
    }
  }

  els.voiceOrb.onclick = toggleLiveFromUser;
  if (els.micToggleBtn) els.micToggleBtn.onclick = toggleLiveFromUser;
  if (els.closeSessionBtn) {
    els.closeSessionBtn.onclick = () => {
      els.textForm.classList.remove("open");
      if (ws || state !== "standby") {
        disconnectLiveSession(true);
      }
      window.AuraAmbientEngine.stop(true);
    };
  }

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
    ensureAudioContext();

    if (ws && ws.readyState === WebSocket.OPEN && setupComplete) {
      els.whisperMain.textContent = `“${val}”`;
      sendLiveText(val);
    } else {
      // Inicia sessão Live e envia o texto assim que conectar
      startLiveSession().then(() => {
        const wait = setInterval(() => {
          if (setupComplete && ws && ws.readyState === WebSocket.OPEN) {
            clearInterval(wait);
            sendLiveText(val);
          } else if (!ws) {
            clearInterval(wait);
          }
        }, 200);
      });
    }
  };

  if ("serviceWorker" in navigator) {
    navigator.serviceWorker.register("./sw.js").catch(() => {});
  }
})();
