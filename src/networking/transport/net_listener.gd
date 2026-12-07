class_name NetListener
extends RefCounted
## Abstract acceptor of incoming NetPeer connections.

var max_connections: int = 256
var max_per_address: int = 0     # 0 = unlimited (behind a proxy every peer shares one address)


func listen(_port: int, _bind_address: String = "*") -> Error:
	return ERR_UNAVAILABLE


func poll() -> void:
	pass


## The next accepted connection, or null.
func take_connection() -> NetPeer:
	return null


func connection_count() -> int:
	return 0


func stop() -> void:
	pass
