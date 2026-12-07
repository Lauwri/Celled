'use strict';
const { test, assert, note } = require('../lib/runner');
const h = require('../lib/harness');
const env = require('../lib/env');
const fs = require('fs');
const path = require('path');

const metaBuild = (page) => page.evaluate(() => document.querySelector('meta[name="origin-build"]').content);
const swInfo = (page) => page.evaluate(async () => {
	const reg = await navigator.serviceWorker.getRegistration();
	const keys = await caches.keys();
	return { scope: reg && reg.scope, active: !!(reg && reg.active), waiting: !!(reg && reg.waiting), keys, state: window.__originSW };
});

test('pwa: manifest is valid, icons resolve, shell links are present', async () => {
	const g = await h.openGame(env.browser, env.web.url);
	try {
		const res = await g.page.evaluate(async () => {
			const href = document.querySelector('link[rel="manifest"]').href;
			const r = await fetch(href);
			return { href, ct: r.headers.get('content-type'), json: await r.json() };
		});
		assert.equal(res.ct, 'application/manifest+json');
		const m = res.json;
		for (const k of ['name', 'short_name', 'start_url', 'scope', 'display', 'theme_color', 'background_color', 'icons', 'shortcuts', 'orientation']) { assert.ok(m[k] !== undefined, 'manifest.' + k); }
		assert.equal(m.name, 'ORIGIN');
		assert.ok(['standalone', 'fullscreen'].includes(m.display));
		assert.equal(m.orientation, 'any');
		const sizes = m.icons.map((i) => i.sizes + ':' + i.purpose).sort();
		assert.deepEqual(sizes, ['192x192:any', '192x192:maskable', '512x512:any', '512x512:maskable']);
		assert.ok(m.shortcuts.length >= 2);
		const base = res.href;
		for (const icon of m.icons) {
			const dim = await g.page.evaluate(async (u) => { const r = await fetch(u); const b = await createImageBitmap(await r.blob()); return [r.headers.get('content-type'), b.width, b.height]; }, new URL(icon.src, base).href);
			assert.equal(dim[0], 'image/png');
			assert.equal(dim[1] + 'x' + dim[2], icon.sizes);
		}
		for (const s of m.shortcuts) {
			const code = await g.page.evaluate(async (u) => (await fetch(u)).status, new URL(s.url, base).href);
			assert.equal(code, 200, 'shortcut ' + s.url + ' resolves to the app shell');
		}
		const links = await g.page.evaluate(() => ({
			apple: !!document.querySelector('link[rel="apple-touch-icon"]'), theme: document.querySelector('meta[name="theme-color"]').content,
			viewport: document.querySelector('meta[name="viewport"]').content, favicon: !!document.querySelector('link[rel="icon"]'),
		}));
		assert.ok(links.apple && links.favicon);
		assert.match(links.viewport, /viewport-fit=cover/);
		assert.equal(links.theme, m.theme_color);
		note('real "Add to Home Screen" installation (beforeinstallprompt UI, iOS Share sheet) cannot be automated here; only manifest validity, icons and service worker are verified');
	} finally { await g.close(); }
});

test('pwa: service worker registers, precaches the manifest files and takes control', async () => {
	const g = await h.openGame(env.browser, env.web.url);
	try {
		await g.waitSW();
		const info = await swInfo(g.page);
		assert.ok(info.active);
		assert.equal(info.scope, env.web.url);
		assert.ok(info.keys.some((k) => k === 'origin-build-' + env.manifest.build), 'versioned cache present: ' + info.keys.join(','));
		const cached = await g.page.evaluate(async (k) => (await (await caches.open(k)).keys()).map((r) => new URL(r.url).pathname), 'origin-build-' + env.manifest.build);
		for (const f of env.manifest.files) { assert.ok(cached.includes('/' + f.path), 'precached ' + f.path); }
		assert.ok(cached.includes('/'), 'shell cached for the scope root');
		// never cache the realtime or health endpoints
		assert.ok(!cached.some((p) => /^\/(ws|health)/.test(p)));
		const hdr = await g.page.evaluate(async () => { const r = await fetch('/engine-does-not-exist.wasm'); return r.status; });
		assert.equal(hdr, 404);
		assert.empty(g.errors());
	} finally { await g.close(); }
});

test('pwa: after the first load the game starts and solo works offline (all route paths)', async () => {
	const g = await h.openGame(env.browser, env.web.url);
	try {
		await g.waitSW();
		await g.context.setOffline(true);
		for (const p of ['/', '/solo', '/play', '/join/ABCD', '/genome/xyz', '/challenge/2026-01-01', '/replay/r1']) {
			await g.page.goto(env.web.origin + p + '?test=1', { waitUntil: 'domcontentloaded' });
			await g.waitReady();
			const s = await g.state();
			assert.ok(s.ready, 'ready offline at ' + p);
		}
		await g.cmd('menu', 'solo:31337');
		await g.waitState('s.in_game === true && s.kind === "solo"');
		await g.page.waitForTimeout(1000);
		assert.equal(await g.page.evaluate(() => navigator.onLine), false);
		assert.empty(g.errors().filter((e) => !/ERR_INTERNET_DISCONNECTED|config\.js/.test(e)));
		await g.context.setOffline(false);
	} finally { await g.close(); }
});

