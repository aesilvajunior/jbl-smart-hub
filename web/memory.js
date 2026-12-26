// Local Personal Memory Store for Aura (persisted only on this device)
window.AuraMemory = (() => {
  const KEY = "aura_personal_memory_v1";

  function load() {
    try {
      const raw = localStorage.getItem(KEY);
      if (raw) {
        const parsed = JSON.parse(raw);
        return {
          userName: parsed.userName || "",
          facts: Array.isArray(parsed.facts) ? parsed.facts : []
        };
      }
    } catch {}
    return { userName: "", facts: [] };
  }

  function save(data) {
    localStorage.setItem(KEY, JSON.stringify(data));
  }

  function setUserName(name) {
    const data = load();
    data.userName = String(name || "").trim();
    save(data);
    return data;
  }

  function remember(fact) {
    const clean = String(fact || "").trim();
    if (!clean) return false;
    const data = load();
    if (!data.facts.some(f => f.toLowerCase() === clean.toLowerCase())) {
      data.facts.push(clean);
      if (data.facts.length > 40) data.facts = data.facts.slice(-40);
      save(data);
    }
    return true;
  }

  function forget(query) {
    const q = String(query || "").toLowerCase().trim();
    if (!q) return 0;
    const data = load();
    const before = data.facts.length;
    data.facts = data.facts.filter(f => !f.toLowerCase().includes(q));
    save(data);
    return before - data.facts.length;
  }

  function clearAll() {
    save({ userName: "", facts: [] });
  }

  function formatForPrompt() {
    const data = load();
    const lines = [];
    if (data.userName) lines.push(`Nome do usuário: ${data.userName}`);
    if (data.facts.length) {
      lines.push("Fatos lembrados sobre o usuário:");
      for (const f of data.facts) lines.push(`- ${f}`);
    }
    return lines.length ? lines.join("\n") : "Nenhuma memória salva ainda.";
  }

  return { load, setUserName, remember, forget, clearAll, formatForPrompt };
})();
