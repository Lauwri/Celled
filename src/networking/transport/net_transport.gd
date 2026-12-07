class_name NetTransport
extends RefCounted
## Factory for client connections: the only place that chooses the concrete transport.


## Opens a connection to `url` (ws:// or wss://). Returns null for an unusable address.
static func connect_client(url: String) -> NetPeer:
	return WsPeer.connect_to_url(url)