test('pwa: update flow - a new deployment waits until __originApplyUpdate() is called', async () => {
	await env.web.switchTo('main');
	const g = await h.openGame(env.browser, env.web.url);
	try {
		await g.waitSW();
		const oldBuild = await metaBuild(g.page);
		assert.equal(oldBuild, env.manifest.build);
		assert.equal(await g.page.evaluate(() => window.__originUpdateReady), false);
		await env.web.switchTo('alt');   // "deploy" a new version
		const ver = await g.page.evaluate(async () => { const r = await navigator.serviceWorker.getRegistration(); await r.update(); return !!(r.installing || r.waiting); });
		assert.ok(ver, 'browser found a changed sw.js');
		await g.page.waitForFunction(() => window.__originUpdateReady === true, null, { timeout: 60000 });
		const s = await g.waitState('s.update === true', { timeout: 10000 });
		assert.ok(s.update, 'Platform.update_available() is true');
		const waiting = await swInfo(g.page);
		assert.ok(waiting.waiting, 'new worker is waiting, not activated');
		assert.equal(await metaBuild(g.page), oldBuild, 'page was not swapped under the player');
		// the old build keeps working offline while the update waits
		await g.page.evaluate(() => window.__originApplyUpdate());
		await g.page.waitForFunction((b) => document.querySelector('meta[name="origin-build"]') && document.querySelector('meta[name="origin-build"]').content !== b, oldBuild, { timeout: 30000 });
		await g.waitReady();
		const newBuild = await metaBuild(g.page);
		assert.ok(newBuild !== oldBuild);
		await g.waitSW();
		const after = await swInfo(g.page);
		assert.deepEqual(after.keys.filter((k) => k.startsWith('origin-build-')), ['origin-build-' + newBuild], 'old cache deleted on activate');
		assert.equal(await g.page.evaluate(() => window.__originUpdateReady), false);
		assert.empty(g.errors());
	} finally { await env.web.switchTo('main'); await g.close(); }
}, { timeout: 150000 });

test('pwa: ?reset-cache=1 repairs - clears caches, unregisters the worker and reloads from the network', async () => {
	await env.web.switchTo('main');
	const g = await h.openGame(env.browser, env.web.url);
	try {
		await g.waitSW();
		assert.ok((await swInfo(g.page)).keys.length > 0);
		await env.web.clearLog();
		await g.page.goto(env.web.origin + '/?test=1&reset-cache=1', { waitUntil: 'domcontentloaded' });
		await g.page.waitForFunction(() => !location.search.includes('reset-cache'), null, { timeout: 20000 });
		await g.waitReady();
		const log = await env.web.log();
		assert.ok(log.some((e) => e.path.endsWith('.wasm')), 'engine was downloaded again after the reset');
		// after repair the worker registers again and precaches a fresh copy
		await g.waitSW(90000);
		assert.ok((await swInfo(g.page)).keys.some((k) => k.startsWith('origin-build-')));
		assert.empty(g.errors());
	} finally { await g.close(); }
});

test('pwa: integrity recovery - a corrupted cache entry is detected and refetched', async () => {
	await env.web.switchTo('main');
	const g = await h.openGame(env.browser, env.web.url);
	try {
		await g.waitSW();
		const name = 'origin-build-' + env.manifest.build;
		const pck = env.manifest.files.find((f) => f.path.endsWith('.pck'));
		await g.page.evaluate(async ([cname, p]) => {
			const c = await caches.open(cname);
			await c.put('/' + p, new Response('truncated', { headers: { 'Content-Length': '9' } }));
		}, [name, pck.path]);
		const res = await g.page.evaluate((cname) => new Promise((resolve) => {
			const ch = new MessageChannel();
			ch.port1.onmessage = (e) => resolve(e.data);
			navigator.serviceWorker.controller.postMessage({ type: 'VERIFY' }, [ch.port2]);
		}), name);
		assert.equal(res.type, 'VERIFIED');
		assert.deepEqual(res.repaired, [pck.path], 'only the corrupt file was repaired');
		const size = await g.page.evaluate(async ([cname, p]) => (await (await (await caches.open(cname)).match('/' + p)).arrayBuffer()).byteLength, [name, pck.path]);
		assert.equal(size, pck.size);
		// a damaged entry is also bypassed on a normal request
		await g.page.evaluate(async ([cname, p]) => { await (await caches.open(cname)).put('/' + p, new Response('x', { headers: { 'Content-Length': '1' } })); }, [name, pck.path]);
		const len = await g.page.evaluate(async (p) => (await (await fetch('/' + p)).arrayBuffer()).byteLength, pck.path);
		assert.equal(len, pck.size, 'service worker served a verified copy instead of the damaged one');
	} finally { await g.close(); }
});

test('pwa: build manifest is consistent with the files on disk', async () => {
	const crypto = require('crypto');
	for (const f of env.manifest.files.concat(env.manifest.extra)) {
		const buf = fs.readFileSync(path.join(env.buildDir, f.path));
		assert.equal(buf.length, f.size, f.path + ' size');
		assert.equal(crypto.createHash('sha256').update(buf).digest('hex'), f.sha256, f.path + ' sha256');
	}
	const sw = fs.readFileSync(path.join(env.buildDir, 'sw.js'), 'utf8');
	assert.ok(sw.includes(env.manifest.build), 'sw.js is stamped with the build id');
	assert.ok(!/skipWaiting\(\)/.test(sw.replace(/\/\*[\s\S]*?\*\//g, '').replace(/self\.skipWaiting\(\);\n\t\} else if \(msg\.type === 'GET_VERSION'/, '')), 'skipWaiting is only reachable through the SKIP_WAITING message');
});
