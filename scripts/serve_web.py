#!/usr/bin/env python3
"""Tiny static server for the ORIGIN web build (development and browser tests; stdlib only).

  scripts/serve_web.py [--dir build/web] [--port 8080] [--bind 127.0.0.1] [--alt-dir DIR] [--base /prefix/] [--throttle-kbps N]

* correct MIME types (application/wasm, application/manifest+json ...)
* precompressed assets: serves <file>.br / <file>.gz when the client accepts them
* SPA fallback: /, /play, /solo, /join/X, /genome/X, /challenge/X, /replay/X return index.html
* Cache-Control: no-cache for index.html, sw.js, config.js, manifest, build-manifest.json and the routes; immutable for engine.* / game.*
* --alt-dir: a second build that can be switched in at runtime (GET /__origin/switch?to=alt|main) to simulate deploying a new version
* GET /__origin/status, /__origin/log (request log, JSON), POST/GET /__origin/clear-log
"""
import argparse
import json
import mimetypes
import os
import re
import sys
import threading
import time
from http import HTTPStatus
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, unquote, urlsplit

MIME = {
	".html": "text/html; charset=utf-8", ".js": "text/javascript; charset=utf-8", ".mjs": "text/javascript; charset=utf-8",
	".wasm": "application/wasm", ".pck": "application/octet-stream", ".json": "application/json",
	".webmanifest": "application/manifest+json", ".png": "image/png", ".ico": "image/x-icon", ".svg": "image/svg+xml",
	".css": "text/css; charset=utf-8", ".txt": "text/plain; charset=utf-8", ".map": "application/json",
}
ROUTE_RE = re.compile(r"^/?(|index\.html|play|solo|(join|genome|challenge|replay)/[^/]*)/?$")
NO_CACHE = ("index.html", "sw.js", "config.js", "manifest.webmanifest", "build-manifest.json")
IMMUTABLE_RE = re.compile(r"^(engine|game)\.[0-9a-f]{6,}")


class State:
	def __init__(self, main, alt, base, throttle):
		self.dirs = {"main": os.path.abspath(main), "alt": os.path.abspath(alt) if alt else None}
		self.active = "main"
		self.base = base
		self.throttle = throttle
		self.log = []
		self.lock = threading.Lock()

	@property
	def root(self):
		return self.dirs[self.active]


