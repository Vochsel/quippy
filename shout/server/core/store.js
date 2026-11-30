// SQL for both runtimes. Everything is SQLite: node:sqlite locally, Durable
// Object SQLite storage in production. Both expose synchronous queries, so the
// stores below are synchronous too. `sql` is an adapter: { all, get, run, exec }.

export const DIRECTORY_SCHEMA = `
CREATE TABLE IF NOT EXISTS users (id TEXT PRIMARY KEY, name TEXT NOT NULL, color TEXT NOT NULL, avatar_url TEXT, created_at INTEGER NOT NULL);
CREATE TABLE IF NOT EXISTS groups (id TEXT PRIMARY KEY, name TEXT NOT NULL, emoji TEXT NOT NULL, invite_code TEXT NOT NULL UNIQUE, created_at INTEGER NOT NULL);
CREATE TABLE IF NOT EXISTS memberships (user_id TEXT NOT NULL, group_id TEXT NOT NULL, role TEXT NOT NULL, joined_at INTEGER NOT NULL, PRIMARY KEY (user_id, group_id));
CREATE TABLE IF NOT EXISTS devices (token TEXT PRIMARY KEY, user_id TEXT NOT NULL, platform TEXT NOT NULL, env TEXT, created_at INTEGER NOT NULL);
CREATE INDEX IF NOT EXISTS devices_user ON devices (user_id);
`;

export const GROUP_SCHEMA = `
CREATE TABLE IF NOT EXISTS g_meta (group_id TEXT PRIMARY KEY, json TEXT NOT NULL);
CREATE TABLE IF NOT EXISTS g_apps (space_id TEXT PRIMARY KEY, group_id TEXT NOT NULL, json TEXT NOT NULL);
CREATE TABLE IF NOT EXISTS g_state (space_id TEXT PRIMARY KEY, group_id TEXT NOT NULL, json TEXT NOT NULL);
CREATE TABLE IF NOT EXISTS g_messages (space_id TEXT NOT NULL, seq INTEGER NOT NULL, group_id TEXT NOT NULL, json TEXT NOT NULL, PRIMARY KEY (space_id, seq));
CREATE TABLE IF NOT EXISTS g_drafts (id TEXT PRIMARY KEY, group_id TEXT NOT NULL, json TEXT NOT NULL, created_at INTEGER NOT NULL);
`;

// node:sqlite DatabaseSync → adapter
export function nodeSql(db) {
  return {
    all: (q, ...p) => db.prepare(q).all(...p),
    get: (q, ...p) => db.prepare(q).get(...p),
    run: (q, ...p) => { db.prepare(q).run(...p); },
    exec: (q) => db.exec(q),
  };
}

// Durable Object ctx.storage.sql → adapter
export function doSql(sql) {
  return {
    all: (q, ...p) => sql.exec(q, ...p).toArray(),
    get: (q, ...p) => sql.exec(q, ...p).toArray()[0],
    run: (q, ...p) => { sql.exec(q, ...p); },
    exec: (q) => { for (const stmt of q.split(';').map((s) => s.trim()).filter(Boolean)) sql.exec(stmt); },
  };
}

// Persistence for one group's engine.
export class GroupStore {
  constructor(sql, groupId) {
    this.sql = sql;
    this.gid = groupId;
    sql.exec(GROUP_SCHEMA);
  }

  loadMeta() {
    const row = this.sql.get('SELECT json FROM g_meta WHERE group_id = ?', this.gid);
    return row ? JSON.parse(row.json) : null;
  }

  saveMeta(meta) {
    this.sql.run('INSERT INTO g_meta (group_id, json) VALUES (?, ?) ON CONFLICT(group_id) DO UPDATE SET json = excluded.json', this.gid, JSON.stringify(meta));
  }

  loadApps() {
    return this.sql.all('SELECT space_id, json FROM g_apps WHERE group_id = ?', this.gid).map((r) => [r.space_id, JSON.parse(r.json)]);
  }

  saveApp(spaceId, def) {
    this.sql.run('INSERT INTO g_apps (space_id, group_id, json) VALUES (?, ?, ?) ON CONFLICT(space_id) DO UPDATE SET json = excluded.json', spaceId, this.gid, JSON.stringify(def));
  }

  loadStates() {
    return this.sql.all('SELECT space_id, json FROM g_state WHERE group_id = ?', this.gid).map((r) => [r.space_id, JSON.parse(r.json)]);
  }

  saveState(spaceId, st) {
    this.sql.run('INSERT INTO g_state (space_id, group_id, json) VALUES (?, ?, ?) ON CONFLICT(space_id) DO UPDATE SET json = excluded.json', spaceId, this.gid, JSON.stringify(st));
  }

  addMessage(msg) {
    this.sql.run('INSERT INTO g_messages (space_id, seq, group_id, json) VALUES (?, ?, ?, ?)', msg.spaceId, msg.seq, this.gid, JSON.stringify(msg));
  }

  updateMessage(msg) {
    this.sql.run('UPDATE g_messages SET json = ? WHERE space_id = ? AND seq = ?', JSON.stringify(msg), msg.spaceId, msg.seq);
  }

  message(spaceId, id) {
    const rows = this.sql.all('SELECT json FROM g_messages WHERE space_id = ? ORDER BY seq DESC LIMIT 400', spaceId);
    for (const r of rows) { const m = JSON.parse(r.json); if (m.id === id) return m; }
    return null;
  }

  messages(spaceId, before, limit) {
    const rows = before
      ? this.sql.all('SELECT json FROM g_messages WHERE space_id = ? AND seq < ? ORDER BY seq DESC LIMIT ?', spaceId, before, limit)
      : this.sql.all('SELECT json FROM g_messages WHERE space_id = ? ORDER BY seq DESC LIMIT ?', spaceId, limit);
    return rows.map((r) => JSON.parse(r.json)).reverse();
  }

  saveDraft(draft) {
    this.sql.run('INSERT INTO g_drafts (id, group_id, json, created_at) VALUES (?, ?, ?, ?) ON CONFLICT(id) DO UPDATE SET json = excluded.json', draft.id, this.gid, JSON.stringify(draft), draft.createdAt);
    // keep the 30 newest drafts
    this.sql.run('DELETE FROM g_drafts WHERE group_id = ? AND id NOT IN (SELECT id FROM g_drafts WHERE group_id = ? ORDER BY created_at DESC LIMIT 30)', this.gid, this.gid);
  }

  loadDraft(id) {
    const row = this.sql.get('SELECT json FROM g_drafts WHERE id = ? AND group_id = ?', id, this.gid);
    return row ? JSON.parse(row.json) : null;
  }
}
