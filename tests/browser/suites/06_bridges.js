'use strict';
const { test, assert, note } = require('../lib/runner');
const h = require('../lib/harness');
const env = require('../lib/env');

const open = (opts) => h.openGame(env.browser, env.web.url, opts);

test('bridge: Platform.download() delivers a Blob download with the right name and content', async () => {
	const g = await open({ context: { acceptDownloads: true } });
	try {
		const dl = g.page.waitForEvent('download', { timeout: 15000 });
		await g.cmd('platform:download:my genome?.json');
		const d = await dl;
		assert.equal(d.suggestedFilename(), 'my genome_.json', 'unsafe characters are replaced');
		const chunks = [];
		for await (const c of await d.createReadStream()) { chunks.push(c); }
		assert.equal(Buffer.concat(chunks).toString(), 'origin test payload for my genome?.json');
		const rep = await g.platform('download');
		assert.equal(rep.size, 39);
		assert.empty(g.errors());
	} finally { await g.close(); }
});

test('bridge: Platform.pick_file() reads a chosen file (bytes arrive intact) and enforces the 16 MB limit', async () => {
	const g = await open();
	try {
		const vp = g.page.viewportSize();
		// browsers only open file pickers after a user gesture
		await g.page.mouse.click(vp.width / 2, vp.height / 2);
		const chooser = g.page.waitForEvent('filechooser', { timeout: 10000 });
		await g.cmd('platform:pick:.json,.txt');
		const fc = await chooser;
		assert.equal(await fc.element().evaluate((e) => e.accept), '.json,.txt');
		const payload = Buffer.from('{"genome":"ACGT","unicode":"éü"}');
		await fc.setFiles({ name: 'my.json', mimeType: 'application/json', buffer: payload });
		const rep = await g.platform('pick');
		assert.equal(rep.name, 'my.json');
		assert.equal(rep.size, payload.length);
		assert.match(rep.head, /^\{"genome":"ACGT"/);
		// binary-safe: every byte value
		await g.resetPlatform('pick');
		await g.page.mouse.click(vp.width / 2, vp.height / 2);
		const chooser2 = g.page.waitForEvent('filechooser', { timeout: 10000 });
		await g.cmd('platform:pick:.bin');
		const bytes = Buffer.alloc(256); for (let i = 0; i < 256; i++) { bytes[i] = i; }
		await (await chooser2).setFiles({ name: 'all.bin', mimeType: 'application/octet-stream', buffer: bytes });
		assert.equal((await g.platform('pick')).size, 256);
		// too large
		await g.resetPlatform('pick');
		await g.page.mouse.click(vp.width / 2, vp.height / 2);
		const chooser3 = g.page.waitForEvent('filechooser', { timeout: 10000 });
		await g.cmd('platform:pick:.bin');
		await (await chooser3).setFiles({ name: 'big.bin', mimeType: 'application/octet-stream', buffer: Buffer.alloc(16 * 1024 * 1024 + 1) });
		const big = await g.platform('pick');
		assert.equal(big.name, '');
		assert.equal(big.error, 'too_large');
		assert.ok((await g.state()).ready);
		assert.empty(g.errors());
	} finally { await g.close(); }
});

test('bridge: Platform.copy() uses the async Clipboard API', async () => {
	const g = await open({ permissions: ['clipboard-read', 'clipboard-write'] });
	try {
		await g.page.bringToFront();
		await g.cmd('platform:copy:ORIGIN join code AB12');
		const rep = await g.platform('copy');
		assert.equal(rep.ok, true);
		assert.equal(rep.via, 'clipboard');
		assert.equal(await g.page.evaluate(() => navigator.clipboard.readText()), 'ORIGIN join code AB12');
		assert.empty(g.errors());
	} finally { await g.close(); }
});

test('bridge: Platform.copy() falls back to execCommand when the Clipboard API is missing', async () => {
	const g = await open({ initScript: () => { Object.defineProperty(Navigator.prototype, 'clipboard', { get() { return undefined; } }); } });
	try {
		assert.equal(await g.page.evaluate(() => navigator.clipboard), undefined);
		await g.cmd('platform:copy:fallback text');
		const rep = await g.platform('copy');
		assert.equal(rep.via, 'fallback');
		assert.equal(rep.ok, true, 'document.execCommand("copy") succeeded');
		assert.equal(await g.page.evaluate(() => document.activeElement.id), 'canvas', 'focus returned to the canvas');
	} finally { await g.close(); }
});

test('bridge: Platform.share() - Web Share API, cancellation, failure and no-API fallbacks', async () => {
	const stubFn = (mode) => {
		window.__shared = [];
		navigator.canShare = () => true;
		navigator.share = (d) => {
			window.__shared.push({ title: d.title, text: d.text, url: d.url, files: d.files ? d.files.map((f) => f.name + ':' + f.type + ':' + f.size) : null });
			if (mode === 'ok') { return Promise.resolve(); }
			const e = new Error('x'); e.name = mode === 'cancel' ? 'AbortError' : 'NotAllowedError';
			return Promise.reject(e);
		};
	};
	const stub = (mode) => '(' + stubFn.toString() + ')(' + JSON.stringify(mode) + ')';
	const run = async (mode, cmd, key, want, wantCopy) => {
		const g = await open({ initScript: mode ? stub(mode) : undefined, permissions: ['clipboard-read', 'clipboard-write'] });
		try {
			await g.cmd(cmd);
			const started = await g.platform(key + '_started');
			const final = await g.platform(key);
			assert.equal(final, want, mode + ' final outcome');
			if (mode) { assert.equal((await g.page.evaluate(() => window.__shared)).length, 1); }
			if (wantCopy) { assert.equal(await g.page.evaluate(() => navigator.clipboard.readText()), wantCopy); }
			assert.empty(g.errors());
			return { g, started };
		} finally { await g.close(); }
	};
	const a = await run('ok', 'platform:share:hello', 'share', 'shared'); assert.equal(a.started, 'shared');
	await run('cancel', 'platform:share:hello', 'share', 'cancelled');
	await run('denied', 'platform:share:hello', 'share', 'copied', 'hello https://example.invalid/x');
	// no navigator.share at all (desktop Chromium on Linux): copied
	const g = await open({ permissions: ['clipboard-read', 'clipboard-write'], initScript: () => { delete Navigator.prototype.share; } });
	try {
		await g.cmd('platform:share:plain');
		assert.equal(await g.platform('share_started'), 'copied');
		assert.equal(await g.page.evaluate(() => navigator.clipboard.readText()), 'plain https://example.invalid/x');
	} finally { await g.close(); }
	// files
	const f = await open({ initScript: stub('ok') });
	try {
		await f.cmd('platform:sharefile:genome.json');
		assert.equal(await f.platform('share_file'), 'shared');
		assert.deepEqual((await f.page.evaluate(() => window.__shared))[0].files, ['genome.json:application/json:2']);
	} finally { await f.close(); }
	const f2 = await open({ context: { acceptDownloads: true }, initScript: () => { navigator.share = () => Promise.resolve(); navigator.canShare = () => false; } });
	try {
		const dl = f2.page.waitForEvent('download', { timeout: 10000 });
		await f2.cmd('platform:sharefile:genome.json');
		assert.equal((await dl).suggestedFilename(), 'genome.json');
		assert.equal(await f2.platform('share_file'), 'downloaded');
	} finally { await f2.close(); }
});

test('bridge: fullscreen toggles through the Fullscreen API after a user gesture', async () => {
	const g = await open();
	try {
		const vp = g.page.viewportSize();
		await g.page.mouse.click(vp.width / 2, vp.height / 2);
		await g.cmd('platform:info');
		const info = await g.platform('info');
		if (!info.can_fullscreen) { note('Fullscreen API unavailable in this headless Chromium; toggle not verified'); return; }
		await g.cmd('platform:fullscreen');
		await g.page.waitForFunction(() => !!document.fullscreenElement, null, { timeout: 5000 });
		await g.page.mouse.click(vp.width / 2, vp.height / 2);
		await g.cmd('platform:fullscreen');
		await g.page.waitForFunction(() => !document.fullscreenElement, null, { timeout: 5000 });
		assert.empty(g.errors());
	} finally { await g.close(); }
});

test('bridge: install prompt capture, iOS hint, config.js server / public URL, online()', async () => {
	const g = await open({ device: 'iPhone 15', initScript: () => {
		window.addEventListener('DOMContentLoaded', () => {});
	} });
	try {
		await g.cmd('platform:info');
		const info = await g.platform('info');
		assert.equal(info.can_install, false);
		assert.equal(info.install_hint, 'ios', 'iOS Safari-style UA without beforeinstallprompt gets the Add-to-Home-Screen hint');
		assert.equal(info.touch, true);
		assert.equal(info.server_url, 'ws://127.0.0.1:' + env.web.port + '/ws', 'default server URL derives from the page origin');
		// beforeinstallprompt is captured by the shell
		await g.page.evaluate(() => {
			const e = new Event('beforeinstallprompt', { cancelable: true });
			e.prompt = () => { window.__prompted = true; };
			e.userChoice = Promise.resolve({ outcome: 'accepted' });
			window.dispatchEvent(e);
		});
		await g.resetPlatform('info');
		await g.cmd('platform:info');
		const info2 = await g.platform('info');
		assert.equal(info2.can_install, true);
		assert.equal(info2.install_hint, 'prompt');
		await g.cmd('platform:install');
		assert.equal(await g.platform('install'), 'accepted');
		assert.equal(await g.page.evaluate(() => window.__prompted), true);
		await g.resetPlatform('info');
		await g.cmd('platform:info');
		assert.equal((await g.platform('info')).can_install, false, 'prompt can only be used once');
		await g.context.setOffline(true);
		await g.resetPlatform('info');
		await g.cmd('platform:info');
		assert.equal((await g.platform('info')).online, false);
		await g.context.setOffline(false);
	} finally { await g.close(); }
	// config.js drives ORIGIN_SERVER_URL and ORIGIN_PUBLIC_URL; invalid values are ignored
	for (const [cfg, wantSrv, wantBase] of [
		["window.ORIGIN_SERVER_URL='wss://game.example.test/ws';window.ORIGIN_PUBLIC_URL='https://play.example.test';", 'wss://game.example.test/ws', 'https://play.example.test'],
		["window.ORIGIN_SERVER_URL='javascript:alert(1)';window.ORIGIN_PUBLIC_URL='ftp://x';", 'ws://127.0.0.1:' + env.web.port + '/ws', env.web.origin],
	]) {
		const c = await open({ goto: false });
		try {
			await c.page.route('**/config.js', (r) => r.fulfill({ contentType: 'text/javascript', body: cfg }));
			await c.page.goto(c.url); await c.waitReady();
			await c.cmd('platform:info');
			const i = await c.platform('info');
			assert.equal(i.server_url, wantSrv);
			assert.equal(i.base_url, wantBase);
		} finally { await c.close(); }
	}
});
