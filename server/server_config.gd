class_name ServerConfig
extends RefCounted
## Server settings. Built from `--key=value` arguments with environment fallbacks. No secrets live
## in the source: the TLS key path and everything else come from the operator.

const VERSION: String = "0.1.0"

var port: int = 24565
var health_port: int = 24566
var health_bind: String = "127.0.0.1"
var bind: String = "*"
var data_dir: String = "user://server"
var production: bool = false
var secure_transport: bool = false      # operator asserts a TLS-terminating proxy fronts every client
var tls_cert: String = ""
var tls_key: String = ""
var max_clients: int = 200
var max_per_address: int = 0
var max_matches: int = 6
var lobby_countdown: float = 15.0
var pbkdf2_iters: int = Password.DEFAULT_ITERATIONS
var reconnect_grace: float = 120.0
var idle_timeout: float = 60.0
var handshake_timeout: float = 5.0
var strike_limit: float = 8.0
var congestion_limit: float = 10.0
var snapshot_buffer_limit: int = 48 * 1024
var bandwidth_bps: float = 64.0 * 1024.0
var mode_opts: Dictionary = {}           # per mode GameMode options (tests use short matches)
var sim_opts: Dictionary = {}
var seed: int = -1                       # fixed match seed (tests); -1 = random


static func from_opts(opts: Dictionary) -> ServerConfig:
	var c := ServerConfig.new()
	c.port = _int(opts, "port", "ORIGIN_PORT", c.port, 1, 65535)
	c.health_port = _int(opts, "health-port", "ORIGIN_HEALTH_PORT", c.health_port, 0, 65535)
	c.health_bind = _str(opts, "health-bind", "ORIGIN_HEALTH_BIND", c.health_bind)
	c.bind = _str(opts, "bind", "ORIGIN_BIND", c.bind)
	c.data_dir = _str(opts, "data", "ORIGIN_DATA_DIR", c.data_dir)
	c.production = _str(opts, "env", "ORIGIN_ENV", "development").to_lower() == "production"
	c.secure_transport = _str(opts, "secure-transport", "ORIGIN_SECURE_TRANSPORT", "0") == "1"
	c.tls_cert = _str(opts, "tls-cert", "ORIGIN_TLS_CERT", "")
	c.tls_key = _str(opts, "tls-key", "ORIGIN_TLS_KEY", "")
	c.max_clients = _int(opts, "max-clients", "ORIGIN_MAX_CLIENTS", c.max_clients, 1, 5000)
	c.max_per_address = _int(opts, "max-per-address", "ORIGIN_MAX_PER_ADDRESS", 0, 0, 5000)
	c.max_matches = _int(opts, "max-matches", "ORIGIN_MAX_MATCHES", c.max_matches, 1, 100)
	c.lobby_countdown = float(_int(opts, "lobby-countdown", "ORIGIN_LOBBY_COUNTDOWN", 15, 1, 600))
	c.pbkdf2_iters = _int(opts, "pbkdf2-iters", "ORIGIN_PBKDF2_ITERS", c.pbkdf2_iters, 1000, 10000000)
	return c


## Returns an error text when the configuration is not allowed to start, "" otherwise.
func validate() -> String:
	if (tls_cert != "") != (tls_key != ""):
		return "TLS needs both ORIGIN_TLS_CERT and ORIGIN_TLS_KEY"
	if production and not has_secure_transport():
		return "production mode needs secure transport: set ORIGIN_SECURE_TRANSPORT=1 behind a TLS proxy, or ORIGIN_TLS_CERT and ORIGIN_TLS_KEY"
	if production and pbkdf2_iters < Password.MIN_ITERATIONS:
		pbkdf2_iters = Password.MIN_ITERATIONS
	return ""


func has_secure_transport() -> bool:
	return secure_transport or (tls_cert != "" and tls_key != "")


## Is this peer address trusted to carry passwords?
func connection_is_secure(address: String) -> bool:
	if has_secure_transport():
		return true
	return not production and Protocol.is_loopback(address)


static func _str(opts: Dictionary, key: String, env: String, default: String) -> String:
	if opts.has(key):
		return String(opts[key])
	var e: String = OS.get_environment(env)
	return e if e != "" else default


static func _int(opts: Dictionary, key: String, env: String, default: int, lo: int, hi: int) -> int:
	var s: String = _str(opts, key, env, "")
	if s == "" or not s.is_valid_int():
		return default
	return clampi(s.to_int(), lo, hi)