class Handler(BaseHTTPRequestHandler):
	server_version = "origin-dev"
	protocol_version = "HTTP/1.1"
	state: State = None  # set in main()

	def log_message(self, fmt, *args):
		if os.environ.get("ORIGIN_SERVE_VERBOSE"):
			sys.stderr.write("%s - %s\n" % (self.address_string(), fmt % args))

	def _json(self, obj, code=200):
		body = json.dumps(obj).encode()
		self.send_response(code)
		self.send_header("Content-Type", "application/json")
		self.send_header("Content-Length", str(len(body)))
		self.send_header("Cache-Control", "no-store")
		self.end_headers()
		if self.command != "HEAD":
			self.wfile.write(body)

	def do_HEAD(self):
		self.do_GET()

	def do_POST(self):
		self.do_GET()

	def do_GET(self):
		st = self.state
		url = urlsplit(self.path)
		path = unquote(url.path)
		if path.startswith("/__origin/"):
			return self._control(path, parse_qs(url.query))
		if st.base != "/":
			if not path.startswith(st.base) and path + "/" != st.base:
				return self._send_error(404)
			path = "/" + path[len(st.base):]
		with st.lock:
			st.log.append({"t": round(time.time(), 3), "path": url.path, "enc": self.headers.get("Accept-Encoding", ""), "dir": st.active})
			del st.log[:-2000]
		rel = path.lstrip("/")
		if ".." in rel.split("/"):
			return self._send_error(400)
		full = os.path.join(st.root, rel)
		if rel == "" or not os.path.isfile(full):
			if ROUTE_RE.match(path):
				rel, full = "index.html", os.path.join(st.root, "index.html")
			else:
				return self._send_error(404)
		if not os.path.isfile(full):
			return self._send_error(404)
		self._serve_file(rel, full)

	def _control(self, path, q):
		st = self.state
		if path == "/__origin/switch":
			to = (q.get("to") or ["main"])[0]
			if to not in st.dirs or st.dirs[to] is None:
				return self._json({"error": "unknown target"}, 400)
			st.active = to
			return self._json({"active": to, "dir": st.root})
		if path == "/__origin/status":
			return self._json({"active": st.active, "dirs": st.dirs, "base": st.base})
		if path == "/__origin/log":
			with st.lock:
				return self._json(list(st.log))
		if path == "/__origin/clear-log":
			with st.lock:
				st.log.clear()
			return self._json({"ok": True})
		return self._send_error(404)

	def _send_error(self, code):
		body = (HTTPStatus(code).phrase + "\n").encode()
		self.send_response(code)
		self.send_header("Content-Type", "text/plain; charset=utf-8")
		self.send_header("Content-Length", str(len(body)))
		self.send_header("Cache-Control", "no-store")
		self.end_headers()
		if self.command != "HEAD":
			self.wfile.write(body)

	def _serve_file(self, rel, full):
		ext = os.path.splitext(rel)[1].lower()
		ctype = MIME.get(ext) or mimetypes.guess_type(rel)[0] or "application/octet-stream"
		accept = self.headers.get("Accept-Encoding", "")
		accepted = {t.split(";")[0].strip() for t in accept.split(",")}
		enc = None
		send = full
		if ext in (".html", ".js", ".wasm", ".pck", ".json", ".webmanifest", ".svg", ".ico"):
			for cand, suffix in (("br", ".br"), ("gzip", ".gz")):
				if cand in accepted and os.path.isfile(full + suffix):
					enc, send = cand, full + suffix
					break
		stt = os.stat(send)
		etag = '"%x-%x%s"' % (stt.st_mtime_ns // 1000, stt.st_size, "-" + enc if enc else "")
		name = os.path.basename(rel)
		if self.headers.get("If-None-Match") == etag:
			self.send_response(304)
			self.send_header("ETag", etag)
			self.send_header("Cache-Control", self._cache_control(name, rel))
			self.end_headers()
			return
		self.send_response(200)
		self.send_header("Content-Type", ctype)
		self.send_header("Content-Length", str(stt.st_size))
		self.send_header("ETag", etag)
		self.send_header("Cache-Control", self._cache_control(name, rel))
		self.send_header("Vary", "Accept-Encoding")
		self.send_header("X-Content-Type-Options", "nosniff")
		if enc:
			self.send_header("Content-Encoding", enc)
		if name == "sw.js":
			self.send_header("Service-Worker-Allowed", self.state.base)
		self.end_headers()
		if self.command == "HEAD":
			return
		rate = self.state.throttle * 1024 if self.state.throttle else 0
		chunk = 65536 if not rate else max(2048, int(rate / 20))
		try:
			with open(send, "rb") as f:
				while True:
					data = f.read(chunk)
					if not data:
						break
					self.wfile.write(data)
					if rate:
						time.sleep(len(data) / rate)
		except (BrokenPipeError, ConnectionResetError):
			pass

	@staticmethod
	def _cache_control(name, rel):
		if IMMUTABLE_RE.match(name):
			return "public, max-age=31536000, immutable"
		if name in NO_CACHE or ROUTE_RE.match("/" + rel) and not rel.startswith("icons/"):
			return "no-cache"
		return "public, max-age=3600"


def main():
	ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
	ap.add_argument("--dir", default="build/web")
	ap.add_argument("--alt-dir", default="")
	ap.add_argument("--port", type=int, default=int(os.environ.get("ORIGIN_WEB_PORT", "8080")))
	ap.add_argument("--bind", default="127.0.0.1")
	ap.add_argument("--base", default="/", help="serve under this URL prefix (tests the configurable base path)")
	ap.add_argument("--throttle-kbps", type=int, default=0, help="limit the download rate (makes loading progress observable)")
	a = ap.parse_args()
	base = a.base if a.base.endswith("/") else a.base + "/"
	if not os.path.isdir(a.dir):
		sys.exit("directory not found: %s (run scripts/export_web.sh first)" % a.dir)
	Handler.state = State(a.dir, a.alt_dir or None, base, a.throttle_kbps)
	srv = ThreadingHTTPServer((a.bind, a.port), Handler)
	srv.daemon_threads = True
	print("serving %s on http://%s:%d%s" % (os.path.abspath(a.dir), a.bind, srv.server_address[1], base), flush=True)
	try:
		srv.serve_forever()
	except KeyboardInterrupt:
		pass


if __name__ == "__main__":
	main()
