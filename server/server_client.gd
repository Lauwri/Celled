class_name ServerClient
extends RefCounted
## Server-side state of one connection.

var id: int = 0
var peer: NetPeer
var address: String = ""
var secure: bool = false
var connected_at: float = 0.0
var last_rx: float = 0.0
var hello_done: bool = false
var account: Dictionary = {}          # Accounts record (never sent to anyone)
var display_name: String = ""
var hue: float = -1.0
var strikes: float = 0.0
var strike_t: float = 0.0
var buckets: Dictionary = {}          # class -> RateBucket
var login_bucket: RateBucket = null
var hashing: bool = false             # a password job is running for this connection
var closing: bool = false
# lobby / match
var lobby: Lobby = null
var room: MatchRoom = null
var slot: int = -1
# in-match streaming state
var viewer := Snapshot.Viewer.new()
var phase: int = 0
var ev_cursor: int = 0
var inputs: Array = []                # queued [seq, move, bits]
var ack_seq: int = 0
var last_move: Vector2 = Vector2.ZERO
var bw_tokens: float = 0.0
var congested_since: float = -1.0
var last_sent_snapshot: float = -100.0
var snaps_sent: int = 0
var snaps_skipped: int = 0
var bytes_sent: int = 0
var replay_out: Array = []            # pending REPLAY_CHUNK frames
var spectate_id: int = -1


func send(bytes: PackedByteArray) -> bool:
	if peer == null or peer.state != NetPeer.State.OPEN:
		return false
	return peer.send(bytes)


func send_json(type: int, d: Dictionary) -> bool:
	var b: PackedByteArray = Protocol.encode_json(type, d)
	if b.size() > Protocol.MAX_SERVER_FRAME:
		return false
	return send(b)


func notice(text: String, tone: String = "neutral", ctx: String = "") -> void:
	var d: Dictionary = {"text": text, "tone": tone}
	if ctx != "":
		d["ctx"] = ctx
	send_json(Protocol.NOTICE, d)


func is_open() -> bool:
	return peer != null and peer.state == NetPeer.State.OPEN
