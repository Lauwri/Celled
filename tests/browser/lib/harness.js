'use strict';
/**
 * Helpers for browser tests (and for the multiplayer tests the integrator adds later):
 *
 *   const h = require('./lib/harness');
 *   const web = await h.startStatic({ dir: 'build/web' });           // scripts/serve_web.py
 *   const srv = await h.startGameServer({ port: 24565, healthPort: 24566 });   // headless Godot server
 *   const browser = await h.launchBrowser();
 *   const g = await h.openGame(browser, web.url, { query: 'test=1' });   // fresh context + page + console collector
 *   await g.cmd('solo:4242');
 *   await g.waitState((s) => s.in_game);
 *   h.assert... g.errors()
 *   await g.close(); await srv.stop(); await web.stop(); await browser.close();
 */
const { spawn } = require('child_process');
const fs = require('fs');
const http = require('http');
const net = require('net');
const path = require('path');
const crypto = require('crypto');

const ROOT = path.resolve(__dirname, '..', '..', '..');
const { chromium, devices } = require('playwright');

// Godot prints warnings through console.error; they are not failures. Real errors start with ERROR: / SCRIPT ERROR:.
const IGNORED_CONSOLE = [
	/^WARNING:/, /^\s+at: /, /GL Driver Message/, /GPU stall due to ReadPixels/, /Automatic fallback to software WebGL/,
	/Third-party cookie/, /^Failed to load resource: the server responded with a status of 404/,
];

function sleep(ms) { return new Promise((r) => setTimeout(r, ms)); }

function freePort() {
	return new Promise((resolve, reject) => {
		const s = net.createServer();
		s.listen(0, '127.0.0.1', () => { const p = s.address().port; s.close(() => resolve(p)); });
		s.on('error', reject);
	});
}

function waitForLine(proc, re, timeoutMs, what) {
	return new Promise((resolve, reject) => {
		let buf = '';
		const t = setTimeout(() => reject(new Error('timeout waiting for ' + what + '; output so far:\n' + buf.slice(-800))), timeoutMs);
		const on = (d) => { buf += d.toString(); const m = buf.match(re); if (m) { clearTimeout(t); resolve(m); } };
		proc.stdout.on('data', on);
		proc.stderr.on('data', on);
		proc.on('exit', (code) => { clearTimeout(t); reject(new Error(what + ' exited early (' + code + '):\n' + buf.slice(-800))); });
	});
}

function stopProc(proc) {
	return new Promise((resolve) => {
		if (!proc || proc.exitCode !== null) { resolve(); return; }
		proc.once('exit', () => resolve());
		proc.kill('SIGTERM');
		setTimeout(() => { try { proc.kill('SIGKILL'); } catch (e) { /* gone */ } }, 4000);
	});
}

/** Starts scripts/serve_web.py. opts: dir, altDir, port, base, throttleKbps. */
async function startStatic(opts) {
	opts = opts || {};
	const port = opts.port || await freePort();
	const args = ['-I', path.join(ROOT, 'scripts', 'serve_web.py'), '--dir', path.resolve(ROOT, opts.dir || 'build/web'), '--port', String(port)];
	if (opts.altDir) { args.push('--alt-dir', path.resolve(ROOT, opts.altDir)); }
	if (opts.base) { args.push('--base', opts.base); }
	if (opts.throttleKbps) { args.push('--throttle-kbps', String(opts.throttleKbps)); }
	const proc = spawn('python3', args, { stdio: ['ignore', 'pipe', 'pipe'] });
	await waitForLine(proc, /serving /, 10000, 'static server');
	const origin = 'http://127.0.0.1:' + port;
	const getJson = (p) => new Promise((resolve, reject) => {
		http.get(origin + p, (res) => { let b = ''; res.on('data', (d) => { b += d; }); res.on('end', () => resolve(JSON.parse(b))); }).on('error', reject);
	});
	return {
		port, origin, url: origin + (opts.base || '/'), proc,
		switchTo: (name) => getJson('/__origin/switch?to=' + name),
		log: () => getJson('/__origin/log'),
		clearLog: () => getJson('/__origin/clear-log'),
		stop: () => stopProc(proc),
	};
}

/**
 * Starts the headless Godot game server (interface owned by the server team):
 *   godot --headless --path . -- --server --port=P --health-port=H
 * Resolves when GET /health answers. env: extra environment variables (ORIGIN_ENV, ORIGIN_DATA_DIR ...).
 */
