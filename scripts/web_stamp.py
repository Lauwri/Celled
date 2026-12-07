#!/usr/bin/env python3
"""Assembles the deployable web build from a raw Godot web export (stdlib only).

  scripts/web_stamp.py --raw build/web_raw --static web --out build/web

What it does (idempotent, the output directory is rebuilt from scratch):
  * renames the engine files to engine.<hash>.* and the pack to game.<hash>.pck (immutable, long-cache friendly),
  * rewrites index.html: base path, executable / mainPack / fileSizes, build id,
  * copies manifest, icons and the service worker, stamping the build manifest into sw.js,
  * writes build-manifest.json (files, sizes, SHA-256, compressed sizes) and config.js (from the environment),
  * creates .gz and .br copies, reusing a content-addressed cache so unchanged files are not recompressed.

Environment: ORIGIN_SERVER_URL (ws:// or wss://), ORIGIN_PUBLIC_URL, ORIGIN_BASE_PATH, ORIGIN_VERSION,
ORIGIN_BROTLI_QUALITY (0-11, default 11).
"""
import argparse
import gzip
import hashlib
import json
import os
import re
import shutil
import subprocess
import sys

COMPRESSIBLE = (".html", ".js", ".wasm", ".pck", ".json", ".webmanifest", ".svg", ".ico")
ENGINE_EXTS = (".js", ".wasm", ".audio.worklet.js", ".audio.position.worklet.js")


def sha256_file(path):
	h = hashlib.sha256()
	with open(path, "rb") as f:
		for chunk in iter(lambda: f.read(1 << 20), b""):
			h.update(chunk)
	return h.hexdigest()


def sha256_bytes(data):
	return hashlib.sha256(data).hexdigest()


def project_version(root):
	try:
		with open(os.path.join(root, "project.godot"), encoding="utf-8") as f:
			m = re.search(r'^config/version="([^"]+)"', f.read(), re.M)
		return m.group(1) if m else "0.0.0"
	except OSError:
		return "0.0.0"


def brotli_compress(src, dst, quality):
	"""Returns True when a .br was written. Tries the python module, the brotli CLI, then node's zlib."""
	try:
		import brotli  # type: ignore
		with open(src, "rb") as f:
			data = f.read()
		with open(dst, "wb") as f:
			f.write(brotli.compress(data, quality=quality))
		return True
	except ImportError:
		pass
	if shutil.which("brotli"):
		r = subprocess.run(["brotli", "-f", "-q", str(quality), "-o", dst, src], capture_output=True)
		return r.returncode == 0
	if shutil.which("node"):
		js = ("const z=require('zlib'),fs=require('fs');const d=fs.readFileSync(process.argv[1]);"
			"fs.writeFileSync(process.argv[2],z.brotliCompressSync(d,{params:{[z.constants.BROTLI_PARAM_QUALITY]:%d,"
			"[z.constants.BROTLI_PARAM_SIZE_HINT]:d.length}}));" % quality)
		r = subprocess.run(["node", "-e", js, src, dst], capture_output=True)
		return r.returncode == 0
	return False


def compress_all(out, cache_dir, quality, files):
	"""files: manifest entries (with sha256). Writes <file>.gz / <file>.br next to each file; fills entry['gz'/'br']."""
	os.makedirs(cache_dir, exist_ok=True)
	have_br = None
	for e in files:
		path = os.path.join(out, e["path"])
		if not e["path"].endswith(COMPRESSIBLE):
			continue
		with open(path, "rb") as f:
			raw = f.read()
		key = e["sha256"]
		gz_cache = os.path.join(cache_dir, key + ".gz")
		if not os.path.exists(gz_cache):
			with open(gz_cache, "wb") as f:
				f.write(gzip.compress(raw, 9, mtime=0))
		br_cache = os.path.join(cache_dir, "%s.q%d.br" % (key, quality))
		if not os.path.exists(br_cache) and have_br is not False:
			ok = brotli_compress(path, br_cache + ".tmp", quality)
			if ok:
				os.replace(br_cache + ".tmp", br_cache)
			else:
				have_br = False
		for ext, cached in ((".gz", gz_cache), (".br", br_cache)):
			if os.path.exists(cached) and os.path.getsize(cached) < len(raw):
				shutil.copyfile(cached, path + ext)
				e[ext[1:]] = os.path.getsize(cached)
	return have_br is not False


