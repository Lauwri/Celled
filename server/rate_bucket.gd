class_name RateBucket
extends RefCounted
## Token bucket. `take()` returns false when the caller is over its rate.

var rate: float = 1.0        # tokens per second
var capacity: float = 1.0
var tokens: float = 1.0
var _t: float = 0.0


static func make(p_rate: float, p_capacity: float, now: float) -> RateBucket:
	var b := RateBucket.new()
	b.rate = p_rate
	b.capacity = p_capacity
	b.tokens = p_capacity
	b._t = now
	return b


func refill(now: float) -> void:
	tokens = minf(capacity, tokens + maxf(now - _t, 0.0) * rate)
	_t = now


func take(now: float, cost: float = 1.0) -> bool:
	refill(now)
	if tokens < cost:
		return false
	tokens -= cost
	return true
