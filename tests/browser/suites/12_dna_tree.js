'use strict';
// The DNA tree on an emulated phone, driven with real touch events: open it from the HUD, switch
// branch, read a trait, unlock it, see its children open, and get back to the game.
const { test, assert, note } = require('../lib/runner');
const h = require('../lib/harness');
const env = require('../lib/env');

async function finger(g) {
	const cdp = await g.page.context().newCDPSession(g.page);
	const s = await g.state();
	const k = g.page.viewportSize().width / s.view[0];
	const pt = (x, y) => [{ x: x * k, y: y * k, id: 1 }];
	return {
		async tap(x, y) {
			await cdp.send('Input.dispatchTouchEvent', { type: 'touchStart', touchPoints: pt(x, y) });
			await g.page.waitForTimeout(90);
			await cdp.send('Input.dispatchTouchEvent', { type: 'touchEnd', touchPoints: [] });
		},
		// centre of a [x, y, w, h] rectangle from the test state
		async tapRect(r) { await this.tap(r[0] + r[2] / 2, r[1] + r[3] / 2); },
	};
}

test('tree: opened from the HUD by touch, a trait is read, unlocked and opens its children', async () => {
	const g = await h.openGame(env.browser, env.web.url, { device: 'Pixel 7' });
	try {
		// the sandbox starts with 60 DNA, enough for a few traits
		await g.cmd('sandbox');
		const s0 = await g.waitState('s.in_game === true && s.alive === true && s.dna >= 50 && s.hud && Array.isArray(s.hud.evolve)');
		assert.equal(s0.mutations, 0);
		assert.gt(s0.offers, 4, 'several roots are within reach');
		const f = await finger(g);
		await f.tap(s0.hud.evolve[0], s0.hud.evolve[1]);
		const s1 = await g.waitState('s.screen === "evolve" && s.tree && Object.keys(s.tree.rects).length > 2', { timeout: 20000 });
		assert.equal(Object.keys(s1.tree.tabs).length, 7, 'seven branches');
		// every trait button of the branch is inside the screen
		for (const [id, r] of Object.entries(s1.tree.rects)) {
			assert.ok(r[0] >= 0 && r[0] + r[2] <= s1.view[0] + 1, id + ' fits the width of the phone');
			assert.gt(r[2], 90, id + ' is wide enough to tap');
		}
		// switch to the movement branch with a tap on its tab
		await f.tapRect(s1.tree.tabs.movement);
		const s2 = await g.waitState('s.tree && s.tree.branch === "movement" && s.tree.rects.cilia');
		assert.equal(s2.tree.states.cilia, 'ready');
		assert.equal(s2.tree.states.flagella, 'locked');
		// a locked trait can be read: the button says what it needs
		await f.tapRect(s2.tree.rects.jet_propulsion);
		const s3 = await g.waitState('s.tree && s.tree.selected === "jet_propulsion"');
		assert.equal(s3.tree.button_text, 'Unlock Burst Acceleration first');
		// select the root and unlock it
		await f.tapRect(s3.tree.rects.cilia);
		const s4 = await g.waitState('s.tree && s.tree.selected === "cilia"');
		assert.equal(s4.tree.button_text, 'Evolve for 10 DNA');
		await f.tapRect(s4.tree.button);
		const s5 = await g.waitState('s.tree && s.tree.states.cilia === "owned"', { timeout: 20000 });
		assert.equal(s5.mutations, 1);
		assert.equal(s5.screen, 'evolve', 'the tree stays open');
		assert.lt(s5.dna, s0.dna - 9, 'DNA was spent');
		assert.ok(['ready', 'short'].includes(s5.tree.states.burst_acceleration), 'children opened');
		// the next tier, straight away
		await f.tapRect(s5.tree.rects.burst_acceleration);
		const s6 = await g.waitState('s.tree && s.tree.selected === "burst_acceleration"');
		await f.tapRect(s6.tree.button);
		const s7 = await g.waitState('s.tree && s.tree.states.burst_acceleration === "owned"', { timeout: 20000 });
		assert.equal(s7.mutations, 2);
		assert.gte(s7.abilities, 1, 'the sprint ability is equipped');
		// close and carry on playing
		await f.tapRect(s7.tree.close);
		const s8 = await g.waitState('s.screen !== "evolve" && s.in_game === true');
		assert.equal(s8.alive, true);
		assert.empty(g.errors());
		note('unlocked Cilia and Burst Acceleration by touch; DNA ' + s0.dna + ' -> ' + s7.dna);
	} finally { await g.close(); }
}, { timeout: 240000 });
