'use strict';
const { test, assert, note } = require('../lib/runner');
const h = require('../lib/harness');
const env = require('../lib/env');

const failed = (page) => page.evaluate(() => ({
	failed: document.getElementById('boot').classList.contains('failed'),
	title: document.getElementById('err-title').textContent,
	text: document.getElementById('err-text').textContent,
	kind: window.__originBoot.error,
	retry: !document.getElementById('btn-retry').hidden,
	repair: !document.getElementById('btn-repair').hidden,
	visible: getComputedStyle(document.getElementById('err')).display !== 'none',
}));

test('errors: WebGL 2 missing shows a readable message without Retry/Repair noise', async () => {
	const g = await h.openGame(env.browser, env.web.url, { waitReady: false, ignoreErrors: [/.*/], initScript: () => {
		const orig = HTMLCanvasElement.prototype.getContext;
		HTMLCanvasElement.prototype.getContext = function (type, ...a) { return type === 'webgl2' ? null : orig.call(this, type, ...a); };
	} });
	try {
		await g.page.waitForFunction(() => document.getElementById('boot').classList.contains('failed'), null, { timeout: 15000 });
		const f = await failed(g.page);
		assert.equal(f.kind, 'webgl2');
		assert.match(f.title, /WebGL 2/);
		assert.ok(f.visible);
		assert.equal(f.repair, false);
		assert.equal(await g.page.evaluate(() => performance.getEntriesByType('resource').filter((r) => /\.wasm/.test(r.name)).length), 0, 'engine is not downloaded when it cannot run');
	} finally { await g.close(); }
});

test('errors: WebAssembly missing shows a readable message', async () => {
	const g = await h.openGame(env.browser, env.web.url, { waitReady: false, ignoreErrors: [/.*/], initScript: () => { delete window.WebAssembly; } });
	try {
		await g.page.waitForFunction(() => document.getElementById('boot').classList.contains('failed'), null, { timeout: 15000 });
		const f = await failed(g.page);
		assert.equal(f.kind, 'wasm');
		assert.match(f.title, /WebAssembly/);
		assert.equal(f.retry, false);
	} finally { await g.close(); }
});

test('errors: failed download shows Retry; Retry recovers once the network is back', async () => {
	const g = await h.openGame(env.browser, env.web.url, { goto: false, ignoreErrors: [/.*/], strictRequests: false, context: { serviceWorkers: 'block' } });
	try {
		let blocked = true;
		await g.page.route(/game\.[0-9a-f]+\.pck/, (r) => (blocked ? r.abort('failed') : r.continue()));
		await g.page.goto(g.url);
		await g.page.waitForFunction(() => document.getElementById('boot').classList.contains('failed'), null, { timeout: 60000 });
		const f = await failed(g.page);
		assert.equal(f.kind, 'download');
		assert.match(f.title, /download/i);
		assert.ok(f.retry && f.repair, 'Retry and Repair offered');
		assert.equal(await g.state(), null, 'game never started');
		blocked = false;
		await g.page.click('#btn-retry');
		await g.waitReady();
		assert.equal(await g.page.evaluate(() => document.getElementById('boot').classList.contains('failed')), false);
	} finally { await g.close(); }
}, { timeout: 120000 });

test('errors: a corrupt pack shows the start-failure panel and Repair restores a working game', async () => {
	const g = await h.openGame(env.browser, env.web.url, { goto: false, ignoreErrors: [/.*/], context: { serviceWorkers: 'block' } });
	try {
		let corrupt = true;
		await g.page.route(/game\.[0-9a-f]+\.pck/, (r) => (corrupt ? r.fulfill({ status: 200, contentType: 'application/octet-stream', body: Buffer.from('this is not a pack') }) : r.continue()));
		await g.page.goto(g.url);
		await g.page.waitForFunction(() => document.getElementById('boot').classList.contains('failed') || (window.__origin_state && window.__origin_state.ready), null, { timeout: 60000 });
		const f = await failed(g.page);
		assert.ok(f.failed && f.visible, 'start failure panel is shown');
		assert.equal(f.kind, 'start');
		assert.ok(f.repair);
		corrupt = false;
		await Promise.all([g.page.waitForNavigation({ timeout: 30000 }).catch(() => {}), g.page.click('#btn-repair')]);
		await g.waitReady();
	} finally { await g.close(); }
}, { timeout: 120000 });

test('errors: unavailable storage (IndexedDB blocked) shows a dismissible notice and the game still runs', async () => {
	const g = await h.openGame(env.browser, env.web.url, { initScript: () => {
		const open = IDBFactory.prototype.open;
		IDBFactory.prototype.open = function (name, ...a) { if (name === '__origin_probe') { throw new Error('blocked'); } return open.call(this, name, ...a); };
	} });
	try {
		await g.page.waitForFunction(() => document.getElementById('notice').classList.contains('show'), null, { timeout: 10000 });
		assert.match(await g.page.textContent('#notice-text'), /Saving is unavailable/);
		await g.page.click('#notice-x');
		assert.equal(await g.page.evaluate(() => document.getElementById('notice').classList.contains('show')), false);
		assert.ok((await g.state()).ready);
	} finally { await g.close(); }
});

test('errors: a game that exits with an error code is reported, not silent', async () => {
	// simulated through the shell hook: the exit callback is what Godot invokes on a crash
	const g = await h.openGame(env.browser, env.web.url);
	try {
		await g.page.evaluate(() => window.__originEngine && window.__originEngine.config && window.__originEngine.config.onExit && window.__originEngine.config.onExit(7));
		const f = await failed(g.page);
		assert.match(f.kind, /^(start|exit)$/);
		assert.ok(f.visible && f.repair, 'panel with Repair is shown');
	} finally { await g.close(); }
});