async function startGameServer(opts) {
	opts = opts || {};
	const port = opts.port || await freePort();
	const healthPort = opts.healthPort || await freePort();
	const dataDir = opts.dataDir || fs.mkdtempSync(path.join(require('os').tmpdir(), 'origin-srv-'));
	const env = Object.assign({}, process.env, { ORIGIN_DATA_DIR: dataDir, ORIGIN_ENV: 'development' }, opts.env || {});
	const proc = spawn(process.env.GODOT || 'godot', ['--headless', '--path', ROOT, '--', '--server', '--port=' + port, '--health-port=' + healthPort], { env, stdio: ['ignore', 'pipe', 'pipe'] });
	let out = '';
	proc.stdout.on('data', (d) => { out += d; });
	proc.stderr.on('data', (d) => { out += d; });
	const deadline = Date.now() + (opts.timeoutMs || 60000);
	let healthy = false;
	while (Date.now() < deadline && proc.exitCode === null) {
		healthy = await new Promise((resolve) => {
			http.get('http://127.0.0.1:' + healthPort + '/health', (res) => { res.resume(); resolve(res.statusCode === 200); }).on('error', () => resolve(false));
		});
		if (healthy) { break; }
		await sleep(300);
	}
	if (!healthy) { await stopProc(proc); throw new Error('game server did not become healthy:\n' + out.slice(-1200)); }
	return { port, healthPort, dataDir, url: 'ws://127.0.0.1:' + port, output: () => out, stop: () => stopProc(proc) };
}

/** Trivial WebSocket echo server (RFC 6455, text and binary frames, no extensions) for transport checks. */
function startWsEcho(port) {
	return new Promise((resolve) => {
		const server = http.createServer((req, res) => { res.writeHead(200, { 'Content-Type': 'application/json' }); res.end('{"status":"ok","echo":true}'); });
		server.on('upgrade', (req, socket) => {
			const key = req.headers['sec-websocket-key'];
			const accept = crypto.createHash('sha1').update(key + '258EAFA5-E914-47DA-95CA-C5AB0DC85B11').digest('base64');
			socket.write('HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: ' + accept + '\r\n\r\n');
			let buf = Buffer.alloc(0);
			socket.on('data', (d) => {
				buf = Buffer.concat([buf, d]);
				for (;;) {
					if (buf.length < 2) { return; }
					const op = buf[0] & 15; let len = buf[1] & 127; let off = 2;
					if (len === 126) { if (buf.length < 4) { return; } len = buf.readUInt16BE(2); off = 4; }
					else if (len === 127) { if (buf.length < 10) { return; } len = Number(buf.readBigUInt64BE(2)); off = 10; }
					const masked = (buf[1] & 128) !== 0;
					const need = off + (masked ? 4 : 0) + len;
					if (buf.length < need) { return; }
					const mask = masked ? buf.slice(off, off + 4) : null;
					const payload = Buffer.from(buf.slice(off + (masked ? 4 : 0), need));
					if (mask) { for (let i = 0; i < payload.length; i++) { payload[i] ^= mask[i & 3]; } }
					buf = buf.slice(need);
					if (op === 8) { socket.end(Buffer.from([0x88, 0])); return; }
					if (op === 1 || op === 2) {
						const head = payload.length < 126 ? Buffer.from([0x80 | op, payload.length]) : Buffer.from([0x80 | op, 126, payload.length >> 8, payload.length & 255]);
						socket.write(Buffer.concat([head, payload]));
					}
				}
			});
			socket.on('error', () => {});
		});
		server.listen(port || 0, '127.0.0.1', () => resolve({ port: server.address().port, stop: () => new Promise((r) => server.close(() => r())) }));
	});
}

async function launchBrowser(opts) {
	return chromium.launch(opts || {});
}

/** Playwright device descriptor without the (webkit/firefox) browser type hint. */
function device(name) {
	const d = devices[name];
	if (!d) { throw new Error('unknown device ' + name); }
	const copy = Object.assign({}, d);
	delete copy.defaultBrowserType;
	return copy;
}

