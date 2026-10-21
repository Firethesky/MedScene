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
## 第几个形似药（0 = 右侧那盒，1 = 左侧那盒）。M29 起每味药两盒。
var variant := 0

var _label: Label3D


## 在 add_child 之前调用（与 DrugBox.setup 同形）
func setup(d: Drug, i: int, v: int = 0) -> void:
	drug = d
	index = i
	variant = v


func _ready() -> void:
	var items: Array[Dictionary] = drug.decoy_items() if drug != null else []
	var item: Dictionary = items[variant] if variant < items.size() else {}
	# 样式与药盒完全一致（同一个 `DrugBoxVisual.STYLE`）：两盒必须看起来是同一批货，
	# 差别只在文字上 —— 那才是「拿错」这件事真实的样子。
	_label = DrugBoxVisual.build(self, String(item.get("name", "")),
		String(item.get("spec", "")), index)


# ------------------------------------------------------------------ 对外查询

## 标签全文（含换行）。验收用它断言「药名相同、规格不同」。
##
## M29 起药名与规格是两个标签（折行需要独立字号），所以这里要把两个都拼上 ——
## 只返回 `Name` 会让 verify_m18 的「标签含规格」断言在实现正确时反而失败。
func label_text() -> String:
	if _label == null:
		return ""
	var spec := get_node_or_null("Spec") as Label3D
	if spec == null:
		return _label.text
	return "%s\n%s" % [_label.text, spec.text]


func has_collision() -> bool:
	var stack: Array[Node] = [self]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		if n is CollisionObject3D or n is CollisionShape3D:
			return true
		for c in n.get_children():
			stack.append(c)
	return false
