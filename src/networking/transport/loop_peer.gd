class_name LoopPeer
extends NetPeer
## In-memory connection end for tests. A pair is created by LoopListener.connect_client().
## `latency` delays delivery by that many poll() calls of the receiver. While `stalled` is true
## nothing is delivered and the queued bytes show up in buffered(): this simulates a congested
## link (the same way a real socket reports its outbound buffer). `fake_buffered` adds a constant.

var other: LoopPeer = null
var latency: int = 0
var stalled: bool = false
var fake_buffered: int = 0
var sent_count: int = 0
var sent_bytes: int = 0
var max_message: int = 1 << 20
var _inbox: Array = []           # [ready_tick, bytes]
var _outq: Array = []            # messages held back while stalled
var _tick: int = 0


static func pair(address_a: String = "127.0.0.1", address_b: String = "127.0.0.1") -> Array:
	var a := LoopPeer.new()
	var b := LoopPeer.new()
	a.other = b
	b.other = a
	a.remote_address = address_b
	b.remote_address = address_a
	a.state = NetPeer.State.OPEN
	b.state = NetPeer.State.OPEN
	return [a, b]


func poll() -> void:
	_tick += 1
	if other != null and other.state == NetPeer.State.CLOSED and state == NetPeer.State.OPEN and _inbox.is_empty():
		state = NetPeer.State.CLOSED
		close_code = other.close_code
		close_reason = other.close_reason
	if not stalled and not _outq.is_empty() and other != null:
		for m in _outq:
			other._deliver(m)
		_outq.clear()


func _deliver(bytes: PackedByteArray) -> void:
	_inbox.append([_tick + latency, bytes])


func send(bytes: PackedByteArray) -> bool:
	if state != NetPeer.State.OPEN or other == null or other.state == NetPeer.State.CLOSED or bytes.size() > max_message:
		return false
	sent_count += 1
	sent_bytes += bytes.size()
	if stalled:
		_outq.append(bytes)
	else:
		other._deliver(bytes)
	return true


func recv() -> Array[PackedByteArray]:
	var out: Array[PackedByteArray] = []
	var keep: Array = []
	for m in _inbox:
		if int(m[0]) <= _tick:
			out.append(m[1])
		else:
			keep.append(m)
	_inbox = keep
	return out


func buffered() -> int:
	var n: int = fake_buffered
	for m in _outq:
		n += (m as PackedByteArray).size()
	return n


func close(code: int = 1000, reason: String = "") -> void:
	if state == NetPeer.State.CLOSED:
		return
	state = NetPeer.State.CLOSED
	close_code = code
	close_reason = reason
	if other != null:
		other.close_code = code
		other.close_reason = reason
