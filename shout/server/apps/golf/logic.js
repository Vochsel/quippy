// ⛳ Golf — plan the round, RSVP, live scorecard, season ladder.
// Runs in the Shout sandbox (docs/APPS.md). Not an ES module.

var DAYS = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'];

function whenText(ctx, ms) {
  var l = ctx.local(ms);
  var h = l.hour % 12 || 12;
  var m = l.minute < 10 ? '0' + l.minute : '' + l.minute;
  return DAYS[l.weekday] + ' ' + h + ':' + m + (l.hour < 12 ? 'am' : 'pm');
}

function course(state, id) {
  for (var i = 0; i < state.courses.length; i++) if (state.courses[i].id === id) return state.courses[i];
  return state.courses[0];
}

function findOrAddCourse(state, name, ctx) {
  var n = String(name || '').trim();
  if (!n) return state.courses[0];
  for (var i = 0; i < state.courses.length; i++) if (state.courses[i].name.toLowerCase() === n.toLowerCase()) return state.courses[i];
  var c = { id: ctx.id('c'), name: n, pars: [4, 4, 3, 5, 4, 4, 3, 4, 5, 4, 4, 3, 5, 4, 4, 3, 4, 5] };
  state.courses.push(c);
  return c;
}

// Strokes a player gets on a hole (simple stroke-index = hole order).
function received(hcp, holeIndex, holes) {
  var h = Math.max(0, Math.round(holes === 9 ? (hcp || 0) / 2 : (hcp || 0)));
  var base = Math.floor(h / holes);
  return base + (holeIndex < h % holes ? 1 : 0);
}

function tally(state, round) {
  var pars = round.pars;
  var out = {};
  for (var i = 0; i < round.players.length; i++) {
    var uid = round.players[i];
    var sc = round.scores[uid] || [];
    var strokes = 0, par = 0, points = 0, thru = 0;
    for (var hI = 0; hI < pars.length; hI++) {
      var s = sc[hI];
      if (typeof s !== 'number') continue;
      thru++;
      strokes += s;
      par += pars[hI];
      points += Math.max(0, 2 + pars[hI] + received(state.handicaps[uid], hI, pars.length) - s);
    }
    out[uid] = { strokes: strokes, toPar: strokes - par, points: points, thru: thru };
  }
  return out;
}

function leader(state, round) {
  var t = tally(state, round);
  var best = null;
  for (var uid in t) {
    var r = t[uid];
    if (!r.thru) continue;
    var better = !best || (state.format === 'stroke'
      ? r.toPar < best.r.toPar
      : r.points > best.r.points);
    if (better) best = { uid: uid, r: r };
  }
  return best;
}

function fmtPar(n) { return n === 0 ? 'E' : (n > 0 ? '+' + n : '' + n); }

