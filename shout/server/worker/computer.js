// The agent's computer on Cloudflare: Browser Rendering (env.BROWSER) driven
// with @cloudflare/puppeteer. Same session interface and network policy as
// node/computer.js. Each task gets its own incognito context.
import puppeteer from '@cloudflare/puppeteer';
import { SNAPSHOT_JS, makePolicy } from '../core/computer.js';

export function browserRenderingComputer(binding) {
  if (!binding) return null;
  return {
    name: 'browser-rendering',
    async open({ mode, actHost, allowPrivateHosts }) {
      const policy = makePolicy({ mode, actHost, allowPrivateHosts });
      const browser = await puppeteer.launch(binding);
      const context = await browser.createBrowserContext();
      const page = await context.newPage();
      await page.setViewport({ width: 1100, height: 760 });
      await page.setRequestInterception(true);
      page.on('request', (req) => {
        const v = policy.check(req.method(), req.url());
        if (v.ok) req.continue(); else req.abort('blockedbyclient');
      });
      page.on('dialog', (d) => d.dismiss().catch(() => {}));
      let seen = 0;
      const sel = (ref) => `[data-shout-ref="${String(ref).replace(/[^a-z0-9]/gi, '')}"]`;
      const settle = () => page.waitForNetworkIdle({ idleTime: 300, timeout: 8000 }).catch(() => {});
      return {
        async goto(url) {
          const v = policy.check('GET', url);
          if (!v.ok) return { ok: false, why: v.why };
          try { await page.goto(url, { waitUntil: 'domcontentloaded', timeout: 15000 }); return { ok: true }; }
          catch (e) { return { ok: false, why: String(e.message).split('\n')[0].slice(0, 80) }; }
        },
        snapshot: () => page.evaluate(SNAPSHOT_JS),
        async click(ref) { await Promise.all([settle(), page.click(sel(ref))]); },
        async type(ref, text) {
          await page.$eval(sel(ref), (el) => { el.value = ''; });
          await page.type(sel(ref), text);
        },
        async select(ref, option) {
          await page.$eval(sel(ref), (el, label) => {
            const o = [...el.options].find((x) => x.text.trim() === label || x.value === label);
            if (o) { el.value = o.value; el.dispatchEvent(new Event('change', { bubbles: true })); }
          }, option);
        },
        async back() { await page.goBack({ timeout: 8000 }).catch(() => {}); },
        screenshot: async () => new Uint8Array(await page.screenshot({ type: 'jpeg', quality: 62 })),
        submitted: () => policy.state.submitted,
        takeBlocked() { const out = policy.blocked.slice(seen); seen = policy.blocked.length; return out; },
        async close() { await context.close().catch(() => {}); await browser.close().catch(() => {}); },
      };
    },
  };
}
