'use strict';
const { test, assert, note } = require('../lib/runner');
const h = require('../lib/harness');
const env = require('../lib/env');
const { spawnSync } = require('child_process');
const path = require('path');

const wsRoundTrip = (page, url) => page.evaluate((u) => new Promise((resolve) => {
	let done = false;
	const fin = (v) => { if (!done) { done = true; resolve(v); } };
	setTimeout(() => fin({ error: 'timeout' }), 8000);
	try {
		const ws = new WebSocket(u);
		ws.binaryType = 'arraybuffer';
		ws.onopen = () => { ws.send('hello'); ws.send(new Uint8Array([1, 2, 3, 250]).buffer); };
		const got = [];
		ws.onmessage = (e) => { got.push(typeof e.data === 'string' ? e.data : Array.from(new Uint8Array(e.data))); if (got.length === 2) { ws.close(); fin({ got, secure: location.protocol === 'https:' }); } };
		ws.onerror = () => fin({ error: 'ws error' });
	} catch (e) { fin({ error: String(e) }); }
}), url);

test('network: plain WebSocket echo round trip from the page (text and binary frames)', async () => {
	const echo = await h.startWsEcho();
	const g = await h.openGame(env.browser, env.web.url);
	try {
		const r = await wsRoundTrip(g.page, 'ws://127.0.0.1:' + echo.port + '/ws');
		assert.deepEqual(r.got, ['hello', [1, 2, 3, 250]]);
		assert.empty(g.errors());
	} finally { await g.close(); await echo.stop(); }
});

function dockerAvailable() {
	const r = spawnSync('docker', ['version', '--format', '{{.Server.Version}}'], { encoding: 'utf8' });
	return r.status === 0;
}

test('network: Caddy (dev config, tls internal) serves the build, proxies /ws and /health, WSS works, CSP allows the game', async () => {
	if (!dockerAvailable() || spawnSync('docker', ['image', 'inspect', 'caddy:2-alpine']).status !== 0) {
		note('WSS through Caddy NOT verified: docker or the caddy:2-alpine image is not available');
		return;
	}
	const echo = await h.startWsEcho();
	const httpPort = await h.freePort();
	const tlsPort = await h.freePort();
	const name = 'origin-caddy-test-' + process.pid;
	const root = h.ROOT;
	const run = spawnSync('docker', ['run', '-d', '--rm', '--name', name, '--network', 'host',
		'-v', path.join(root, 'deploy') + ':/etc/caddy:ro', '-v', env.buildDir + ':/srv/web:ro',
		'-e', 'ORIGIN_SERVER_UPSTREAM=127.0.0.1:' + echo.port, '-e', 'ORIGIN_HEALTH_UPSTREAM=127.0.0.1:' + echo.port,
		'-e', 'ORIGIN_DEV_PORT=' + httpPort, '-e', 'ORIGIN_DEV_TLS_PORT=' + tlsPort,
		'caddy:2-alpine', 'caddy', 'run', '--config', '/etc/caddy/Caddyfile.dev', '--adapter', 'caddyfile'], { encoding: 'utf8' });
	if (run.status !== 0) { await echo.stop(); throw new Error('could not start caddy: ' + run.stderr); }
	try {
		const httpBase = 'http://127.0.0.1:' + httpPort;
		for (let i = 0; i < 50; i++) { try { const r = await fetch(httpBase + '/health'); if (r.ok) { break; } } catch (e) { /* not up yet */ } await h.sleep(200); }
		// static headers over plain HTTP
		const wasm = env.manifest.files.find((f) => f.path.endsWith('.wasm')).path;
		const hdr = async (p, enc) => { const r = await fetch(httpBase + p, { headers: { 'Accept-Encoding': enc || 'identity' } }); return r; };
		let r = await hdr('/' + wasm, 'br');
		assert.equal(r.headers.get('content-type'), 'application/wasm');
		assert.equal(r.headers.get('content-encoding'), 'br');
		assert.match(r.headers.get('cache-control'), /immutable/);
		assert.match(r.headers.get('content-security-policy'), /wasm-unsafe-eval/);
		assert.ok(!r.headers.get('cross-origin-opener-policy') && !r.headers.get('cross-origin-embedder-policy'));
		await r.arrayBuffer();
		r = await hdr('/join/ABCD'); assert.equal(r.status, 200); assert.equal(r.headers.get('cache-control'), 'no-cache');
		r = await hdr('/manifest.webmanifest'); assert.equal(r.headers.get('content-type'), 'application/manifest+json');
		r = await hdr('/nope'); assert.equal(r.status, 404);
		r = await hdr('/health'); assert.equal((await r.json()).status, 'ok');
		// the real game over HTTPS (untrusted local CA => ignoreHTTPSErrors), CSP active, WSS through the proxy
		const g = await h.openGame(env.browser, 'https://localhost:' + tlsPort, { context: { ignoreHTTPSErrors: true } });
		try {
			assert.empty(g.errors(), 'no CSP violations or load errors over HTTPS');
			await g.cmd('platform:info');
			const info = await g.platform('info');
			assert.equal(info.server_url, 'wss://localhost:' + tlsPort + '/ws', 'default server URL is wss:// on the same host');
			const wss = await wsRoundTrip(g.page, info.server_url);
			assert.deepEqual(wss.got, ['hello', [1, 2, 3, 250]]);
			assert.equal(wss.secure, true);
			note('WSS verified through Caddy "tls internal" (certificate NOT trusted by the browser; ignoreHTTPSErrors used). Real CA-issued certificates were not exercised here');
			assert.ok(await g.page.evaluate(() => window.isSecureContext));
			// Chromium refuses service workers under an untrusted certificate, so SW over TLS is not testable with tls internal
			note('service worker registration under the untrusted tls-internal certificate not tested (browsers refuse it)');
		} finally { await g.close(); }
		const gp = await h.openGame(env.browser, httpBase);
		try {
			const ws = await wsRoundTrip(gp.page, 'ws://127.0.0.1:' + httpPort + '/ws');
			assert.deepEqual(ws.got, ['hello', [1, 2, 3, 250]]);
			assert.empty(gp.errors());
		} finally { await gp.close(); }
	} finally {
		spawnSync('docker', ['rm', '-f', name]);
		await echo.stop();
	}
}, { timeout: 150000 });