def main():
	ap = argparse.ArgumentParser()
	ap.add_argument("--raw", required=True)
	ap.add_argument("--static", required=True)
	ap.add_argument("--out", required=True)
	ap.add_argument("--version", default=os.environ.get("ORIGIN_VERSION", ""))
	ap.add_argument("--base", default=os.environ.get("ORIGIN_BASE_PATH", "/"))
	ap.add_argument("--build-suffix", default="", help="mixed into the build id (used to fake a new deployment in tests)")
	ap.add_argument("--no-compress", action="store_true")
	a = ap.parse_args()

	root = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
	version = a.version or project_version(root)
	base = a.base if a.base else "/"
	if not base.startswith("/"):
		base = "/" + base
	if not base.endswith("/"):
		base += "/"
	if not re.fullmatch(r"/[A-Za-z0-9._~/-]*", base):
		sys.exit("invalid base path: %r" % base)

	raw, static, out = a.raw, a.static, a.out
	if not os.path.isfile(os.path.join(raw, "index.html")):
		sys.exit("no Godot web export in %s (run the export first)" % raw)
	shutil.rmtree(out, ignore_errors=True)
	os.makedirs(out)

	# ---- engine files (shared hash) and pack
	engine_hash = hashlib.sha256()
	for ext in ENGINE_EXTS:
		src = os.path.join(raw, "index" + ext)
		if not os.path.isfile(src):
			sys.exit("missing %s" % src)
		engine_hash.update(sha256_file(src).encode())
	exe = "engine." + engine_hash.hexdigest()[:10]
	pack_src = os.path.join(raw, "index.pck")
	pack = "game.%s.pck" % sha256_file(pack_src)[:10]
	for ext in ENGINE_EXTS:
		shutil.copyfile(os.path.join(raw, "index" + ext), os.path.join(out, exe + ext))
	shutil.copyfile(pack_src, os.path.join(out, pack))

	# ---- index.html
	with open(os.path.join(raw, "index.html"), encoding="utf-8") as f:
		html = f.read()
	marker = "var CFG = "
	i = html.find(marker)
	if i < 0:
		sys.exit("index.html does not contain the expected '%s' config (is web/shell.html the export shell?)" % marker)
	cfg, end = json.JSONDecoder().raw_decode(html, i + len(marker))
	sizes = cfg.get("fileSizes", {})
	cfg["executable"] = exe
	cfg["mainPack"] = pack
	cfg["fileSizes"] = {
		exe + ".wasm": os.path.getsize(os.path.join(out, exe + ".wasm")),
		pack: os.path.getsize(os.path.join(out, pack)),
	}
	if sizes.get("index.wasm") not in (None, cfg["fileSizes"][exe + ".wasm"]):
		sys.exit("wasm size in export config does not match the file")
	html = html[:i + len(marker)] + json.dumps(cfg, separators=(",", ":")) + html[end:]
	html, n = re.subn(r'<base href="[^"]*">', '<base href="%s">' % base, html, count=1)
	if n != 1:
		sys.exit("<base> tag not found in the shell")
	if "$GODOT_" in html:
		sys.exit("unreplaced $GODOT_ placeholder left in index.html")

	with open(os.path.join(static, "bridge.js"), encoding="utf-8") as f:
		bridge_js = f.read()
	if "</script" in bridge_js.lower():
		sys.exit("bridge.js must not contain a closing script tag")
	if "/*__ORIGIN_BRIDGE__*/" not in html:
		sys.exit("shell has no /*__ORIGIN_BRIDGE__*/ placeholder")
	html = html.replace("/*__ORIGIN_BRIDGE__*/", bridge_js)

	# ---- static files
	for name in ("manifest.webmanifest",):
		shutil.copyfile(os.path.join(static, name), os.path.join(out, name))
	shutil.copytree(os.path.join(static, "icons"), os.path.join(out, "icons"), ignore=shutil.ignore_patterns("*.import", "*.uid", "*.svg.bak"))

	# ---- build id: content of everything except the (not yet stamped) shell itself
	def entry(rel, hashed):
		p = os.path.join(out, rel)
		return {"path": rel, "size": os.path.getsize(p), "sha256": sha256_file(p), "hashed": hashed}

	files = [entry(exe + e, True) for e in ENGINE_EXTS] + [entry(pack, True), entry("manifest.webmanifest", False)]
	for fn in sorted(os.listdir(os.path.join(out, "icons"))):
		files.append(entry("icons/" + fn, False))
	with open(os.path.join(static, "sw.js"), encoding="utf-8") as f:
		sw_tpl = f.read()
	ident = json.dumps([[e["path"], e["sha256"]] for e in files] + [sha256_bytes(html.encode()), sha256_bytes(sw_tpl.encode()), version, base, a.build_suffix])
	build = sha256_bytes(ident.encode())[:12]
	html = html.replace('name="origin-build" content="dev"', 'name="origin-build" content="%s"' % build)
	with open(os.path.join(out, "index.html"), "w", encoding="utf-8") as f:
		f.write(html)
	files.insert(0, entry("index.html", False))

	manifest = {"name": "ORIGIN", "version": version, "build": build, "base": base, "shell": "index.html", "files": files}
	sw = sw_tpl.replace("__ORIGIN_BUILD__", build).replace("__ORIGIN_VERSION__", version)
	sw = sw.replace("/*__ORIGIN_MANIFEST__*/", "self.__ORIGIN_MANIFEST = " + json.dumps({"shell": "index.html", "files": files}, separators=(",", ":")) + ";")
	with open(os.path.join(out, "sw.js"), "w", encoding="utf-8") as f:
		f.write(sw)

	# ---- config.js from the environment
	lines = ["/* generated by scripts/web_stamp.py from the environment; safe to overwrite on a running deployment */"]
	srv = os.environ.get("ORIGIN_SERVER_URL", "").strip()
	if srv:
		if not re.fullmatch(r"wss?://[A-Za-z0-9.\-\[\]:]+(/[A-Za-z0-9._~/%-]*)?", srv):
			sys.exit("ORIGIN_SERVER_URL must look like wss://host[:port][/path]: %r" % srv)
		lines.append("window.ORIGIN_SERVER_URL = %s;" % json.dumps(srv))
	pub = os.environ.get("ORIGIN_PUBLIC_URL", "").strip()
	if pub:
		if not re.fullmatch(r"https?://[A-Za-z0-9.\-\[\]:]+(/[A-Za-z0-9._~/-]*)?", pub):
			sys.exit("ORIGIN_PUBLIC_URL must look like https://host[/path]: %r" % pub)
		lines.append("window.ORIGIN_PUBLIC_URL = %s;" % json.dumps(pub))
	with open(os.path.join(out, "config.js"), "w", encoding="utf-8") as f:
		f.write("\n".join(lines) + "\n")

	# ---- compression (after every file is final)
	allfiles = list(files)
	for extra in ("sw.js", "config.js"):
		allfiles.append(entry(extra, False))
	have_br = True
	if not a.no_compress:
		quality = int(os.environ.get("ORIGIN_BROTLI_QUALITY", "11"))
		have_br = compress_all(out, os.path.join(os.path.dirname(os.path.abspath(out)), ".cache", "compress"), quality, allfiles)
	manifest["files"] = files
	manifest["extra"] = [e for e in allfiles if e["path"] in ("sw.js", "config.js")]
	for e in manifest["extra"]:
		e.pop("hashed", None)
	manifest["brotli"] = bool(have_br) and not a.no_compress
	manifest["totals"] = {
		"raw": sum(e["size"] for e in allfiles),
		"gzip": sum(e.get("gz", e["size"]) for e in allfiles),
		"brotli": sum(e.get("br", e.get("gz", e["size"])) for e in allfiles) if manifest["brotli"] else None,
	}
	with open(os.path.join(out, "build-manifest.json"), "w", encoding="utf-8") as f:
		json.dump(manifest, f, indent=1)
		f.write("\n")

	# ---- report
	print("ORIGIN web build %s (build %s) base %s -> %s" % (version, build, base, out))
	print("%-44s %12s %12s %12s" % ("file", "raw", "gzip", "brotli"))
	for e in allfiles:
		print("%-44s %12d %12s %12s" % (e["path"], e["size"], e.get("gz", "-"), e.get("br", "-")))
	t = manifest["totals"]
	print("%-44s %12d %12d %12s" % ("TOTAL (precached set + sw.js + config.js)", t["raw"], t["gzip"], t["brotli"] if t["brotli"] is not None else "n/a"))
	if not manifest["brotli"] and not a.no_compress:
		print("note: no brotli encoder found (python 'brotli', the brotli CLI or node); only .gz files were written")


if __name__ == "__main__":
	main()
