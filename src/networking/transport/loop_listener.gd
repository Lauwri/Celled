class_name LoopListener
extends NetListener
## In-memory listener for tests: connect_client() returns the client end of a new LoopPeer pair.

var _pending: Array[LoopPeer] = []
var _live: Array[LoopPeer] = []
var listening: bool = false


func listen(_port: int, _bind_address: String = "*") -> Error:
	listening = true
	return OK


## Creates a connection. `address` is what the server sees as the peer address.
func connect_client(address: String = "127.0.0.1") -> LoopPeer:
	var p: Array = LoopPeer.pair(address, "server")
	var client: LoopPeer = p[0]
	var server_end: LoopPeer = p[1]
	_prune()
	if not listening or _live.size() >= max_connections or _count_address(address) >= (max_per_address if max_per_address > 0 else 1 << 30):
		server_end.close(1013, "full")
		client.state = NetPeer.State.CLOSED
		client.close_reason = "full"
		return client
	_pending.append(server_end)
	_live.append(server_end)
	return client


func _count_address(address: String) -> int:
	var n: int = 0
	for p in _live:
		if p.remote_address == address:
			n += 1
	return n


func _prune() -> void:
	var keep: Array[LoopPeer] = []
	for p in _live:
		if p.state != NetPeer.State.CLOSED:
			keep.append(p)
	_live = keep


func poll() -> void:
	_prune()


func take_connection() -> NetPeer:
	if _pending.is_empty():
		return null
	return _pending.pop_front()


func connection_count() -> int:
	_prune()
	return _live.size()


func stop() -> void:
	listening = false
	for p in _live:
		p.close(1001, "server stopping")
	_live.clear()
	_pending.clear()
