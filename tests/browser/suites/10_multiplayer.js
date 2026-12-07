'use strict';
// Browser and native clients in the same authoritative matches, over the real WebSocket transport.
const { spawn } = require('child_process');
const { test, assert, note } = require('../lib/runner');
const h = require('../lib/harness');
const env = require('../lib/env');

/** Starts a native headless Godot client (tools/bot_client.gd) and resolves with its BOT_RESULT when it exits. */
function startNativeBot(args) {
	const proc = spawn(process.env.GODOT || 'godot', ['--headless', '--path', h.ROOT, '--', '--bot'].concat(args), { stdio: ['ignore', 'pipe', 'pipe'] });
	let out = '';
	proc.stdout.on('data', (d) => { out += d; });
	proc.stderr.on('data', (d) => { out += d; });
	const done = new Promise((resolve) => {
		proc.on('exit', (code) => {
			const m = /BOT_RESULT (\{.*\})/.exec(out);
			let result = null;
			try { result = m ? JSON.parse(m[1]) : null; } catch (e) { result = null; }
			resolve({ code, result, out });
		});
	});
	return { proc, done, output: () => out, stop: () => h.stopProc(proc) };
}

test('multiplayer: browser hosts a private co-op lobby, a native client joins by code, both play the same match', async () => {
	const srv = await h.startGameServer({ env: { ORIGIN_LOBBY_COUNTDOWN: '2' } });
	const g = await h.openGame(env.browser, env.web.url);
	let bot = null;
	try {
		await g.cmd('connect:' + srv.url);
		await g.waitState('s.net === "online"', { timeout: 30000 });
		await g.cmd('private:coop');
		const lobby = await g.waitState('typeof s.lobby === "string" && s.lobby.length > 0', { timeout: 15000 });
		assert.match(lobby.lobby, /^[A-Z0-9]{6}$/, 'invite code format');
		bot = startNativeBot(['--url=' + srv.url, '--mode=coop', '--join=' + lobby.lobby, '--name=NativePal', '--duration=12', '--lobby-timeout=60']);
		await g.waitState('s.lobby_players === 2', { timeout: 30000 });
		await g.cmd('ready');
		await g.cmd('start');
		const s = await g.waitState('s.in_game === true && s.session === "net" && s.mode === "coop" && s.orgs >= 2', { timeout: 40000 });
		assert.equal(s.kind, 'online');
		const t1 = (await g.state()).t;
		await g.cmd('move:1;0');
		await g.page.waitForTimeout(4000);
		const s2 = await g.state();
		assert.gt(s2.t, t1, 'server time advances in the browser client');
		assert.ok(s2.alive, 'browser player is alive');
		assert.ok(s2.connected, 'browser stays connected');
		const r = await bot.done;
		assert.ok(r.result, 'native client reported a result:\n' + r.out.slice(-600));
		assert.equal(r.result.played, true, 'native client received snapshots');
		assert.equal(r.result.bad_snapshots, 0, 'native client decoded every snapshot');
		assert.gt(r.result.snapshots, 50);
		const s3 = await g.state();
		assert.ok(s3.in_game && s3.connected, 'browser keeps playing after the native player left');
		assert.empty(g.errors());
		note('browser ping ' + s3.ping + ' ms, native ping ' + r.result.ping_ms + ' ms, native snapshots ' + r.result.snapshots + ' (loopback, software-rendered headless Chromium)');
	} finally {
		if (bot) { await bot.stop(); }
		await g.close();
		await srv.stop();
	}
}, { timeout: 150000 });

test('multiplayer: browser and native clients are matched into one public deathmatch and the browser reconnects after a drop', async () => {
	const srv = await h.startGameServer({ env: { ORIGIN_LOBBY_COUNTDOWN: '3' } });
	const g = await h.openGame(env.browser, env.web.url);
	let bot = null;
	try {
		await g.cmd('connect:' + srv.url);
		await g.waitState('s.net === "online"', { timeout: 30000 });
		await g.cmd('quick:deathmatch');
		await g.waitState('typeof s.lobby === "string" && s.lobby.length > 0', { timeout: 15000 });
		bot = startNativeBot(['--url=' + srv.url, '--mode=deathmatch', '--name=NativeRival', '--duration=25', '--lobby-timeout=60']);
		await g.waitState('s.lobby_players === 2', { timeout: 30000 });
		await g.cmd('ready');
		const s = await g.waitState('s.in_game === true && s.session === "net" && s.mode === "deathmatch"', { timeout: 60000 });
		assert.gte(s.orgs, 2, 'other organisms are replicated');
		await g.cmd('move:0;1');
		await g.page.waitForTimeout(2500);
		// drop the socket without leaving: the server keeps the slot (AI stand-in) and the client resumes the session
		await g.cmd('drop');
		await g.waitState('s.net !== "online"', { timeout: 10000 });
		const back = await g.waitState('s.net === "online" && s.in_game === true && s.connected === true', { timeout: 40000 });
		const t1 = back.t;
		await g.page.waitForTimeout(2500);
		const s2 = await g.state();
		assert.gt(s2.t, t1, 'snapshots resume after reconnecting');
		assert.equal(s2.mode, 'deathmatch');
		const r = await bot.done;
		assert.ok(r.result && r.result.played, 'native client played:\n' + r.out.slice(-600));
		assert.equal(r.result.bad_snapshots, 0);
		assert.empty(g.errors());
	} finally {
		if (bot) { await bot.stop(); }
		await g.close();
		await srv.stop();
	}
}, { timeout: 200000 });
