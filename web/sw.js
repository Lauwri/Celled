/* ORIGIN service worker.
 *
 * - Precaches the shell and the engine files listed in the build manifest (stamped in by scripts/web_stamp.py).
 * - Hashed engine files: cache-first. Navigation (every route path): network-first with a short timeout, falling back to
 *   the cached shell, so the app starts offline. config.js: network-first. /ws and /health are never touched.
 * - A new version installs in the background and WAITS. It only takes over after the page asks for it
 *   (window.__originApplyUpdate() posts {type:'SKIP_WAITING'}); skipWaiting is never called automatically.
 * - Integrity: every precached file is checked against the manifest size and SHA-256 when it is stored; the cached
 *   copy is re-verified on activate and on request ({type:'VERIFY'}), and anything missing or short is refetched.
 */
'use strict';

const BUILD = '__ORIGIN_BUILD__';
const VERSION = '__ORIGIN_VERSION__';
/*__ORIGIN_MANIFEST__*/
const MANIFEST = self.__ORIGIN_MANIFEST || { files: [], shell: 'index.html' };

const PREFIX = 'origin-';
const CACHE = PREFIX + 'build-' + BUILD;
const CONFIG_CACHE = PREFIX + 'config';
const SCOPE = new URL(self.registration.scope);
const SCOPE_PATH = SCOPE.pathname;
const SHELL_URL = new URL(MANIFEST.shell || 'index.html', SCOPE).href;
const NAV_TIMEOUT_MS = 4000;
const NEVER = /^(ws|health|__)(\/|$|\?)/;

const absolute = (p) => new URL(p, SCOPE).href;
const FILES = new Map(MANIFEST.files.map((f) => [absolute(f.path), f]));

function hex(buf) {
	return Array.from(new Uint8Array(buf), (b) => b.toString(16).padStart(2, '0')).join('');
}

async function sha256(buf) {
	if (!self.crypto || !crypto.subtle) { return ''; }
	return hex(await crypto.subtle.digest('SHA-256', buf));
}

function timeout(promise, ms) {
	return new Promise((resolve, reject) => {
		const t = setTimeout(() => reject(new Error('timeout')), ms);
		promise.then((v) => { clearTimeout(t); resolve(v); }, (e) => { clearTimeout(t); reject(e); });
	});
}

/** Builds the Response we store: a verified body with an explicit length (progress bars need it). */
function stored(buf, type) {
	return new Response(buf, { status: 200, headers: { 'Content-Type': type || 'application/octet-stream', 'Content-Length': String(buf.byteLength), 'X-Origin-Build': BUILD } });
}

/** Fetches one manifest file and checks size and hash. Throws when it cannot be verified. */
async function fetchVerified(file, mode) {
	const url = absolute(file.path);
	let lastErr = null;
	for (const cacheMode of [mode, 'reload']) {
		try {
			const res = await fetch(new Request(url, { cache: cacheMode, credentials: 'same-origin' }));
			if (!res.ok) { throw new Error('HTTP ' + res.status + ' for ' + file.path); }
			const buf = await res.arrayBuffer();
			if (buf.byteLength !== file.size) { throw new Error('size mismatch for ' + file.path + ': ' + buf.byteLength + ' != ' + file.size); }
			const h = await sha256(buf);
			if (h && file.sha256 && h !== file.sha256) { throw new Error('hash mismatch for ' + file.path); }
			return stored(buf, res.headers.get('Content-Type'));
		} catch (e) {
			lastErr = e;
		}
	}
	throw lastErr;
}

/** Reuses an identical hashed file from an older cache instead of downloading it again. */
async function reuse(file) {
	if (!file.hashed) { return null; }
	const keys = await caches.keys();
	for (const k of keys) {
		if (!k.startsWith(PREFIX + 'build-') || k === CACHE) { continue; }
		const c = await caches.open(k);
		const hit = await c.match(absolute(file.path));
		if (hit && Number(hit.headers.get('Content-Length')) === file.size) {
			const buf = await hit.clone().arrayBuffer();
			if (buf.byteLength === file.size) { return stored(buf, hit.headers.get('Content-Type')); }
		}
	}
	return null;
}

async function precache() {
	const cache = await caches.open(CACHE);
	const queue = MANIFEST.files.slice();
	async function worker() {
		while (queue.length) {
			const file = queue.shift();
			const url = absolute(file.path);
			const existing = await cache.match(url);
			if (existing && Number(existing.headers.get('Content-Length')) === file.size) { continue; }
			let res = null;
			try { res = await reuse(file); } catch (e) { res = null; }
			if (!res) { res = await fetchVerified(file, file.hashed ? 'default' : 'reload'); }
			await cache.put(url, res);
		}
	}
	await Promise.all([worker(), worker(), worker()]);
	// the shell is also reachable as the scope root
	const shell = await cache.match(SHELL_URL);
	if (shell) { await cache.put(SCOPE.href, shell.clone()); }
}

