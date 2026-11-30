// The directory: people, which groups they're in, invite codes and push
// devices. One instance for the whole server (Node: in-process; Worker: a
// singleton Durable Object exposing these same methods over RPC).
import { DIRECTORY_SCHEMA } from './store.js';
import { rid, inviteCode, pickColor, cleanName } from './util.js';

const userRow = (r) => (r ? { id: r.id, name: r.name, color: r.color, avatarUrl: r.avatar_url || null } : null);

export class Directory {
  constructor(sql, pusher = null) {
    this.sql = sql;
    this.pusher = pusher;
    sql.exec(DIRECTORY_SCHEMA);
  }

  registerUser({ name }) {
    const n = cleanName(name);
    if (!n) throw new Error('Name is required');
    const id = rid('u');
    this.sql.run('INSERT INTO users (id, name, color, avatar_url, created_at) VALUES (?, ?, ?, NULL, ?)', id, n, pickColor(id), Date.now());
    return this.getUser(id);
  }

  getUser(id) {
    return userRow(this.sql.get('SELECT * FROM users WHERE id = ?', id));
  }

  updateUser(id, { name, avatarUrl } = {}) {
    if (name !== undefined) {
      const n = cleanName(name);
      if (!n) throw new Error('Name is required');
      this.sql.run('UPDATE users SET name = ? WHERE id = ?', n, id);
    }
    if (avatarUrl !== undefined) this.sql.run('UPDATE users SET avatar_url = ? WHERE id = ?', avatarUrl || null, id);
    return this.getUser(id);
  }

  groupIdsFor(userId) {
    return this.sql.all('SELECT group_id FROM memberships WHERE user_id = ? ORDER BY joined_at', userId).map((r) => r.group_id);
  }

  isMember(userId, groupId) {
    return !!this.sql.get('SELECT 1 AS x FROM memberships WHERE user_id = ? AND group_id = ?', userId, groupId);
  }

  createGroup({ name, emoji, ownerId }) {
    const id = rid('g');
    let code = inviteCode();
    while (this.sql.get('SELECT 1 AS x FROM groups WHERE invite_code = ?', code)) code = inviteCode();
    const createdAt = Date.now();
    this.sql.run('INSERT INTO groups (id, name, emoji, invite_code, created_at) VALUES (?, ?, ?, ?, ?)', id, name, emoji, code, createdAt);
    this.sql.run('INSERT INTO memberships (user_id, group_id, role, joined_at) VALUES (?, ?, ?, ?)', ownerId, id, 'owner', createdAt);
    return { id, name, emoji, inviteCode: code, createdAt };
  }

  groupByCode(code) {
    const r = this.sql.get('SELECT * FROM groups WHERE invite_code = ?', String(code || '').trim().toUpperCase());
    return r ? { id: r.id, name: r.name, emoji: r.emoji, inviteCode: r.invite_code, createdAt: r.created_at } : null;
  }

  renameGroup(id, { name, emoji }) {
    if (name) this.sql.run('UPDATE groups SET name = ? WHERE id = ?', name, id);
    if (emoji) this.sql.run('UPDATE groups SET emoji = ? WHERE id = ?', emoji, id);
  }

  join(code, userId) {
    const g = this.groupByCode(code);
    if (!g) return null;
    if (!this.isMember(userId, g.id)) {
      this.sql.run('INSERT INTO memberships (user_id, group_id, role, joined_at) VALUES (?, ?, ?, ?)', userId, g.id, 'member', Date.now());
    }
    return g;
  }

  leave(userId, groupId) {
    this.sql.run('DELETE FROM memberships WHERE user_id = ? AND group_id = ?', userId, groupId);
    return true;
  }

  addDevice(userId, { platform, token, env }) {
    if (!['ios', 'android'].includes(platform) || !token) throw new Error('platform and token are required');
    this.sql.run('INSERT INTO devices (token, user_id, platform, env, created_at) VALUES (?, ?, ?, ?, ?) ON CONFLICT(token) DO UPDATE SET user_id = excluded.user_id, platform = excluded.platform, env = excluded.env',
      String(token), userId, platform, env || null, Date.now());
    return true;
  }

  removeDevice(token) {
    this.sql.run('DELETE FROM devices WHERE token = ?', String(token));
    return true;
  }

  devicesFor(userIds) {
    if (!userIds.length) return [];
    const marks = userIds.map(() => '?').join(',');
    return this.sql.all(`SELECT token, user_id, platform, env FROM devices WHERE user_id IN (${marks})`, ...userIds);
  }

  async notify(userIds, payload) {
    if (!this.pusher?.enabled || !userIds?.length) return 0;
    const devices = this.devicesFor(userIds);
    const gone = await this.pusher.send(devices, payload);
    for (const t of gone) this.removeDevice(t);
    return devices.length - gone.length;
  }
}
