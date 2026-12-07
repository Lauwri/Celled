'use strict';
// Measurements for the report (build/web_metrics.json). Headless Chromium uses SwiftShader (software WebGL) on a server CPU,
// so frame rates and timings are NOT representative of real phones or desktops; sizes are exact.
const { test, assert, note } = require('../lib/runner');
const h = require('../lib/harness');
const env = require('../lib/env');

test('metrics: download size, time to ready (cold / warm), JS heap and FPS over 10 s', async () => {
	const m = env.manifest;
	const files = m.files.concat(m.extra).map((f) => ({ path: f.path, raw: f.size, gzip: f.gz || null, brotli: f.br || null }));
	const engineFiles = m.files.filter((f) => /^(engine|game)\./.test(f.path));
	env.metrics.download = {
		build: m.build, version: m.version,
		total_raw_bytes: m.totals.raw, total_gzip_bytes: m.totals.gzip, total_brotli_bytes: m.totals.brotli,
		engine_and_pack_raw_bytes: engineFiles.reduce((a, f) => a + f.size, 0),
		engine_and_pack_brotli_bytes: engineFiles.reduce((a, f) => a + (f.br || f.size), 0),
		files,
	};

	// cold: fresh context (empty HTTP cache, no service worker). warm: same context after the service worker precached.
	const ctx = await env.browser.newContext({ viewport: { width: 1280, height: 720 } });
	const times = {};
	const nav = async (label, page) => {
		const t0 = Date.now();
		await page.goto(env.web.url + '?test=1', { waitUntil: 'domcontentloaded' });
		await page.waitForFunction(() => window.__origin_state && window.__origin_state.ready === true, null, { timeout: 60000, polling: 25 });
		times[label] = Date.now() - t0;
	};
	const page = await ctx.newPage();
	const errors = [];
	page.on('pageerror', (e) => errors.push(String(e)));
	try {
		await nav('cold_ms', page);
		await page.waitForFunction(() => !!navigator.serviceWorker.controller, null, { timeout: 60000 });
		await nav('warm_service_worker_ms', page);
		await nav('warm_service_worker_2_ms', page);
		const cdp = await ctx.newCDPSession(page);
		await cdp.send('Performance.enable');
		await page.waitForTimeout(1500);
		const metric = async (name) => (await cdp.send('Performance.getMetrics')).metrics.find((x) => x.name === name).value;
		const heap = await metric('JSHeapUsedSize');
		const heapTotal = await metric('JSHeapTotalSize');
		const wasmMem = await page.evaluate(() => (window.__origin_state && window.__origin_state.mem) || 0);
		const fps = [];
		for (let i = 0; i < 10; i++) { await page.waitForTimeout(1000); fps.push((await page.evaluate(() => window.__origin_state.fps))); }
		const avg = fps.reduce((a, b) => a + b, 0) / fps.length;
		env.metrics.runtime = {
			time_to_ready_ms: times,
			js_heap_used_mb: Math.round(heap / 1048576 * 10) / 10, js_heap_total_mb: Math.round(heapTotal / 1048576 * 10) / 10,
			state_mem_mb: wasmMem,
			fps_samples_1s: fps, fps_avg: Math.round(avg * 10) / 10, fps_min: Math.min(...fps), fps_max: Math.max(...fps),
			scene: 'solo world stub (menus and HUD not present in this worktree), 1280x720 viewport, 10 s',
		};
		const boot = await page.evaluate(() => ({ readyAt: window.__originBoot.readyAt, total: window.__originBoot.total }));
		env.metrics.runtime.shell_ready_ms_last_load = boot.readyAt;
		assert.empty(errors);
		assert.gt(avg, 0);
		note('time to ready: ' + JSON.stringify(times) + '; JS heap ' + env.metrics.runtime.js_heap_used_mb + ' MB; fps avg ' + env.metrics.runtime.fps_avg + ' (min ' + env.metrics.runtime.fps_min + ', max ' + env.metrics.runtime.fps_max + '); state.mem=' + wasmMem + ' (static memory counter is 0 in release web builds)');
	} finally { await ctx.close(); }
});
