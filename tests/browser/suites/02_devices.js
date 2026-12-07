'use strict';
const { test, assert, note } = require('../lib/runner');
const h = require('../lib/harness');
const env = require('../lib/env');

// Playwright device descriptors EMULATE viewport, DPR, touch and user agent in desktop Chromium. They do not run on real
// iOS / Android hardware or engines (no Safari/WebKit, no mobile GPU, no mobile browser chrome).
const profiles = [
	{ label: 'EMULATED desktop 1280x720', opts: { viewport: { width: 1280, height: 720 } }, touch: false },
	{ label: 'EMULATED iPhone 15 (Chromium engine)', opts: { device: 'iPhone 15' }, touch: true },
	{ label: 'EMULATED Pixel 7', opts: { device: 'Pixel 7' }, touch: true },
	{ label: 'EMULATED Pixel 7 landscape', opts: { device: 'Pixel 7 landscape' }, touch: true },
];

for (const p of profiles) {
	test('devices: ' + p.label + ' boots, canvas fills viewport, input is safe', async () => {
		const g = await h.openGame(env.browser, env.web.url, p.opts);
		try {
			const dims = await g.page.evaluate(() => {
				const c = document.getElementById('canvas');
				return { iw: innerWidth, ih: innerHeight, cw: c.clientWidth, ch: c.clientHeight, w: c.width, hgt: c.height, dpr: devicePixelRatio, touch: navigator.maxTouchPoints, ua: navigator.userAgent.slice(0, 60) };
			});
			assert.equal(dims.cw, dims.iw, 'canvas CSS width equals viewport');
			assert.equal(dims.ch, dims.ih, 'canvas CSS height equals viewport');
			assert.ok(Math.abs(dims.w - Math.round(dims.iw * dims.dpr)) <= 2, 'backing store follows devicePixelRatio: ' + dims.w + ' vs ' + dims.iw * dims.dpr);
			assert.equal(dims.touch > 0, p.touch, 'touch support');
			await g.cmd('solo:4242');
			await g.waitState('s.in_game === true && s.kind === "solo"');
			const vp = g.page.viewportSize();
			if (p.touch) {
				await g.page.touchscreen.tap(vp.width / 2, vp.height / 2);
				await g.page.touchscreen.tap(vp.width / 4, vp.height / 3);
			} else {
				await g.page.mouse.move(vp.width / 2, vp.height / 2);
				await g.page.mouse.click(vp.width / 2, vp.height / 2);
				for (const k of ['KeyW', 'KeyA', 'KeyS', 'KeyD', 'Space', 'ArrowLeft', 'Escape']) { await g.page.keyboard.press(k); }
			}
			await g.page.waitForTimeout(500);
			const s = await g.state();
			assert.ok(s.ready && s.in_game, 'still running after input');
			assert.empty(g.errors());
			note(p.label + ': viewport ' + dims.iw + 'x' + dims.ih + ' dpr ' + dims.dpr + ' canvas ' + dims.w + 'x' + dims.hgt);
		} finally { await g.close(); }
	});
}

test('devices: safe-area insets reach Platform.css_inset (forced through ?insets= in test mode)', async () => {
	const g = await h.openGame(env.browser, env.web.url, { device: 'iPhone 15', query: 'insets=47,0,34,0' });
	try {
		const css = await g.page.evaluate(() => { const s = getComputedStyle(document.documentElement); return [s.getPropertyValue('--sa-top'), s.getPropertyValue('--sa-bottom')]; });
		assert.deepEqual(css, ['47px', '34px']);
		await g.cmd('platform:info');
		const info = await g.platform('info');
		const dpr = await g.page.evaluate(() => devicePixelRatio);
		assert.equal(info.inset_top, 47 * dpr);
		assert.equal(info.inset_bottom, 34 * dpr);
		note('real notch insets (env(safe-area-inset-*)) cannot be produced in desktop Chromium; only the CSS-variable plumbing is verified');
	} finally { await g.close(); }
});
