// Runtime-agnostic configuration from environment variables (Node: process.env,
// Worker: env bindings). See docs/DEPLOY.md for what each one does.
const trimSlash = (s) => (s || '').replace(/\/+$/, '');
const num = (v, d) => (v === undefined || v === '' || Number.isNaN(Number(v)) ? d : Number(v));

export function buildConfig(env = {}) {
  const gatewayKey = env.AI_GATEWAY_API_KEY || '';
  const baseUrl = trimSlash(env.LLM_BASE_URL) || (gatewayKey ? 'https://ai-gateway.vercel.sh/v1' : '');
  return {
    publicUrl: trimSlash(env.PUBLIC_URL),
    secret: env.SHOUT_SECRET || 'dev-only-secret-change-me',
    dev: env.SHOUT_DEV === '1',
    defaultTz: env.SHOUT_DEFAULT_TZ || 'Australia/Sydney',
    llm: {
      // OpenAI-compatible chat completions: the Vercel AI Gateway (AI_GATEWAY_API_KEY),
      // or any LLM_BASE_URL + LLM_API_KEY (Ollama: http://localhost:11434/v1).
      baseUrl,
      apiKey: env.LLM_API_KEY || gatewayKey,
      model: env.LLM_MODEL || (gatewayKey ? 'anthropic/claude-sonnet-5.5' : ''),
      // App building wants the strongest coder.
      smartModel: env.LLM_SMART_MODEL || (gatewayKey ? 'anthropic/claude-fable-5.2' : ''),
      // Cheap and fast: the agent's reactions and offers.
      fastModel: env.LLM_FAST_MODEL || (gatewayKey ? 'anthropic/claude-haiku-5.5' : ''),
      // Drives the agent's browser.
      computerModel: env.LLM_COMPUTER_MODEL || '',
      timeoutMs: num(env.LLM_TIMEOUT_MS, 45000),
      buildTimeoutMs: num(env.LLM_BUILD_TIMEOUT_MS, 320000),
    },
    push: {
      apns: env.APNS_KEY_ID && env.APNS_TEAM_ID && env.APNS_PRIVATE_KEY && env.APNS_TOPIC
        ? { keyId: env.APNS_KEY_ID, teamId: env.APNS_TEAM_ID, privateKey: env.APNS_PRIVATE_KEY, topic: env.APNS_TOPIC }
        : null,
      fcm: env.FCM_PROJECT_ID && env.FCM_SERVICE_ACCOUNT
        ? { projectId: env.FCM_PROJECT_ID, serviceAccount: env.FCM_SERVICE_ACCOUNT }
        : null,
    },
    maxUploadBytes: num(env.SHOUT_MAX_UPLOAD_MB, 100) * 1024 * 1024,
    computer: {
      // host:port pairs on private networks the agent's browser may open (demo sites).
      allowPrivateHosts: (env.SHOUT_COMPUTER_ALLOW_PRIVATE || '').split(',').map((s) => s.trim()).filter(Boolean),
      enabled: env.SHOUT_COMPUTER !== 'off',
      // Dev only: "moorepark.demo=127.0.0.1,fairwaythreads.demo=127.0.0.1" (Node runtime).
      hostMap: Object.fromEntries((env.SHOUT_COMPUTER_HOST_MAP || '').split(',').map((s) => s.trim().split('=')).filter((x) => x.length === 2 && x[0] && x[1])),
    },
  };
}