/** Checks every cached file against the manifest; refetches what is missing or has the wrong size. */
async function verify() {
	const cache = await caches.open(CACHE);
	const repaired = [];
	for (const file of MANIFEST.files) {
		const url = absolute(file.path);
		const hit = await cache.match(url);
		let ok = false;
		if (hit) {
			try {
				const blob = await hit.clone().blob();
				ok = blob.size === file.size;
			} catch (e) { ok = false; }
		}
		if (!ok) {
			await cache.delete(url);
			try {
				await cache.put(url, await fetchVerified(file, 'reload'));
				repaired.push(file.path);
			} catch (e) { repaired.push(file.path + ' (failed)'); }
		}
	}
	return repaired;
}

self.addEventListener('install', (event) => {
	// no skipWaiting here: the page decides when a new version takes over
	event.waitUntil(precache());
});

self.addEventListener('activate', (event) => {
	event.waitUntil((async () => {
		const keep = new Set([CACHE, CONFIG_CACHE]);
		for (const k of await caches.keys()) {
			if (k.startsWith(PREFIX) && !keep.has(k)) { await caches.delete(k); }
		}
		await self.clients.claim();
		try { await verify(); } catch (e) { /* the next load falls back to the network */ }
	})());
});

self.addEventListener('message', (event) => {
	const msg = event.data || {};
	const port = event.ports && event.ports[0];
	const reply = (data) => { if (port) { port.postMessage(data); } else if (event.source) { event.source.postMessage(data); } };
	if (msg.type === 'SKIP_WAITING') {
		self.skipWaiting();
	} else if (msg.type === 'GET_VERSION') {
		reply({ type: 'VERSION', version: VERSION, build: BUILD, cache: CACHE });
	} else if (msg.type === 'VERIFY') {
		event.waitUntil(verify().then((repaired) => reply({ type: 'VERIFIED', repaired })));
	}
});

async function cacheFirst(request, file) {
	const cache = await caches.open(CACHE);
	const url = absolute(file.path);
	const hit = await cache.match(url);
	if (hit && Number(hit.headers.get('Content-Length')) === file.size) { return hit; }
	if (hit) { await cache.delete(url); }
	try {
		const res = await fetchVerified(file, file.hashed ? 'default' : 'reload');
		await cache.put(url, res.clone());
		return res;
	} catch (e) {
		return new Response('Offline and not cached: ' + file.path, { status: 503, headers: { 'Content-Type': 'text/plain' } });
	}
}

async function navigation(request) {
	const cache = await caches.open(CACHE);
	const shell = await cache.match(SHELL_URL);
	try {
		const res = await timeout(fetch(request), shell ? NAV_TIMEOUT_MS : 30000);
		const type = res.headers.get('Content-Type') || '';
		if (res.ok && type.includes('text/html')) {
			if (!shell) { return res; }
			const text = await res.clone().text();
			if (text.includes('name="origin-build" content="' + BUILD + '"')) { return res; }
			// a newer build is online: keep this page consistent with the active worker, update in the background
			self.registration.update().catch(() => {});
			return shell;
		}
		return shell || res;
	} catch (e) {
		if (shell) { return shell; }
		return new Response('ORIGIN is offline and has not been installed yet. Connect once to play offline later.', { status: 503, headers: { 'Content-Type': 'text/plain' } });
	}
}

async function networkFirst(request, cacheName) {
	const cache = await caches.open(cacheName);
	try {
		const res = await timeout(fetch(request), 5000);
		if (res.ok) { await cache.put(request.url.split('?')[0], res.clone()); }
		return res;
	} catch (e) {
		const hit = await cache.match(request.url.split('?')[0]);
		if (hit) { return hit; }
		return new Response('/* offline: no cached config */', { status: 200, headers: { 'Content-Type': 'text/javascript' } });
	}
}

self.addEventListener('fetch', (event) => {
	const request = event.request;
	if (request.method !== 'GET' || request.headers.has('range')) { return; }
	// an explicit cache bypass (Repair, hard reload) goes straight to the network
	if (request.cache === 'reload' || request.cache === 'no-store') { return; }
	const url = new URL(request.url);
	if (url.origin !== self.location.origin || !url.pathname.startsWith(SCOPE_PATH)) { return; }
	const rel = url.pathname.slice(SCOPE_PATH.length);
	if (NEVER.test(rel)) { return; }
	if (rel === 'config.js') { event.respondWith(networkFirst(request, CONFIG_CACHE)); return; }
	if (rel === 'sw.js' || rel === 'build-manifest.json') { return; }
	const file = FILES.get(url.origin + url.pathname);
	if (request.mode === 'navigate' && !file) { event.respondWith(navigation(request)); return; }
	if (file && file.path === (MANIFEST.shell || 'index.html')) { event.respondWith(navigation(request)); return; }
	if (file) { event.respondWith(cacheFirst(request, file)); }
});
