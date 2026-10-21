class_name DrugDecoy
extends Node3D
## 形似药（M18）
##
## 与目标药**同外观、同尺寸、同色条**，摆在同一个格位里，只有标签不同。
## 它存在的意义不是「多放几盒」，是让复盘页的灰色条目「药名与规格核对」
## 有可看见的依据 —— 观众刚刚在柜子上看到过两盒几乎一样的东西。
##
## 三条硬约束：
##   1. **不继承 `Interactable`**。继承它就会被射线命中、被吸附、按 F 弹 toast，
##      等于凭空造出一个错误分支，直接违反需求 §9-4「不进入错误演示」。
##   2. **没有任何碰撞体**。有碰撞会挡住相邻药盒的代理射线，
##      表现为「对准目标药却打不中」。
##   3. **标签必须带规格**。只显示药名的话，0.25 g 与 0.5 g 两盒看起来完全一样，
##      形似药就白摆了 —— 观众看不出「这里本来可以出错」。

var drug: Drug
var index := 0

var _label: Label3D


## 在 add_child 之前调用（与 DrugBox.setup 同形）
func setup(d: Drug, i: int) -> void:
	drug = d
	index = i


func _ready() -> void:
	var item: Dictionary = drug.decoy_item() if drug != null else {}
	# 字号与药盒一致（32）：两盒必须看起来是同一批货，
	# 差别只在文字上 —— 那才是「拿错」这件事真实的样子。
	_label = DrugBoxVisual.build(self, String(item.get("name", "")),
		String(item.get("spec", "")), index, 32)


# ------------------------------------------------------------------ 对外查询

## 标签全文（含换行）。验收用它断言「药名相同、规格不同」。
func label_text() -> String:
	return _label.text if _label != null else ""


func has_collision() -> bool:
	var stack: Array[Node] = [self]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		if n is CollisionObject3D or n is CollisionShape3D:
			return true
		for c in n.get_children():
			stack.append(c)
	return false
