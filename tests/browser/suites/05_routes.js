'use strict';
const { test, assert, note } = require('../lib/runner');
const h = require('../lib/harness');
const env = require('../lib/env');

const routes = [
	['/play', 'play', ''],
	['/solo', 'solo', ''],
	['/join/ABCD', 'join', 'ABCD'],
	['/join/abcd', 'join', 'abcd'],
	['/genome/Qw3-xY_9', 'genome', 'Qw3-xY_9'],
	['/challenge/2026-12-07', 'challenge', '2026-12-07'],
	['/replay/r-123', 'replay', 'r-123'],
	['/join/AB%20CD', 'join', 'ABCD'],
	['/', '', ''],
];

// The static test server has no game server behind /ws, so routes that open the online screen log one failed
// WebSocket handshake in the browser console. That is the expected "server unreachable" path, not a page error.
const noServer = (errs) => errs.filter((e) => !/WebSocket connection to 'ws:\/\/127\.0\.0\.1:\d+\/ws' failed/.test(e));
const screens = { play: 'online', join: 'online', genome: 'genome_library', challenge: 'daily', replay: 'replays' };

test('routes: every route path serves the same app and is parsed (no crash)', async () => {
	for (const [p, kind, arg] of routes) {
		const g = await h.openGame(env.browser, env.web.url, { path: p });
		try {
			await g.cmd('platform:info');
			const info = await g.platform('info');
			assert.deepEqual(info.route, { kind, arg }, 'route for ' + p);
			const s = await g.state();
			assert.ok(s.ready, p + ' is ready');
			assert.empty(noServer(g.errors()), p);
			if (screens[kind]) { await g.waitState('s.screen === "' + screens[kind] + '"', { timeout: 15000 }); }
			if (kind === 'solo') { await g.waitState('s.in_game === true && s.kind === "solo"'); }
			assert.equal(await g.page.evaluate(() => document.title), 'ORIGIN');
			assert.ok((await g.page.evaluate(() => document.getElementById('boot').classList.contains('done'))), p + ' boot overlay dismissed');
		} finally { await g.close(); }
	}
}, { timeout: 150000 });

test('routes: unknown paths are a plain 404, not the app', async () => {
	const r = await fetch(env.web.origin + '/unknown/thing');
	assert.equal(r.status, 404);
	assert.equal((await fetch(env.web.origin + '/solo')).status, 200);
});

test('routes: query and hash forms (?join=, ?genome=, #/replay/..) are parsed and validated', async () => {
	const cases = [
		['/', 'join=WXYZ', { kind: 'join', arg: 'WXYZ' }],
		['/', 'genome=abc%2Bdef', { kind: 'genome', arg: 'abcdef' }],
		['/', 'solo', { kind: 'solo', arg: '' }],
		['/', 'join=%3Cscript%3E', { kind: 'join', arg: 'script' }],
		['/', 'join=', { kind: '', arg: '' }],
		['/', '', { kind: 'replay', arg: 'r9' }, '#/replay/r9'],
	];
	for (const [p, q, want, hash] of cases) {
		const g = await h.openGame(env.browser, env.web.url, { path: p, query: q, hash });
		try {
			await g.cmd('platform:info');
			assert.deepEqual((await g.platform('info')).route, want, p + '?' + q);
			assert.empty(noServer(g.errors()));
		} finally { await g.close(); }
	}
}, { timeout: 120000 });

test('routes: link(), base_url() and set_url() produce and update shareable URLs', async () => {
	const g = await h.openGame(env.browser, env.web.url, { path: '/play' });
	try {
		await g.cmd('platform:info');
		const info = await g.platform('info');
		assert.equal(info.base_url, env.web.origin);
		assert.equal(info.link, env.web.origin + '/join/AB12');
		await g.cmd('platform:seturl:genome/Ab-1');
		assert.equal(await g.platform('seturl'), true);
		assert.equal(await g.page.evaluate(() => location.pathname), '/genome/Ab-1');
		await g.resetPlatform('seturl');
		await g.cmd('platform:seturl:');
		assert.equal(await g.platform('seturl'), true);
		assert.equal(await g.page.evaluate(() => location.pathname), '/');
		await g.resetPlatform('seturl');
		await g.cmd('platform:seturl:evil/path');
		assert.equal(await g.platform('seturl'), false, 'unknown route refused');
		assert.equal(await g.page.evaluate(() => location.pathname), '/');
		// a reload of the updated address bar lands on the same route
		await g.resetPlatform('seturl');
		await g.cmd('platform:seturl:join/ZZ99');
		assert.equal(await g.platform('seturl'), true);
		await g.page.reload();
		await g.waitReady();
		await g.cmd('platform:info');
		assert.deepEqual((await g.platform('info')).route, { kind: 'join', arg: 'ZZ99' });
	} finally { await g.close(); }
});

test('routes: configurable base path (/origin/) - deep links, assets, service worker scope', async () => {
	const g = await h.openGame(env.browser, env.base.origin + '/origin', { path: '/join/CODE1' });
	try {
		await g.cmd('platform:info');
		const info = await g.platform('info');
		assert.deepEqual(info.route, { kind: 'join', arg: 'CODE1' });
		assert.equal(info.base_url, env.base.origin + '/origin');
		assert.equal(info.link, env.base.origin + '/origin/join/AB12');
		await g.waitSW();
		const scope = await g.page.evaluate(async () => (await navigator.serviceWorker.getRegistration()).scope);
		assert.equal(scope, env.base.origin + '/origin/');
		await g.cmd('platform:seturl:solo');
		assert.equal(await g.platform('seturl'), true);
		assert.equal(await g.page.evaluate(() => location.pathname), '/origin/solo');
		assert.empty(g.errors());
	} finally { await g.close(); }
});
