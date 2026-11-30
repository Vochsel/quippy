// 🎥 Weekly video — one person posts a video each week; it knows whose turn it
// is, reminds only them, and moves on if they skip or miss.
// Runs in the Shout sandbox (docs/APPS.md). Not an ES module.

var DAYS = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'];

function dueText(ctx, ms) {
  var l = ctx.local(ms);
  var h = l.hour % 12 || 12;
  var m = l.minute ? ':' + (l.minute < 10 ? '0' : '') + l.minute : '';
  return DAYS[l.weekday] + ' ' + h + m + (l.hour < 12 ? 'am' : 'pm');
}

function holder(state) { return state.order.length ? state.order[state.turn % state.order.length] : null; }

// Members who join after the space was made go to the end of the rotation,
// unless they chose to leave it; people who left the group drop out.
function sync(state, ctx) {
  if (!state.left) state.left = [];
  var ids = ctx.members.map(function (m) { return m.id; });
  var who = holder(state);
  state.order = state.order.filter(function (id) { return ids.indexOf(id) >= 0; });
  for (var i = 0; i < ids.length; i++) if (state.order.indexOf(ids[i]) < 0 && state.left.indexOf(ids[i]) < 0) state.order.push(ids[i]);
  var idx = state.order.indexOf(who);
  state.turn = idx >= 0 ? idx : (state.order.length ? state.turn % state.order.length : 0);
  return state;
}
function synced(state, ctx) { return sync(JSON.parse(JSON.stringify(state)), ctx); }

// The next due time: the coming due weekday/hour, at least 36 hours away so a
// new turn never starts with a same-day deadline.
function nextDue(state, ctx) {
  var t = ctx.at({ weekday: state.dueWeekday, hour: state.dueHour, minute: 0 }, ctx.now);
  if (t - ctx.now < 36 * 3600000) t = ctx.at({ weekday: state.dueWeekday, hour: state.dueHour, minute: 0 }, t + 60000);
  return t;
}

function arm(state, ctx) {
  ctx.cancel('remind');
  ctx.cancel('deadline');
  if (state.paused || !state.order.length) return;
  if (state.due - 24 * 3600000 > ctx.now) ctx.schedule(state.due - 24 * 3600000, 'remind', {}, 'remind');
  ctx.schedule(state.due, 'deadline', {}, 'deadline');
}

function advance(state, ctx, status) {
  var who = holder(state);
  if (who) state.history.unshift({ week: state.week, userId: who, status: status, at: ctx.now });
  if (state.history.length > 200) state.history.length = 200;
  state.week += 1;
  state.turn = state.order.length ? (state.turn + 1) % state.order.length : 0;
  state.due = nextDue(state, ctx);
  arm(state, ctx);
  var next = holder(state);
  if (next) ctx.notify([next], "🎥 You're up for week " + state.week + ' — due ' + dueText(ctx, state.due));
}

