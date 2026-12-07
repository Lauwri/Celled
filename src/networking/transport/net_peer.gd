class_name NetPeer
extends RefCounted
## Abstract message connection: ordered, reliable, binary messages. Nothing above the transport
## layer knows which implementation (WebSocket, in-memory loop, ...) is behind it.

enum State { CONNECTING, OPEN, CLOSED }

var state: int = State.CONNECTING
var remote_address: String = ""
var close_reason: String = ""
var close_code: int = 0


## Pumps the underlying socket. Call once per frame.
func poll() -> void:
	pass


## Queues one binary message. Returns false when it could not be queued.
func send(_bytes: PackedByteArray) -> bool:
	return false


## Messages received since the last call.
func recv() -> Array[PackedByteArray]:
	return []


## Bytes waiting in the outbound buffer (what the other side has not consumed yet).
func buffered() -> int:
	return 0


func close(_code: int = 1000, _reason: String = "") -> void:
	state = State.CLOSED


func is_open() -> bool:
	return state == State.OPEN
