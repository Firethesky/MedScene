class_name DrugDecoy
extends DrugBox
## 形似药（M18；M25 起可取）
##
## 与目标药**同外观、同尺寸、同色条**，摆在同一个格位里，只有标签不同。
##
## **M25 推翻了 M18 的一条硬约束**：V2 的形似药刻意不继承 `Interactable`，
## 理由是「不制造错误分支」。第三轮的需求 §4.2 / §6.4 明确要求它可取 ——
## 错误必须是玩家真的能犯的，否则复盘里的红条「取错药」只是剧本。
##
## 处置是「同一份视觉 + 同一套契约」：
##   - 继承 `DrugBox`，只覆盖 `_visual_texts()` 与 `setup()` 的 id；
##   - 取药 / 飞行 / 放回 / 事实分流全部走父类，一处实现；
##   - `is_decoy = true` 是唯一的分叉点，事实由父类在 `_take()` 里分流。
##
## 保留的两条约束：
##   1. **标签必须带规格**。只显示药名的话，0.25 g 与 0.5 g 两盒看起来完全一样，
##      形似药就白摆了 —— 观众看不出「这里本来可以出错」。
##   2. **色条必须与真药完全相同**（`DrugBoxVisual.build` 传同一个 `index`）。


## 在 add_child 之前调用（与 `DrugBox.setup` 同形）
func setup(d: Drug, i: int, v: int = 0) -> void:
	super(d, i)
	is_decoy = true
	variant = v
	id = StringName("decoy_%d_%d" % [i + 1, v + 1])
	blocked_text = "现在不需要取药"


func _visual_texts() -> Dictionary:
	var items: Array[Dictionary] = drug.decoy_items() if drug != null else []
	if variant < items.size():
		return items[variant]
	return {"name": "", "spec": ""}
