class_name Accounts
extends RefCounted
## Account storage (single JSON file via Store). Only hashes are stored: the SHA-256 of the session
## token and a salted PBKDF2 hash of the password. Raw tokens and passwords never touch the disk.

const FILE: String = "accounts.json"
const VERSION: int = 1
const GUEST_TTL: int = 30 * 86400
const MAX_ACCOUNTS: int = 100000

var accounts: Dictionary = {}        # id -> record
var _by_token: Dictionary = {}       # token hash -> id
var _by_name: Dictionary = {}        # lower-case registered name -> id
var dirty: bool = false
var _last_save: float = -100.0


func load_file() -> void:
	var r: Dictionary = Store.load_json(FILE, VERSION)
	accounts = {}
	if r["ok"]:
		var d: Dictionary = r["data"].get("accounts", {})
		for id in d:
			if d[id] is Dictionary:
				accounts[String(id)] = d[id]
	_reindex()
	_prune()


func _reindex() -> void:
	_by_token.clear()
	_by_name.clear()
	for id in accounts:
		var rec: Dictionary = accounts[id]
		if String(rec.get("th", "")) != "":
			_by_token[rec["th"]] = id
		if not bool(rec.get("guest", true)):
			_by_name[String(rec["key"])] = id


func _prune() -> void:
	var now: int = int(Time.get_unix_time_from_system())
	var drop: Array = []
	for id in accounts:
		var rec: Dictionary = accounts[id]
		if bool(rec.get("guest", true)) and now - int(rec.get("seen", now)) > GUEST_TTL:
			drop.append(id)
	for id in drop:
		remove(id)


func save_if_due(now: float, force: bool = false) -> void:
	if not dirty:
		return
	if not force and now - _last_save < 5.0:
		return
	_last_save = now
	dirty = false
	if not Store.save_json(FILE, {"accounts": accounts}, VERSION):
		push_warning("accounts: could not save")
		dirty = true


static func hash_token(token: String) -> String:
	return token.sha256_text()


static func new_token() -> String:
	return Crypto.new().generate_random_bytes(32).hex_encode()


static func valid_token_format(t: String) -> bool:
	if t.length() != 64:
		return false
	for i in 64:
		var c: int = t.unicode_at(i)
		if not ((c >= 48 and c <= 57) or (c >= 97 and c <= 102)):
			return false
	return true


## New guest account. Returns [record, raw token]. The raw token is only ever handed to the client.
func create_guest() -> Array:
	if accounts.size() >= MAX_ACCOUNTS:
		_prune()
	var id: String = Crypto.new().generate_random_bytes(8).hex_encode()
	var token: String = new_token()
	var rec: Dictionary = {"id": id, "guest": true, "name": "", "key": "", "th": hash_token(token), "salt": "", "pw": "", "iters": 0,
		"created": int(Time.get_unix_time_from_system()), "seen": int(Time.get_unix_time_from_system())}
	accounts[id] = rec
	_by_token[rec["th"]] = id
	dirty = true
	return [rec, token]


func find_by_token(token: String) -> Variant:
	if not valid_token_format(token):
		return null
	var id: Variant = _by_token.get(hash_token(token))
	return accounts.get(id) if id != null else null


func find_registered(pname: String) -> Variant:
	var id: Variant = _by_name.get(pname.to_lower())
	return accounts.get(id) if id != null else null


func name_taken(pname: String) -> bool:
	return _by_name.has(pname.to_lower())


## Issues a fresh token for the account and invalidates the old one. Returns the raw token.
func rotate_token(rec: Dictionary) -> String:
	_by_token.erase(String(rec.get("th", "")))
	var token: String = new_token()
	rec["th"] = hash_token(token)
	_by_token[rec["th"]] = rec["id"]
	dirty = true
	return token


func revoke_token(rec: Dictionary) -> void:
	_by_token.erase(String(rec.get("th", "")))
	rec["th"] = ""
	dirty = true


func make_registered(rec: Dictionary, pname: String, salt_hex: String, pw_hex: String, iters: int) -> void:
	rec["guest"] = false
	rec["name"] = pname
	rec["key"] = pname.to_lower()
	rec["salt"] = salt_hex
	rec["pw"] = pw_hex
	rec["iters"] = iters
	_by_name[rec["key"]] = rec["id"]
	dirty = true


func touch(rec: Dictionary) -> void:
	var now: int = int(Time.get_unix_time_from_system())
	if now - int(rec.get("seen", 0)) > 3600:
		rec["seen"] = now
		dirty = true


func remove(id: String) -> void:
	var rec: Dictionary = accounts.get(id, {})
	if rec.is_empty():
		return
	_by_token.erase(String(rec.get("th", "")))
	if not bool(rec.get("guest", true)):
		_by_name.erase(String(rec.get("key", "")))
	accounts.erase(id)
	dirty = true