class Game {
	constructor(page, context, errors, warnings) {
		this.page = page; this.context = context; this._errors = errors; this._warnings = warnings; this.consoleLog = [];
	}
	errors() { return this._errors.slice(); }
	warnings() { return this._warnings.slice(); }
	clearErrors() { this._errors.length = 0; }
	/** Latest window.__origin_state (null before the app published one). */
	state() { return this.page.evaluate(() => window.__origin_state || null); }
	/** Waits until pred(state) is true. pred: function or expression string over `s`. Returns the state. */
	async waitState(pred, opts) {
		opts = opts || {};
		// evaluated here in Node (not with eval in the page, which a strict Content-Security-Policy forbids)
		const fn = typeof pred === 'function' ? pred : new Function('s', 'return ' + pred);
		const src = typeof pred === 'function' ? pred.toString() : String(pred);
		const deadline = Date.now() + (opts.timeout || 30000);
		let last = null;
		for (;;) {
			last = await this.state().catch(() => null);
			let ok = false;
			try { ok = !!last && !!fn(last); } catch (e) { ok = false; }
			if (ok) { return last; }
			if (Date.now() > deadline) { break; }
			await sleep(100);
		}
		throw new Error('state never matched ' + src + '; last state: ' + JSON.stringify(last) + '; errors: ' + JSON.stringify(this._errors.slice(0, 4)));
	}
	async waitReady(timeout) { return this.waitState('s.ready === true', { timeout: timeout || 60000 }); }
	/** Pushes automation commands ("solo:4242", "platform:download:x.txt" ...). */
	async cmd(...cmds) { await this.page.evaluate((c) => { (window.__origin_cmds = window.__origin_cmds || []).push(...c); }, cmds); }
	/** Result of the last Platform bridge call of this kind (window.__origin_platform[key]). */
	async platform(key, timeout) {
		await this.page.waitForFunction((k) => window.__origin_platform && window.__origin_platform[k] !== undefined, key, { timeout: timeout || 10000, polling: 50 });
		return this.page.evaluate((k) => window.__origin_platform[k], key);
	}
	async resetPlatform(key) { await this.page.evaluate((k) => { if (window.__origin_platform) { delete window.__origin_platform[k]; } }, key); }
	/** Waits until the service worker is active and controls this page. */
	async waitSW(timeout) {
		await this.page.waitForFunction(() => !!navigator.serviceWorker && !!navigator.serviceWorker.controller, null, { timeout: timeout || 60000, polling: 200 });
	}
	async click(x, y) { await this.page.mouse.click(x, y); }
	async close() { await this.context.close(); }
}

/**
 * Opens the game in a fresh browser context.
 * opts: query ("test=1&..." ; "test=1" is added unless noTest), path ("/solo"), device (Playwright device name),
 *       viewport, permissions, initScript (string or function), ignoreErrors (extra regexes), waitReady (default true),
 *       hash ("#/join/X"), context (storageState / extra newContext options), noTest.
 */
async function openGame(browser, baseUrl, opts) {
	opts = opts || {};
	const ctxOpts = Object.assign({}, opts.device ? device(opts.device) : { viewport: opts.viewport || { width: 1280, height: 720 } }, opts.context || {});
	if (opts.viewport && opts.device) { ctxOpts.viewport = opts.viewport; }
	if (opts.permissions) { ctxOpts.permissions = opts.permissions; }
	const context = await browser.newContext(ctxOpts);
	if (opts.initScript) { await context.addInitScript(opts.initScript); }
	const page = await context.newPage();
	const errors = [];
	const warnings = [];
	const ignore = IGNORED_CONSOLE.concat(opts.ignoreErrors || []);
	page.on('console', (m) => {
		const text = m.text();
		if (m.type() === 'error' || m.type() === 'warning') {
			if (ignore.some((re) => re.test(text))) { warnings.push(text); return; }
			if (m.type() === 'error') { errors.push('console.error: ' + text); } else { warnings.push(text); }
		}
	});
	page.on('pageerror', (e) => errors.push('pageerror: ' + (e && e.message ? e.message : e)));
	page.on('requestfailed', (r) => {
		const f = r.failure();
		if (f && /ERR_ABORTED|ERR_INTERNET_DISCONNECTED/.test(f.errorText) && !opts.strictRequests) { return; }
		errors.push('requestfailed: ' + r.url() + ' ' + (f ? f.errorText : ''));
	});
	const g = new Game(page, context, errors, warnings);
	const q = opts.noTest ? (opts.query || '') : ('test=1' + (opts.query ? '&' + opts.query : ''));
	const url = baseUrl.replace(/\/$/, '') + (opts.path || '/') + (q ? '?' + q : '') + (opts.hash || '');
	g.url = url;
	if (opts.goto !== false) {
		await page.goto(url, { waitUntil: 'domcontentloaded' });
		if (opts.waitReady !== false) { await g.waitReady(opts.readyTimeout); }
	}
	return g;
}

module.exports = { ROOT, sleep, freePort, startStatic, startGameServer, startWsEcho, launchBrowser, openGame, device, devices, chromium, stopProc };
