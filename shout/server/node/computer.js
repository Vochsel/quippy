// The agent's computer on Node: headless Chromium via Playwright. Each task
// gets a fresh, isolated browser context with the network policy enforced by
// request interception (see core/computer.js).
import { createRequire } from 'node:module';
import { SNAPSHOT_JS, makePolicy } from '../core/computer.js';

// hostMap: { 'moorepark.demo': '127.0.0.1' } resolves names inside the agent's browser only.
export function playwrightComputer({ log = console, hostMap = {} } = {}) {
  let pw = null;
  try {
    pw = createRequire(import.meta.url)('playwright');
  } catch {
    try { pw = createRequire(`${process.cwd()}/`)('playwright'); } catch { /* not installed */ }
  }
  if (!pw) return null;
  let browserP = null;
  // One shared Chromium; relaunched if it ever crashes or disconnects.
  const browser = async () => {
    if (browserP) {
      const b = await browserP.catch(() => null);
      if (b && b.isConnected()) return b;
      browserP = null;
    }
    const rules = Object.entries(hostMap).map(([host, ip]) => `MAP ${host} ${ip}`).join(', ');
    browserP = pw.chromium.launch({ args: ['--disable-dev-shm-usage', ...(rules ? [`--host-resolver-rules=${rules}`] : [])] }).then((b) => { b.on('disconnected', () => { browserP = null; }); return b; });
    browserP.catch(() => { browserP = null; });
    return browserP;
  };

  return {
    name: 'playwright',
    async open({ mode, actHost, allowPrivateHosts }) {
      const policy = makePolicy({ mode, actHost, allowPrivateHosts });
      const ctx = await (await browser()).newContext({ viewport: { width: 1100, height: 760 }, acceptDownloads: false, locale: 'en-AU', timezoneId: 'Australia/Sydney', userAgent: 'Mozilla/5.0 (X11; Linux x86_64) ShoutAgent/1.0 (+https://shout.example/agent)' });
      await ctx.route('**/*', (route) => {
        const req = route.request();
        const v = policy.check(req.method(), req.url());
        return v.ok ? route.continue() : route.abort('blockedbyclient');
      });
      const page = await ctx.newPage();
      page.on('dialog', (d) => d.dismiss().catch(() => {}));
      page.on('popup', (p) => p.close().catch(() => {}));
      let seen = 0;
      const settle = () => page.waitForLoadState('domcontentloaded', { timeout: 8000 }).catch(() => {}).then(() => page.waitForTimeout(250));
      const el = (ref) => page.locator(`[data-shout-ref="${String(ref).replace(/[^a-z0-9]/gi, '')}"]`).first();
      return {
        async goto(url) {
          const v = policy.check('GET', url);
          if (!v.ok) return { ok: false, why: v.why };
          try { await page.goto(url, { waitUntil: 'domcontentloaded', timeout: 15000 }); await page.waitForTimeout(200); return { ok: true }; }
          catch (e) { return { ok: false, why: e.message.split('\n')[0].slice(0, 80) }; }
        },
        snapshot: () => page.evaluate(SNAPSHOT_JS),
        async click(ref) { await el(ref).click({ timeout: 5000 }); await settle(); },
        async type(ref, text) { await el(ref).fill(text, { timeout: 5000 }); },
        async select(ref, option) { await el(ref).selectOption({ label: option }, { timeout: 5000 }).catch(() => el(ref).selectOption(option, { timeout: 5000 })); },
        async back() { await page.goBack({ timeout: 8000 }).catch(() => {}); await settle(); },
        screenshot: () => page.screenshot({ type: 'jpeg', quality: 62 }),
        submitted: () => policy.state.submitted,
        takeBlocked() { const out = policy.blocked.slice(seen); seen = policy.blocked.length; return out; },
        async close() { await ctx.close(); },
      };
    },
    async shutdown() { if (browserP) (await browserP).close().catch(() => {}); },
  };
}
