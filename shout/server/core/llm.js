// A small OpenAI-compatible chat client (Vercel AI Gateway, Ollama, LM Studio,
// any /v1/chat/completions server). fetch-only, so it runs in Node and Workers.

export class LLM {
  constructor(cfg) {
    this.cfg = cfg;
  }

  available() { return !!(this.cfg.baseUrl && this.cfg.model); }

  async chat({ system, messages, user, smart = false, maxTokens = 1500, timeoutMs, json = false, model: want }) {
    if (!this.available()) throw new Error('no-llm');
    const model = want || (smart && this.cfg.smartModel ? this.cfg.smartModel : this.cfg.model);
    const body = {
      model,
      messages: [
        { role: 'system', content: system + (json ? '\n\nRespond with a single JSON object and nothing else.' : '') },
        ...(messages || [{ role: 'user', content: user }]),
      ],
      max_tokens: maxTokens,
      stream: false,
    };
    const res = await fetch(`${this.cfg.baseUrl}/chat/completions`, {
      method: 'POST',
      headers: { 'content-type': 'application/json', ...(this.cfg.apiKey ? { authorization: `Bearer ${this.cfg.apiKey}` } : {}) },
      body: JSON.stringify(body),
      signal: AbortSignal.timeout(timeoutMs || this.cfg.timeoutMs),
    });
    if (!res.ok) throw new Error(`LLM HTTP ${res.status}: ${(await res.text().catch(() => '')).slice(0, 200)}`);
    const data = await res.json();
    const choice = data?.choices?.[0];
    if (choice?.finish_reason === 'length') throw new Error(`reply cut off at ${maxTokens} tokens`);
    const c = choice?.message?.content;
    return Array.isArray(c) ? c.map((p) => p.text || '').join('') : String(c || '');
  }

  // One turn with OpenAI-style function tools. Returns { content, toolCalls, message }.
  async chatTools({ system, messages, tools, maxTokens = 1200, timeoutMs, model }) {
    if (!this.available()) throw new Error('no-llm');
    const res = await fetch(`${this.cfg.baseUrl}/chat/completions`, {
      method: 'POST',
      headers: { 'content-type': 'application/json', ...(this.cfg.apiKey ? { authorization: `Bearer ${this.cfg.apiKey}` } : {}) },
      body: JSON.stringify({
        model: model || this.cfg.model,
        messages: [{ role: 'system', content: system }, ...messages],
        ...(tools.length ? { tools: tools.map((t) => ({ type: 'function', function: t })), tool_choice: 'auto' } : {}),
        max_tokens: maxTokens,
        stream: false,
      }),
      signal: AbortSignal.timeout(timeoutMs || this.cfg.timeoutMs),
    });
    if (!res.ok) throw new Error(`LLM HTTP ${res.status}: ${(await res.text().catch(() => '')).slice(0, 200)}`);
    const data = await res.json();
    const message = data?.choices?.[0]?.message || {};
    const c = message.content;
    const content = Array.isArray(c) ? c.map((p) => p.text || '').join('') : String(c || '');
    const toolCalls = (message.tool_calls || []).map((tc) => {
      let args = {};
      try { args = typeof tc.function?.arguments === 'string' ? JSON.parse(tc.function.arguments || '{}') : (tc.function?.arguments || {}); } catch { /* bad args */ }
      return { id: tc.id, name: tc.function?.name, args };
    });
    return { content, toolCalls, message: { role: 'assistant', content: content || null, ...(message.tool_calls ? { tool_calls: message.tool_calls } : {}) } };
  }

  async json(opts) {
    const text = await this.chat({ ...opts, json: true });
    const v = extractJson(text);
    if (!v) throw new Error(`Model did not return JSON: ${text.slice(0, 120)}`);
    return v;
  }
}

export function extractJson(text) {
  if (!text) return null;
  let t = text.replace(/<think>[\s\S]*?<\/think>/gi, '').trim();
  const fence = t.match(/```(?:json)?\s*([\s\S]*?)```/i);
  if (fence) t = fence[1].trim();
  try { return JSON.parse(t); } catch { /* fall through */ }
  const start = t.indexOf('{');
  const end = t.lastIndexOf('}');
  if (start < 0 || end <= start) return null;
  try { return JSON.parse(t.slice(start, end + 1)); } catch { return null; }
}