define({
  name: 'Golf',
  emoji: '⛳',
  description: 'Plan the round, see who is in, keep a live scorecard and a season ladder.',

  initialState: function (ctx) {
    return {
      format: 'stableford',
      courses: [{ id: 'c_default', name: 'Local course', pars: [4, 4, 3, 5, 4, 4, 3, 4, 5, 4, 4, 3, 5, 4, 4, 3, 4, 5] }],
      next: null,
      live: null,
      rounds: [],
      handicaps: {},
    };
  },

  actions: {
    plan_round: {
      title: 'Plan a round', icon: 'calendar', chip: true,
      description: 'Set the date, time and course for the next round. Everyone gets asked if they are in.',
      params: {
        type: 'object',
        properties: {
          when: { type: 'number', format: 'date-time', title: 'When' },
          course: { type: 'string', title: 'Course', maxLength: 60 },
          note: { type: 'string', title: 'Note', maxLength: 140, description: 'Tee time, carpool, bets…' },
        },
        required: ['when'],
      },
      run: function (state, p, ctx) {
        if (p.when < ctx.now - 3600000) ctx.fail('That time has already passed');
        var c = findOrAddCourse(state, p.course, ctx);
        var rsvp = {};
        rsvp[ctx.actor.id] = 'in';
        state.next = { id: ctx.id('r'), when: p.when, courseId: c.id, note: p.note || '', rsvp: rsvp, by: ctx.actor.id };
        var others = [];
        for (var i = 0; i < ctx.members.length; i++) if (ctx.members[i].id !== ctx.actor.id) others.push(ctx.members[i].id);
        ctx.notify(others, '⛳ Golf ' + whenText(ctx, p.when) + ' at ' + c.name + ' — you in?');
        ctx.announce('⛳ ' + ctx.actor.name + ' planned golf ' + whenText(ctx, p.when) + ' at ' + c.name);
        if (p.when - 2 * 86400000 > ctx.now) ctx.schedule(p.when - 2 * 86400000, 'remind_rsvp', {}, 'rsvp');
        else ctx.cancel('rsvp');
        if (p.when - 2 * 3600000 > ctx.now) ctx.schedule(p.when - 2 * 3600000, 'round_morning', {}, 'morning');
      },
    },

    rsvp: {
      title: 'Are you in?', icon: 'hand', chip: true,
      description: 'Say if you are playing the next round.',
      params: {
        type: 'object',
        properties: {
          answer: { type: 'string', enum: ['in', 'maybe', 'out'], enumTitles: ["I'm in", 'Maybe', 'Out'], title: 'Answer' },
          player: { type: 'string', format: 'member', title: 'Player' },
        },
        required: ['answer'],
      },
      run: function (state, p, ctx) {
        if (!state.next) ctx.fail('No round is planned yet');
        state.next.rsvp[p.player || ctx.actor.id] = p.answer;
      },
    },

    start_round: {
      title: 'Start the round', icon: 'flag',
      description: "Open a live scorecard for everyone who's in (or everyone, if nobody answered).",
      params: { type: 'object', properties: { course: { type: 'string', title: 'Course', maxLength: 60 } } },
      run: function (state, p, ctx) {
        if (state.live) ctx.fail('A round is already live');
        var c = p.course ? findOrAddCourse(state, p.course, ctx) : (state.next ? course(state, state.next.courseId) : state.courses[0]);
        var players = [];
        if (state.next) for (var uid in state.next.rsvp) if (state.next.rsvp[uid] === 'in') players.push(uid);
        if (!players.length) for (var i = 0; i < ctx.members.length; i++) players.push(ctx.members[i].id);
        var scores = {};
        for (var j = 0; j < players.length; j++) scores[players[j]] = [];
        state.live = { id: ctx.id('l'), courseId: c.id, courseName: c.name, pars: c.pars.slice(), startedAt: ctx.now, players: players, scores: scores };
        state.next = null;
        ctx.cancel('rsvp');
        ctx.cancel('morning');
        ctx.post('⛳ Round on at ' + c.name + ' — scorecard is live');
      },
    },

    score: {
      title: 'Enter a score', icon: 'pencil', chip: true,
      description: 'Strokes on a hole for you (or a mate) in the live round.',
      params: {
        type: 'object',
        properties: {
          hole: { type: 'integer', minimum: 1, maximum: 18, title: 'Hole' },
          strokes: { type: 'integer', minimum: 1, maximum: 15, title: 'Strokes' },
          player: { type: 'string', format: 'member', title: 'Player' },
        },
        required: ['hole', 'strokes'],
      },
      run: function (state, p, ctx) {
        var live = state.live;
        if (!live) ctx.fail('No round is live — start one first');
        if (p.hole > live.pars.length) ctx.fail('This course only has ' + live.pars.length + ' holes');
        var who = p.player || ctx.actor.id;
        if (live.players.indexOf(who) < 0) { live.players.push(who); live.scores[who] = []; }
        var row = live.scores[who];
        while (row.length < live.pars.length) row.push(null);
        row[p.hole - 1] = p.strokes;
      },
    },

    clear_score: {
      title: 'Clear a score', icon: 'eraser',
      description: 'Remove a score entered by mistake.',
      params: {
        type: 'object',
        properties: { hole: { type: 'integer', minimum: 1, maximum: 18, title: 'Hole' }, player: { type: 'string', format: 'member', title: 'Player' } },
        required: ['hole'],
      },
      run: function (state, p, ctx) {
        if (!state.live) ctx.fail('No round is live');
        var row = state.live.scores[p.player || ctx.actor.id];
        if (row) row[p.hole - 1] = null;
      },
    },

    finish_round: {
      title: 'Finish the round', icon: 'trophy',
      description: 'Lock the card, crown the winner and add it to the season ladder.',
      params: { type: 'object', properties: {} },
      run: function (state, p, ctx) {
        var live = state.live;
        if (!live) ctx.fail('No round is live');
        var t = tally(state, live);
        var players = [];
        for (var i = 0; i < live.players.length; i++) if (t[live.players[i]].thru) players.push(live.players[i]);
        if (!players.length) ctx.fail('Nobody has a score yet');
        var stroke = state.format === 'stroke';
        players.sort(function (a, b) { return stroke ? t[a].toPar - t[b].toPar : t[b].points - t[a].points; });
        var round = { id: live.id, courseName: live.courseName, pars: live.pars, date: live.startedAt, players: players, scores: live.scores, results: t, winner: players[0], format: state.format };
        state.rounds.unshift(round);
        if (state.rounds.length > 60) state.rounds.length = 60;
        state.live = null;
        var line = players.slice(0, 4).map(function (uid) {
          return ctx.memberName(uid) + ' ' + (stroke ? fmtPar(t[uid].toPar) : t[uid].points + ' pts');
        }).join(', ');
        ctx.announce('⛳ ' + ctx.memberName(players[0]) + ' wins at ' + live.courseName + ' — ' + line);
      },
    },

    cancel_round: {
      title: 'Cancel the round', icon: 'xmark',
      description: 'Call off the planned round, or scrap the live card.',
      params: { type: 'object', properties: {} },
      run: function (state, p, ctx) {
        if (!state.live && !state.next) ctx.fail('Nothing to cancel');
        if (state.live) state.live = null; else state.next = null;
        ctx.cancel('rsvp');
        ctx.cancel('morning');
        ctx.post('⛳ ' + ctx.actor.name + ' called it off');
      },
    },

    add_course: {
      title: 'Add a course', icon: 'map',
      description: 'Save a course with its par for each hole (9 or 18 holes).',
      params: {
        type: 'object',
        properties: {
          name: { type: 'string', title: 'Name', maxLength: 60 },
          pars: { type: 'array', title: 'Pars', items: { type: 'integer' }, minItems: 9, maxItems: 18 },
        },
        required: ['name', 'pars'],
      },
      run: function (state, p, ctx) {
        if (p.pars.length !== 9 && p.pars.length !== 18) ctx.fail('A course needs 9 or 18 pars');
        for (var i = 0; i < p.pars.length; i++) if (p.pars[i] < 3 || p.pars[i] > 6) ctx.fail('Pars must be 3 to 6');
        var c = findOrAddCourse(state, p.name, ctx);
        c.pars = p.pars.slice();
      },
    },

    set_handicap: {
      title: 'Set handicap', icon: 'slider',
      description: 'Handicap used for Stableford points.',
      params: {
        type: 'object',
        properties: { handicap: { type: 'number', minimum: 0, maximum: 54, title: 'Handicap' }, player: { type: 'string', format: 'member', title: 'Player' } },
        required: ['handicap'],
      },
      run: function (state, p, ctx) { state.handicaps[p.player || ctx.actor.id] = p.handicap; },
    },

    set_format: {
      title: 'Scoring format', icon: 'list',
      description: 'Stableford points (with handicaps) or stroke play.',
      params: { type: 'object', properties: { format: { type: 'string', enum: ['stableford', 'stroke'], enumTitles: ['Stableford', 'Stroke play'], title: 'Format' } }, required: ['format'] },
      run: function (state, p) { state.format = p.format; },
    },

    remind_rsvp: {
      title: 'RSVP reminder', system: true, description: 'Scheduled: nudge people who have not answered.',
      params: { type: 'object', properties: {} },
      run: function (state, p, ctx) {
        if (!state.next) return;
        var c = course(state, state.next.courseId);
        var ids = [];
        for (var i = 0; i < ctx.members.length; i++) if (!state.next.rsvp[ctx.members[i].id]) ids.push(ctx.members[i].id);
        if (ids.length) ctx.notify(ids, '⛳ Golf ' + whenText(ctx, state.next.when) + ' at ' + c.name + ' — are you in?');
      },
    },

    round_morning: {
      title: 'Round reminder', system: true, description: 'Scheduled: remind the players on the day.',
      params: { type: 'object', properties: {} },
      run: function (state, p, ctx) {
        if (!state.next) return;
        var ids = [];
        for (var uid in state.next.rsvp) if (state.next.rsvp[uid] === 'in') ids.push(uid);
        ctx.notify(ids, '⛳ Golf at ' + whenText(ctx, state.next.when) + '. Bring balls.');
      },
    },
  },

  summary: function (state, ctx) {
    if (state.live) {
      var b = leader(state, state.live);
      if (!b) return 'Live at ' + state.live.courseName;
      var score = state.format === 'stroke' ? fmtPar(b.r.toPar) : b.r.points + ' pts';
      return 'Live · ' + ctx.memberName(b.uid) + ' ' + score + ' thru ' + b.r.thru;
    }
    if (state.next) {
      var n = 0;
      for (var uid in state.next.rsvp) if (state.next.rsvp[uid] === 'in') n++;
      return whenText(ctx, state.next.when) + ' · ' + course(state, state.next.courseId).name + ' · ' + n + ' in';
    }
    if (state.rounds.length) return 'Last: ' + ctx.memberName(state.rounds[0].winner) + ' won at ' + state.rounds[0].courseName;
    return 'No round planned';
  },

  attention: function (state, ctx) {
    if (!state.next) return [];
    var c = course(state, state.next.courseId);
    var out = [];
    for (var i = 0; i < ctx.members.length; i++) {
      var id = ctx.members[i].id;
      if (state.next.rsvp[id]) continue;
      out.push({
        userId: id,
        text: 'Golf ' + whenText(ctx, state.next.when) + ' at ' + c.name + ' — you in?',
        due: state.next.when,
        actions: [
          { name: 'rsvp', params: { answer: 'in' }, label: "I'm in" },
          { name: 'rsvp', params: { answer: 'out' }, label: 'Out' },
        ],
      });
    }
    return out;
  },
});
