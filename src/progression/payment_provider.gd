class_name PaymentProvider
extends RefCounted
## Boundary between monetisation and gameplay. The default provider is disabled: no purchases exist.


static func current() -> PaymentProvider:
	return PaymentProvider.new()


func is_available() -> bool:
	return false


func provider_name() -> String:
	return "none"


func list_products() -> Array:
	return []


func purchase(_product_id: String) -> Dictionary:
	return {"ok": false, "error": "Purchases are disabled: no payment provider configured."}
