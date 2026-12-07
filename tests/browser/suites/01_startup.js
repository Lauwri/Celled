'use strict';
const { test, assert, note } = require('../lib/runner');
const h = require('../lib/harness');
const env = require('../lib/env');

test('startup: cold load reports real progress and reaches ready without errors', async () => {
	// the throttled server slows downloads so progress is observable in several steps
	const g = await h.openGame(env.browser, env.throttled.url, { waitReady: true, readyTimeout: 90000 });
	try {
		const boot = await g.page.evaluate(() => ({ ...window.__originBoot, overlayHidden: document.getElementById('boot').classList.contains('done') }));
		assert.equal(boot.phase, 'running');
		assert.gt(boot.samples.length, 3, 'several progress callbacks');
		let last = -1;
		for (const [, loaded] of boot.samples) { assert.gte(loaded, last, 'loaded bytes never decrease'); last = loaded; }
		const total = env.manifest.files.filter((f) => /^(engine|game)\./.test(f.path) && !f.path.includes('worklet') && !f.path.endsWith('.js')).reduce((a, f) => a + f.size, 0);
		assert.equal(boot.total, total, 'progress total equals wasm + pck raw size from the build manifest');
		assert.equal(boot.loaded, boot.total, 'download completed');
		assert.equal(boot.percent, 100);
		assert.ok(boot.overlayHidden, 'loading overlay is dismissed');
		assert.empty(g.errors());
		note('cold load with throttled server: ' + boot.samples.length + ' progress samples, ready after ' + boot.readyAt + ' ms');
		const s = await g.state();
		assert.equal(s.version, env.manifest.version);
		assert.equal(await g.page.evaluate(() => document.activeElement && document.activeElement.id), 'canvas', 'canvas has focus');
		assert.equal(await g.page.evaluate(() => document.title), 'ORIGIN');
		const noScroll = await g.page.evaluate(() => ({ sw: document.documentElement.scrollWidth <= innerWidth, sh: document.documentElement.scrollHeight <= innerHeight }));
		assert.ok(noScroll.sw && noScroll.sh, 'no page scrolling');
	} finally { await g.close(); }
});

test('startup: engine files use the negotiated brotli encoding and immutable caching', async () => {
	const g = await h.openGame(env.browser, env.web.url, { goto: false });
	try {
		const seen = {};
		g.page.on('response', (r) => { const u = new URL(r.url()); seen[u.pathname] = r.headers(); });
		await g.page.goto(g.url);
		await g.waitReady();
		const wasm = Object.keys(seen).find((p) => p.endsWith('.wasm'));
		assert.ok(wasm, 'wasm requested');
		assert.equal(seen[wasm]['content-type'], 'application/wasm');
		assert.equal(seen[wasm]['content-encoding'], 'br');
		assert.match(seen[wasm]['cache-control'], /immutable/);
		const html = seen['/'];
		assert.match(html['cache-control'], /no-cache/);
		assert.ok(!('cross-origin-opener-policy' in html), 'no COOP/COEP needed');
	} finally { await g.close(); }
});

test('startup: audio is unlocked by the first user gesture', async () => {
	// the default launch keeps Chromium's autoplay policy (audio starts suspended until a gesture)
	const strict = await h.chromium.launch({ args: ['--autoplay-policy=document-user-activation-required'] });
	const g = await h.openGame(strict, env.web.url);
	try {
		const before = await g.page.evaluate(() => window.__originAudio.contexts.map((c) => c.state));
		assert.ok(before.length >= 1, 'the engine created an AudioContext');
		const vp = g.page.viewportSize();
		await g.page.mouse.click(vp.width / 2, vp.height / 2);
		await g.page.waitForFunction(() => window.__originAudio.contexts.every((c) => c.state === 'running'), null, { timeout: 5000 });
		note('AudioContext state before first gesture: ' + before.join(',') + '; after click: running (strict autoplay policy flag set; ' + (before.includes('suspended') ? 'the context did start suspended and the gesture resumed it' : 'headless Chromium never left it suspended here, so the gesture-resume path is not proven by this test') + ')');
	} finally { await g.close(); await strict.close(); }
});
