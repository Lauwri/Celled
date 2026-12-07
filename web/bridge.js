/* ORIGIN browser bridge: the JavaScript half of src/core/platform.gd.
 * Inlined into index.html by scripts/web_stamp.py. Godot calls these methods through JavaScriptBridge.get_interface()
 * (no eval, so the Content-Security-Policy needs only 'wasm-unsafe-eval'). Results of asynchronous calls return through
 * window.__origin_dispatch(id, ...args), installed by Platform.init(). */
(function () {
	if (window.__originBridge && window.__originBridge.v === 3) { return; }
	var B = { v: 3 };
	function cb(id) {
		if (id && window.__origin_dispatch) {
			try { window.__origin_dispatch.apply(null, arguments); } catch (e) { console.warn('origin bridge callback failed', e); }
		}
	}
	function refocus() { var c = document.getElementById('canvas'); if (c && c.focus) { try { c.focus({ preventScroll: true }); } catch (e) { /* ignore */ } } }
	B.copy = function (text, id) {
		function fallback() {
			var ok = false;
			try {
				var t = document.createElement('textarea');
				t.value = text; t.setAttribute('readonly', '');
				t.style.cssText = 'position:fixed;top:0;left:0;width:1px;height:1px;opacity:0;';
				document.body.appendChild(t); t.focus(); t.select();
				try { t.setSelectionRange(0, text.length); } catch (e) { /* ignore */ }
				ok = document.execCommand('copy');
				document.body.removeChild(t);
			} catch (e) { ok = false; }
			refocus();
			return ok;
		}
		if (navigator.clipboard && navigator.clipboard.writeText) {
			navigator.clipboard.writeText(text).then(function () { cb(id, true, 'clipboard'); }, function () { cb(id, fallback(), 'fallback'); });
		} else {
			cb(id, fallback(), 'fallback');
		}
	};
	B.canShare = function () { return !!navigator.share; };
	B.share = function (title, text, url, id) {
		var data = {};
		if (title) { data.title = title; }
		if (text) { data.text = text; }
		if (url) { data.url = url; }
		if (!navigator.share) { cb(id, 'unsupported'); return; }
		navigator.share(data).then(function () { cb(id, 'shared'); }, function (e) { cb(id, e && e.name === 'AbortError' ? 'cancelled' : 'failed'); });
	};
	B.shareFile = function (title, text, name, mime, b64, id) {
		try {
			var bin = atob(b64), n = bin.length, u8 = new Uint8Array(n);
			for (var i = 0; i < n; i++) { u8[i] = bin.charCodeAt(i); }
			var file = new File([u8], name, { type: mime });
			var data = { files: [file] };
			if (title) { data.title = title; }
			if (text) { data.text = text; }
			if (!navigator.share || !navigator.canShare || !navigator.canShare(data)) { cb(id, 'unsupported'); return; }
			navigator.share(data).then(function () { cb(id, 'shared'); }, function (e) { cb(id, e && e.name === 'AbortError' ? 'cancelled' : 'failed'); });
		} catch (e) { cb(id, 'failed'); }
	};
	B.pickFile = function (accept, maxBytes, id) {
		var done = false;
		var input = document.createElement('input');
		input.type = 'file';
		input.accept = accept;
		input.style.cssText = 'position:fixed;left:-1000px;top:0;opacity:0;';
		function finish(name, err, buf) {
			if (done) { return; }
			done = true;
			if (input.parentNode) { input.parentNode.removeChild(input); }
			refocus();
			cb(id, name, err, buf);
		}
		input.addEventListener('change', function () {
			var f = input.files && input.files[0];
			if (!f) { finish('', 'cancelled', null); return; }
			if (f.size > maxBytes) { finish('', 'too_large', null); return; }
			var r = new FileReader();
			r.onload = function () { finish(f.name, '', r.result); };
			r.onerror = function () { finish('', 'read_failed', null); };
			r.readAsArrayBuffer(f);
		});
		input.addEventListener('cancel', function () { finish('', 'cancelled', null); });
		document.body.appendChild(input);
		input.click();
	};
	B.fullscreenElement = function () { return document.fullscreenElement || document.webkitFullscreenElement || null; };
	B.isFullscreen = function () { return !!B.fullscreenElement(); };
	B.canFullscreen = function () {
		var d = document.documentElement;
		return !!((document.fullscreenEnabled || document.webkitFullscreenEnabled) && (d.requestFullscreen || d.webkitRequestFullscreen));
	};
	B.toggleFullscreen = function () {
		if (!B.canFullscreen()) { return 'unsupported'; }
		try {
			if (B.fullscreenElement()) {
				(document.exitFullscreen || document.webkitExitFullscreen).call(document);
				return 'exited';
			}
			var d = document.documentElement, p = (d.requestFullscreen || d.webkitRequestFullscreen).call(d);
			if (p && p.catch) { p.catch(function () {}); }
			return 'entered';
		} catch (e) { return 'unsupported'; }
	};
	B.persisted = function () {
		if (window.__originPersisted === undefined) {
			window.__originPersisted = false;
			if (navigator.storage && navigator.storage.persisted) {
				navigator.storage.persisted().then(function (p) { window.__originPersisted = !!p; }, function () {});
			}
		}
		return window.__originPersisted === true;
	};
	B.persist = function (id) {
		if (navigator.storage && navigator.storage.persist) {
			navigator.storage.persist().then(function (g) { window.__originPersisted = !!g; cb(id, !!g); }, function () { cb(id, false); });
		} else { cb(id, false); }
	};
	B.estimate = function (id) {
		if (navigator.storage && navigator.storage.estimate) {
			navigator.storage.estimate().then(function (e) { cb(id, e.usage || 0, e.quota || 0); }, function () { cb(id, 0, 0); });
		} else { cb(id, 0, 0); }
	};
	B.install = function (id) {
		var e = window.__originInstallPrompt;
		if (!e || !e.prompt) { cb(id, 'unavailable'); return; }
		window.__originInstallPrompt = null;
		try {
			e.prompt();
			(e.userChoice || Promise.resolve({ outcome: 'dismissed' })).then(function (c) { cb(id, c.outcome || 'dismissed'); }, function () { cb(id, 'dismissed'); });
		} catch (err) { cb(id, 'unavailable'); }
	};
	B.standalone = function () {
		var mm = function (q) { return !!(window.matchMedia && window.matchMedia(q).matches); };
		return mm('(display-mode: standalone)') || mm('(display-mode: fullscreen)') || mm('(display-mode: minimal-ui)') || navigator.standalone === true;
	};
	B.isIOS = function () {
		var ua = navigator.userAgent || '';
		return /iPad|iPhone|iPod/.test(ua) || (navigator.platform === 'MacIntel' && navigator.maxTouchPoints > 1);
	};
	B.onVisibility = function (id) {
		function fire() { cb(id, document.visibilityState !== 'hidden'); }
		document.addEventListener('visibilitychange', fire);
		window.addEventListener('pagehide', function () { cb(id, false); });
		window.addEventListener('pageshow', function () { fire(); });
	};
	B.onOnline = function (id) {
		window.addEventListener('online', function () { cb(id, true); });
		window.addEventListener('offline', function () { cb(id, false); });
	};
	B.location = function () {
		return JSON.stringify({ p: location.pathname, s: location.search, h: location.hash, b: new URL(document.baseURI).pathname, o: location.origin });
	};
	B.setUrl = function (path) {
		try {
			// keep unrelated query parameters (e.g. test=1); route parameters would contradict the new path
			var q = new URLSearchParams(location.search);
			['join', 'genome', 'challenge', 'replay', 'solo', 'play', 'reset-cache'].forEach(function (k) { q.delete(k); });
			var qs = q.toString();
			history.replaceState(history.state, '', path + (qs ? '?' + qs : ''));
			return true;
		} catch (e) { return false; }
	};
	B.insets = function () {
		var s = getComputedStyle(document.documentElement);
		return ['top', 'right', 'bottom', 'left'].map(function (k) { return parseFloat(s.getPropertyValue('--sa-' + k)) || 0; }).join(',');
	};
	B.invoke = function (name) {
		if (typeof B[name] !== 'function') { console.warn('origin bridge: unknown method ' + name); return null; }
		var r = B[name].apply(B, Array.prototype.slice.call(arguments, 1));
		return r === undefined ? null : r;
	};
	B.setDispatcher = function (fn) { window.__origin_dispatch = fn; };
	B.query = function (name) { try { return new URLSearchParams(location.search).get(name) || ''; } catch (e) { return ''; } };
	B.config = function (name) { var v = window[name]; return typeof v === 'string' ? v : ''; };
	B.dpr = function () { return window.devicePixelRatio || 1; };
	B.online = function () { return navigator.onLine !== false; };
	B.visibilityState = function () { return document.visibilityState; };
	B.updateReady = function () { return window.__originUpdateReady === true; };
	B.applyUpdate = function () { if (window.__originApplyUpdate) { window.__originApplyUpdate(); } else { location.reload(); } };
	B.canInstall = function () { return !!window.__originInstallPrompt; };
	B.publish = function (json) { window.__origin_state = JSON.parse(json); };
	B.takeCommands = function () { var c = window.__origin_cmds || []; window.__origin_cmds = []; return JSON.stringify(c); };
	B.report = function (key, json) { (window.__origin_platform = window.__origin_platform || {})[key] = JSON.parse(json); };
	window.__originBridge = B;
})();