define({
  name: 'Weekly video',
  emoji: '🎥',
  description: 'A rotating weekly video. Knows whose turn it is, reminds only them, keeps the archive.',

  initialState: function (ctx) {
    var s = {
      order: ctx.members.map(function (m) { return m.id; }),
      turn: 0,
      week: 1,
      dueWeekday: 0,
      dueHour: 18,
      due: 0,
      prompt: 'A day in your life',
      left: [],
      entries: [],
      history: [],
      paused: false,
    };
    s.due = nextDue(s, ctx);
    arm(s, ctx);
    return s;
  },

  actions: {
    post_video: {
      title: 'Post my video', icon: 'video', chip: true,
      description: "Post this week's video. It has to be your turn.",
      params: {
        type: 'object',
        properties: {
          url: { type: 'string', format: 'media-url', title: 'Video' },
          caption: { type: 'string', maxLength: 200, title: 'Caption' },
        },
        required: ['url'],
      },
      run: function (state, p, ctx) {
        sync(state, ctx);
        var who = holder(state);
        if (!who) ctx.fail('Nobody is in the rotation yet');
        if (who !== ctx.actor.id) ctx.fail("It's " + ctx.memberName(who) + "'s turn this week");
        state.entries.unshift({ id: ctx.id('v'), week: state.week, userId: who, url: p.url, caption: p.caption || '', at: ctx.now, reactions: {} });
        if (state.entries.length > 150) state.entries.length = 150;
        ctx.announce('🎥 Week ' + state.week + ' is up — ' + ctx.actor.name + (p.caption ? ': “' + p.caption + '”' : ''));
        var others = [];
        for (var i = 0; i < ctx.members.length; i++) if (ctx.members[i].id !== who) others.push(ctx.members[i].id);
        ctx.notify(others, '🎥 ' + ctx.actor.name + ' posted week ' + state.week);
        advance(state, ctx, 'posted');
      },
    },

    skip_turn: {
      title: 'Skip my turn', icon: 'forward',
      description: 'Pass this week to the next person.',
      params: { type: 'object', properties: {} },
      run: function (state, p, ctx) {
        sync(state, ctx);
        var who = holder(state);
        if (who !== ctx.actor.id) ctx.fail('You can only skip your own turn');
        ctx.post('🎥 ' + ctx.actor.name + ' skipped week ' + state.week);
        advance(state, ctx, 'skipped');
      },
    },

    react: {
      title: 'React', icon: 'heart',
      description: 'React to a video.',
      params: {
        type: 'object',
        properties: {
          entryId: { type: 'string', title: 'Video' },
          emoji: { type: 'string', enum: ['🔥', '😂', '❤️', '👏', '😮'], title: 'Reaction' },
        },
        required: ['entryId', 'emoji'],
      },
      run: function (state, p, ctx) {
        sync(state, ctx);
        for (var i = 0; i < state.entries.length; i++) {
          var e = state.entries[i];
          if (e.id === p.entryId) {
            if (e.reactions[ctx.actor.id] === p.emoji) delete e.reactions[ctx.actor.id];
            else e.reactions[ctx.actor.id] = p.emoji;
            return;
          }
        }
        ctx.fail('That video is gone');
      },
    },

    set_order: {
      title: 'Set the rotation', icon: 'list',
      description: 'Who is in the rotation, in order. The current turn stays with whoever has it, if they are still in.',
      params: {
        type: 'object',
        properties: { order: { type: 'array', items: { type: 'string', format: 'member' }, minItems: 1, title: 'Order' } },
        required: ['order'],
      },
      run: function (state, p, ctx) {
        sync(state, ctx);
        var seen = {}, order = [];
        for (var i = 0; i < p.order.length; i++) if (!seen[p.order[i]]) { seen[p.order[i]] = 1; order.push(p.order[i]); }
        var who = holder(state);
        state.order = order;
        state.left = ctx.members.map(function (m) { return m.id; }).filter(function (id) { return order.indexOf(id) < 0; });
        var idx = order.indexOf(who);
        state.turn = idx >= 0 ? idx : 0;
        if (idx < 0) { state.due = nextDue(state, ctx); arm(state, ctx); }
      },
    },

    join_rotation: {
      title: 'Join the rotation', icon: 'plus',
      description: 'Add yourself to the end of the rotation.',
      params: { type: 'object', properties: {} },
      run: function (state, p, ctx) {
        sync(state, ctx);
        state.left = state.left.filter(function (id) { return id !== ctx.actor.id; });
        if (state.order.indexOf(ctx.actor.id) >= 0) ctx.fail("You're already in");
        state.order.push(ctx.actor.id);
        if (state.order.length === 1) { state.turn = 0; state.due = nextDue(state, ctx); arm(state, ctx); }
      },
    },

    leave_rotation: {
      title: 'Leave the rotation', icon: 'minus',
      description: 'Take yourself out of the rotation.',
      params: { type: 'object', properties: {} },
      run: function (state, p, ctx) {
        sync(state, ctx);
        var i = state.order.indexOf(ctx.actor.id);
        if (i < 0) ctx.fail("You're not in the rotation");
        var wasHolder = holder(state) === ctx.actor.id;
        state.order.splice(i, 1);
        if (state.left.indexOf(ctx.actor.id) < 0) state.left.push(ctx.actor.id);
        if (i < state.turn) state.turn -= 1;
        if (!state.order.length) { state.turn = 0; arm(state, ctx); return; }
        state.turn = state.turn % state.order.length;
        if (wasHolder) { state.due = nextDue(state, ctx); arm(state, ctx); }
      },
    },

    set_schedule: {
      title: 'Change the due day', icon: 'clock',
      description: 'When each week’s video is due.',
      params: {
        type: 'object',
        properties: {
          weekday: { type: 'integer', enum: [0, 1, 2, 3, 4, 5, 6], enumTitles: ['Sunday', 'Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday'], title: 'Day' },
          hour: { type: 'integer', minimum: 0, maximum: 23, title: 'Hour (24h)' },
        },
        required: ['weekday', 'hour'],
      },
      run: function (state, p, ctx) {
        sync(state, ctx);
        state.dueWeekday = p.weekday;
        state.dueHour = p.hour;
        state.due = nextDue(state, ctx);
        arm(state, ctx);
        ctx.post('🎥 Videos are now due ' + dueText(ctx, state.due).split(' ')[0] + 's at ' + dueText(ctx, state.due).split(' ')[1]);
      },
    },

    set_prompt: {
      title: 'Set the theme', icon: 'sparkles',
      description: 'What the weekly video should be about.',
      params: { type: 'object', properties: { prompt: { type: 'string', maxLength: 120, title: 'Theme' } }, required: ['prompt'] },
      run: function (state, p, ctx) { sync(state, ctx); state.prompt = p.prompt; },
    },

    pause: {
      title: 'Pause / resume', icon: 'pause',
      description: 'Pause the rotation (holidays), or resume it.',
      params: { type: 'object', properties: {} },
      run: function (state, p, ctx) {
        sync(state, ctx);
        state.paused = !state.paused;
        if (!state.paused) state.due = nextDue(state, ctx);
        arm(state, ctx);
        ctx.post('🎥 ' + ctx.actor.name + (state.paused ? ' paused the rotation' : ' resumed the rotation'));
      },
    },

    remind: {
      title: 'Reminder', system: true, description: 'Scheduled: remind whoever’s turn it is.',
      params: { type: 'object', properties: {} },
      run: function (state, p, ctx) {
        sync(state, ctx);
        var who = holder(state);
        if (who && !state.paused) ctx.notify([who], "🎥 Your video's due " + dueText(ctx, state.due) + ' — ' + state.prompt.toLowerCase());
      },
    },

    deadline: {
      title: 'Deadline', system: true, description: 'Scheduled: if the video did not arrive, move on.',
      params: { type: 'object', properties: {} },
      run: function (state, p, ctx) {
        sync(state, ctx);
        if (state.paused || !state.order.length) return;
        var who = holder(state);
        ctx.post('🎥 ' + ctx.memberName(who) + ' missed week ' + state.week + ' — moving on');
        advance(state, ctx, 'missed');
      },
    },
  },

  migrate: function (state, ctx) { return sync(state, ctx); },

  summary: function (state, ctx) {
    state = synced(state, ctx);
    if (state.paused) return 'Paused';
    var who = holder(state);
    if (!who) return 'Nobody in the rotation';
    return ctx.memberName(who) + "'s turn · due " + dueText(ctx, state.due);
  },

  attention: function (state, ctx) {
    state = synced(state, ctx);
    var who = holder(state);
    if (!who || state.paused) return [];
    return [{
      userId: who,
      text: "Your weekly video is due " + dueText(ctx, state.due) + ' — ' + state.prompt,
      due: state.due,
      actions: [{ name: 'skip_turn', params: {}, label: 'Skip' }],
    }];
  },
});
