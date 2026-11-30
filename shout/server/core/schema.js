// The params JSON-Schema subset from docs/APPS.md: checking schemas an app
// declares, validating (and lightly coercing) params, and generating random
// params for bot playtests.

const TYPES = new Set(['string', 'number', 'integer', 'boolean', 'array']);
const FORMATS = new Set(['member', 'media-url', 'date-time', 'multiline']);

export const EMPTY_PARAMS = { type: 'object', properties: {} };

// Returns a list of problems with an action's params schema ([] = fine).
export function checkSchema(schema, where = 'params') {
  const out = [];
  if (!schema || typeof schema !== 'object') return [`${where}: must be an object schema`];
  if (schema.type !== 'object') out.push(`${where}: root type must be "object"`);
  const props = schema.properties || {};
  if (typeof props !== 'object' || Array.isArray(props)) return [...out, `${where}.properties must be an object`];
  for (const [name, p] of Object.entries(props)) {
    if (!p || typeof p !== 'object') { out.push(`${where}.${name}: must be an object`); continue; }
    if (!TYPES.has(p.type)) out.push(`${where}.${name}: unsupported type ${JSON.stringify(p.type)}`);
    if (p.format && !FORMATS.has(p.format)) out.push(`${where}.${name}: unsupported format ${p.format}`);
    if (p.type === 'array') {
      const it = p.items || {};
      if (!['string', 'number', 'integer'].includes(it.type)) out.push(`${where}.${name}.items: type must be string/number/integer`);
    }
    if (p.enum && !Array.isArray(p.enum)) out.push(`${where}.${name}.enum must be an array`);
  }
  for (const r of schema.required || []) if (!(r in props)) out.push(`${where}: required "${r}" is not a property`);
  return out;
}

function coerceScalar(type, v) {
  if (type === 'number' || type === 'integer') {
    if (typeof v === 'string' && v.trim() !== '' && !Number.isNaN(Number(v))) v = Number(v);
    if (typeof v !== 'number' || !Number.isFinite(v)) return { error: 'must be a number' };
    if (type === 'integer') v = Math.round(v);
    return { v };
  }
  if (type === 'boolean') {
    if (v === 'true') v = true;
    if (v === 'false') v = false;
    if (typeof v !== 'boolean') return { error: 'must be true or false' };
    return { v };
  }
  if (typeof v === 'number') v = String(v);
  if (typeof v !== 'string') return { error: 'must be text' };
  return { v };
}

// Validate params against the schema. Returns {params} or {error}.
// ctx: { actorId, memberIds }
export function validateParams(schema, input, ctx) {
  const props = schema?.properties || {};
  const required = new Set(schema?.required || []);
  const src = input && typeof input === 'object' && !Array.isArray(input) ? input : {};
  const out = {};
  for (const [name, p] of Object.entries(props)) {
    let v = src[name];
    const label = p.title || name;
    if (v === undefined || v === null || v === '') {
      if (p.default !== undefined) v = p.default;
      else if (p.format === 'member' && p.type === 'string' && !required.has(name)) v = ctx.actorId;
      else if (required.has(name)) return { error: `${label} is required` };
      else continue;
    }
    if (p.type === 'array') {
      if (!Array.isArray(v)) return { error: `${label} must be a list` };
      const it = p.items || { type: 'string' };
      const arr = [];
      for (const item of v) {
        const c = coerceScalar(it.type, item);
        if (c.error) return { error: `${label}: each item ${c.error}` };
        if (it.format === 'member' && !ctx.memberIds.includes(c.v)) return { error: `${label}: unknown member` };
        if (it.enum && !it.enum.includes(c.v)) return { error: `${label}: not an allowed value` };
        arr.push(c.v);
      }
      if (p.minItems !== undefined && arr.length < p.minItems) return { error: `${label} needs at least ${p.minItems}` };
      if (p.maxItems !== undefined && arr.length > p.maxItems) return { error: `${label} allows at most ${p.maxItems}` };
      out[name] = arr;
      continue;
    }
    const c = coerceScalar(p.type, v);
    if (c.error) return { error: `${label} ${c.error}` };
    v = c.v;
    if (p.enum && !p.enum.includes(v)) return { error: `${label} must be one of ${p.enum.join(', ')}` };
    if (typeof v === 'number') {
      if (p.minimum !== undefined && v < p.minimum) return { error: `${label} must be at least ${p.minimum}` };
      if (p.maximum !== undefined && v > p.maximum) return { error: `${label} must be at most ${p.maximum}` };
    }
    if (typeof v === 'string') {
      v = v.replace(/[\u0000-\u0008\u000B\u000C\u000E-\u001F\u007F]/g, '');
      if (p.maxLength !== undefined && v.length > p.maxLength) v = v.slice(0, p.maxLength);
      if (p.format === 'member' && !ctx.memberIds.includes(v)) return { error: `${label}: unknown member` };
      if (p.format === 'media-url' && !/^https?:\/\//.test(v) && !v.startsWith('/media/')) return { error: `${label} must be an uploaded file` };
    }
    out[name] = v;
  }
  return { params: out };
}

// Random but valid params for a bot playtest.
export function sampleParams(schema, { memberIds, now, rand }) {
  const props = schema?.properties || {};
  const required = new Set(schema?.required || []);
  const pick = (arr) => arr[Math.floor(rand() * arr.length)];
  const scalar = (p) => {
    if (p.enum?.length) return pick(p.enum);
    if (p.format === 'member') return pick(memberIds);
    if (p.format === 'media-url') return 'https://example.com/media/test.mp4';
    if (p.format === 'date-time') return now + Math.floor(rand() * 14 * 86400000);
    if (p.type === 'boolean') return rand() < 0.5;
    if (p.type === 'number' || p.type === 'integer') {
      const lo = p.minimum ?? 0;
      const hi = p.maximum ?? lo + 10;
      const v = lo + rand() * (hi - lo);
      return p.type === 'integer' ? Math.round(v) : Math.round(v * 100) / 100;
    }
    const words = ['Moore Park', 'Saturday', 'birdie', 'lol', 'Sam', 'the usual', 'Week 3', 'pizza', '7:10am'];
    return pick(words).slice(0, p.maxLength ?? 200);
  };
  const out = {};
  for (const [name, p] of Object.entries(props)) {
    if (!required.has(name) && rand() < 0.3) continue;
    if (p.type === 'array') {
      const it = { ...(p.items || { type: 'string' }) };
      const n = Math.max(p.minItems ?? 1, Math.min(p.maxItems ?? 4, 1 + Math.floor(rand() * 4)));
      out[name] = Array.from({ length: n }, () => scalar(it));
      if (it.format === 'member') out[name] = [...new Set(out[name])];
    } else out[name] = scalar(p);
  }
  return out;
}
