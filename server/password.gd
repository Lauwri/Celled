class_name Password
extends RefCounted
## PBKDF2-HMAC-SHA256 password hashing (RFC 8018), built on HMACContext, with a random per-account
## salt and a constant-time comparison. Hashing is CPU heavy: run it on a worker thread.

const MIN_ITERATIONS: int = 60000
const DEFAULT_ITERATIONS: int = 100000
const SALT_BYTES: int = 16


static func random_salt() -> PackedByteArray:
	return Crypto.new().generate_random_bytes(SALT_BYTES)


## Derives a 32-byte key. Pure function (safe on any thread).
static func pbkdf2(password: PackedByteArray, salt: PackedByteArray, iterations: int) -> PackedByteArray:
	var ctx := HMACContext.new()
	var block: PackedByteArray = salt.duplicate()
	block.append_array(PackedByteArray([0, 0, 0, 1]))
	ctx.start(HashingContext.HASH_SHA256, password)
	ctx.update(block)
	var u: PackedByteArray = ctx.finish()
	var t: PackedByteArray = u.duplicate()
	for _i in range(1, maxi(iterations, 1)):
		ctx.start(HashingContext.HASH_SHA256, password)
		ctx.update(u)
		u = ctx.finish()
		t.encode_u64(0, t.decode_u64(0) ^ u.decode_u64(0))
		t.encode_u64(8, t.decode_u64(8) ^ u.decode_u64(8))
		t.encode_u64(16, t.decode_u64(16) ^ u.decode_u64(16))
		t.encode_u64(24, t.decode_u64(24) ^ u.decode_u64(24))
	return t


## Worker-thread entry point: stores the hex hash in out[0].
static func hash_into(out: Array, password: String, salt: PackedByteArray, iterations: int) -> void:
	out[0] = pbkdf2(password.to_utf8_buffer(), salt, iterations).hex_encode()


## Compares two hex strings without early exit.
static func constant_time_equal(a: String, b: String) -> bool:
	var x: PackedByteArray = a.to_utf8_buffer()
	var y: PackedByteArray = b.to_utf8_buffer()
	var diff: int = x.size() ^ y.size()
	for i in mini(x.size(), y.size()):
		diff |= x[i] ^ y[i]
	return diff == 0
