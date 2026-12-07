'use strict';
const { test, assert, note } = require('../lib/runner');
const h = require('../lib/harness');
const env = require('../lib/env');

test('game: solo start, keyboard, mouse and touch input do not throw', async () => {
	const g = await h.openGame(env.browser, env.web.url, { context: { hasTouch: true } });
	try {
		await g.cmd('menu');
		await g.cmd('solo:4242');
		const s = await g.waitState('s.in_game === true && s.kind === "solo"');
		assert.ok(s.has_save, 'solo run is saved');
		const vp = g.page.viewportSize();
		await g.page.mouse.click(vp.width / 2, vp.height / 2);
		for (const k of ['KeyW', 'KeyA', 'KeyS', 'KeyD', 'Space', 'ShiftLeft', 'KeyE', 'KeyQ', 'Tab', 'ArrowUp', 'ArrowDown', 'Enter']) {
			await g.page.keyboard.down(k); await g.page.waitForTimeout(40); await g.page.keyboard.up(k);
		}
		await g.page.mouse.move(100, 100); await g.page.mouse.wheel(0, 200);
		await g.page.touchscreen.tap(vp.width / 2, vp.height / 2);
		await g.page.waitForTimeout(600);
		assert.ok((await g.state()).in_game);
		assert.empty(g.errors());
		// browser must not scroll or navigate because of the keys the game uses
		assert.deepEqual(await g.page.evaluate(() => [scrollX, scrollY, location.pathname]), [0, 0, '/']);
	} finally { await g.close(); }
});

test('game: save survives a reload (IndexedDB) and resume continues it', async () => {
	const g = await h.openGame(env.browser, env.web.url);
	try {
		await g.cmd('solo:777');
		await g.waitState('s.in_game === true');
		await g.cmd('save');
		// Godot flushes its in-memory user:// to IndexedDB asynchronously after a write; poll instead of guessing a delay
		const listKeys = () => g.page.evaluate(() => new Promise((resolve) => {
			const rq = indexedDB.open('/userfs');
			rq.onsuccess = () => {
				const db = rq.result;
				const names = Array.from(db.objectStoreNames);
				if (!names.length) { resolve([]); return; }
				const kq = db.transaction(names[0]).objectStore(names[0]).getAllKeys();
				kq.onsuccess = () => resolve(kq.result.map(String));
			};
			rq.onerror = () => resolve([]);
		}));
		let keys = [];
		const t0 = Date.now();
		while (Date.now() - t0 < 20000) {
			keys = await listKeys();
			if (keys.some((k) => k.endsWith('slot1.json'))) { break; }
			await g.page.waitForTimeout(250);
		}
		note('save reached IndexedDB ' + (Date.now() - t0) + ' ms after the save command (software-rendered headless Chromium)');
		assert.ok(keys.some((k) => k.endsWith('slot1.json')), 'save file is in IndexedDB: ' + keys.filter((k) => !k.includes('shader_cache')).join(', '));
		await g.page.reload();
		await g.waitReady();
		await g.cmd('menu');
		const s = await g.waitState('s.has_save === true');
		assert.ok(s.has_save);
		await g.cmd('resume');
		const r = await g.waitState('s.in_game === true && s.kind === "solo"');
		assert.equal(r.kind, 'solo');
		assert.empty(g.errors());
	} finally { await g.close(); }
});

test('game: storage flags are published and persistence can be requested', async () => {
	const g = await h.openGame(env.browser, env.web.url);
	try {
		const s = await g.state();
		assert.equal(s.storage, true, 'IndexedDB-backed user:// is available');
		assert.equal(typeof s.storage_persistent, 'boolean');
		await g.cmd('platform:persist');
		const granted = await g.platform('persist');
		assert.equal(typeof granted, 'boolean');
		await g.cmd('platform:estimate');
		const est = await g.platform('estimate');
		assert.gte(est.quota, 0);
		note('navigator.storage.persist() granted=' + granted + ' (Chromium grants it by heuristics; real prompts differ per browser)');
	} finally { await g.close(); }
});

test('game: window resize and orientation change keep the canvas in sync', async () => {
	const g = await h.openGame(env.browser, env.web.url, { viewport: { width: 1000, height: 700 } });
	try {
		for (const [w, hh] of [[600, 900], [1400, 500], [360, 640], [640, 360], [1000, 700]]) {
			await g.page.setViewportSize({ width: w, height: hh });
			await g.page.waitForFunction(([w2, h2]) => { const c = document.getElementById('canvas'); return c.width === Math.round(w2 * devicePixelRatio) && c.height === Math.round(h2 * devicePixelRatio); }, [w, hh], { timeout: 5000 });
		}
		// emulate a phone rotation including the orientationchange event
		await g.page.evaluate(() => window.dispatchEvent(new Event('orientationchange')));
		await g.page.waitForTimeout(400);
		const s = await g.state();
		assert.ok(s.ready);
		assert.gt(s.fps, 0);
		assert.empty(g.errors());
	} finally { await g.close(); }
});

test('game: backgrounding (synthetic and real visibility changes) is handled without errors', async () => {
	const g = await h.openGame(env.browser, env.web.url);
	try {
		await g.cmd('solo:99');
		await g.waitState('s.in_game === true');
		await g.cmd('hidden');
		await g.page.waitForTimeout(300);
		await g.cmd('visible');
		await g.page.waitForTimeout(300);
		assert.ok((await g.state()).ready);
		// the page-level event path (document visibilitychange -> Platform.on_visibility -> App)
		await g.page.evaluate(() => {
			Object.defineProperty(document, 'visibilityState', { configurable: true, get: () => 'hidden' });
			document.dispatchEvent(new Event('visibilitychange'));
		});
		await g.page.waitForTimeout(500);
		const hidden = await g.state();
		assert.ok(hidden.ready && hidden.has_save, 'game saved when hidden');
		await g.page.evaluate(() => {
			Object.defineProperty(document, 'visibilityState', { configurable: true, get: () => 'visible' });
			document.dispatchEvent(new Event('visibilitychange'));
			window.dispatchEvent(new Event('pagehide'));
			window.dispatchEvent(new Event('pageshow'));
		});
		await g.page.waitForTimeout(500);
		assert.ok((await g.state()).in_game);
		// real tab switch: open and focus another page in the same context
		const other = await g.context.newPage();
		await other.goto('about:blank');
		await other.bringToFront();
		await g.page.waitForTimeout(500);
		const real = await g.page.evaluate(() => document.visibilityState);
		note('real tab switch in headless Chromium: first page visibilityState = ' + real + (real === 'visible' ? ' (headless does not hide background tabs; only synthetic events verified)' : ''));
		await g.page.bringToFront();
		await other.close();
		await g.page.waitForTimeout(300);
		assert.ok((await g.state()).ready);
		assert.empty(g.errors());
	} finally { await g.close(); }
});
