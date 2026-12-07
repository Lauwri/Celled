'use strict';
// Real touch gestures (Chromium touch events through the DevTools protocol) on an emulated phone.
const { test, assert, note } = require('../lib/runner');
const h = require('../lib/harness');
const env = require('../lib/env');

/** Finger helper: positions are in the game's logical coordinates (state.view), converted to CSS pixels. */
async function finger(g) {
	const cdp = await g.page.context().newCDPSession(g.page);
	const s = await g.state();
	const vp = g.page.viewportSize();
	const k = vp.width / s.view[0];
	const pt = (x, y) => [{ x: x * k, y: y * k, id: 1 }];
	return {
		k,
		down: (x, y) => cdp.send('Input.dispatchTouchEvent', { type: 'touchStart', touchPoints: pt(x, y) }),
		move: (x, y) => cdp.send('Input.dispatchTouchEvent', { type: 'touchMove', touchPoints: pt(x, y) }),
		up: () => cdp.send('Input.dispatchTouchEvent', { type: 'touchEnd', touchPoints: [] }),
		async swipe(x0, y0, x1, y1, steps) {
			await this.down(x0, y0);
			for (let i = 1; i <= steps; i++) {
				await this.move(x0 + (x1 - x0) * i / steps, y0 + (y1 - y0) * i / steps);
				await g.page.waitForTimeout(30);
			}
			await this.up();
		},
	};
}

test('touch: a screen full of buttons scrolls under the finger and a swipe does not press them', async () => {
	const g = await h.openGame(env.browser, env.web.url, { device: 'Pixel 7' });
	try {
		await g.cmd('open:settings');
		const s0 = await g.waitState('s.screen === "settings" && s.scroll_max > 200');
		assert.equal(s0.scroll, 0);
		const f = await finger(g);
		const [rx, ry, rw, rh] = s0.scroll_rect;
		const x = rx + rw * 0.5;
		// swipe up from the lower part of the list, starting on whatever control is there
		await f.swipe(x, ry + rh * 0.8, x, ry + rh * 0.25, 12);
		const s1 = await g.waitState('s.scroll > 100');
		assert.equal(s1.screen, 'settings', 'still on the same screen');
		note('settings list scrolled to ' + s1.scroll + ' of ' + s1.scroll_max + ' after one swipe (logical px)');
		// more swipes reach the end
		for (let i = 0; i < 4 && (await g.state()).scroll < s1.scroll_max - 4; i++) {
			await f.swipe(x, ry + rh * 0.8, x, ry + rh * 0.15, 5);
			await g.page.waitForTimeout(1200);
		}
		const s2 = await g.state();
		assert.gte(s2.scroll, s2.scroll_max - 4, 'the bottom of the list can be reached');
		// and back toward the top
		await f.swipe(x, ry + rh * 0.2, x, ry + rh * 0.85, 5);
		await g.page.waitForTimeout(1200);
		assert.lt((await g.state()).scroll, s2.scroll - 150, 'scrolls back up');
		assert.empty(g.errors());
	} finally { await g.close(); }
}, { timeout: 240000 });

test('touch: a swipe that starts on a menu button does not press it, a tap does', async () => {
	const g = await h.openGame(env.browser, env.web.url, { device: 'Pixel 7' });
	try {
		const s0 = await g.waitState('s.screen === "main_menu" && Array.isArray(s.button)');
		const f = await finger(g);
		const [bx, by, label] = s0.button;
		await f.swipe(bx, by, bx, by - 220, 8);
		await g.page.waitForTimeout(800);
		const s1 = await g.state();
		assert.equal(s1.screen, 'main_menu', 'swiping over "' + label + '" did not press it');
		assert.equal(s1.in_game, false);
		const s1b = await g.waitState('Array.isArray(s.button)');
		await f.down(s1b.button[0], s1b.button[1]); await g.page.waitForTimeout(80); await f.up();
		const s2 = await g.waitState('s.screen !== "main_menu" || s.in_game === true', { timeout: 15000 });
		assert.ok(s2.screen !== 'main_menu' || s2.in_game, 'a tap on "' + s1b.button[2] + '" pressed it');
		assert.empty(g.errors());
	} finally { await g.close(); }
}, { timeout: 120000 });

test('touch: holding a finger on the world moves the organism toward it, lifting stops it', async () => {
	const g = await h.openGame(env.browser, env.web.url, { device: 'Pixel 7' });
	try {
		await g.cmd('solo:4242');
		const s0 = await g.waitState('s.in_game === true && s.alive === true && s.t > 0.5');
		const f = await finger(g);
		const [vw, vh] = s0.view;
		// finger to the right of the organism (which is at the centre of the screen)
		await f.down(vw * 0.85, vh * 0.5);
		await g.page.waitForTimeout(2500);
		const s1 = await g.state();
		assert.gt(s1.x - s0.x, 40, 'moved right toward the finger');
		assert.lt(Math.abs(s1.y - s0.y), Math.abs(s1.x - s0.x), 'mostly horizontal');
		// drag the finger to below the organism: it turns
		await f.move(vw * 0.5, vh * 0.8);
		await g.page.waitForTimeout(2500);
		const s2 = await g.state();
		assert.gt(s2.y - s1.y, 30, 'turned downward after the finger moved');
		await f.up();
		await g.page.waitForTimeout(1500);
		const s3 = await g.state();
		await g.page.waitForTimeout(1500);
		const s4 = await g.state();
		assert.lt(Math.hypot(s4.x - s3.x, s4.y - s3.y), 25, 'stops after the finger lifts (drifts only with the current)');
		assert.empty(g.errors());
		note('moved ' + (s1.x - s0.x).toFixed(0) + ' world units in 2.5 s toward the finger (software-rendered, ' + s1.fps + ' fps)');
	} finally { await g.close(); }
}, { timeout: 120000 });
