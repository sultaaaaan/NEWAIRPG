class_name InventoryEntry
extends RefCounted
## Runtime-экземпляр предмета в инвентаре: uid, количество и текущее качество.
## ItemData общий и не мутируется; качество и надетость принадлежат только этому экземпляру.


var uid: int = 0
var item: ItemData = null
var quantity: int = 1
var quality: int = 0


func slots_used() -> int:
	if item == null:
		return 0
	return item.slots_cost(quantity)


func has_quality() -> bool:
	return item != null and item.has_quality()
