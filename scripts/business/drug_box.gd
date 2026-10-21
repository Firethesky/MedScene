class_name DrugBox
extends Interactable
## 药盒（M10 · T10.3）
##
## 继承 Interactable 而不是「Node3D + 挂一个交互代理」：
## 药盒本身就是被对准、被按 F 的那个东西，多套一层代理只会让
## 「射线命中的是谁」和「飞走的是谁」变成两个节点，交付时要同步两次。
##
## 模型来源：Drug.model_scene 目前全为 null（M2 的资产精细化没做），
## 这里回退到程序化方块 —— M7 的 docs/DATA.md §9 已把这条挂到 M10 名下。

## 盒体尺寸。唯一来源是 `DrugBoxVisual.SIZE` —— 形似药与药盒必须同尺寸，
## 各写一份常量就是「改一处忘一处」的老路。
const SIZE := DrugBoxVisual.SIZE
## 取药弧线的拱高（米）
const PICK_ARC := 0.30

var drug: Drug
var index: int = 0

## 取药后飞向的暂存区位置。由 station 注入 ——
## 药盒不该知道场景结构（同 M7 的 cabinet_slot 用编号而不是 NodePath）
var staging_pos := Vector3.ZERO
## 取药飞行时长，station 可调（M11 校准节奏）
var flight_time := 0.45

var _taken := false
var _tween: Tween


## 在 add_child 之前调用。index 是处方里的序号，也就是清单行号 ——
## 取药时勾哪一行由它决定，不靠遍历顺序。
func setup(d: Drug, i: int) -> void:
	drug = d
	index = i
	id = StringName("drug_%d" % (i + 1))
	prompt_text = "取药"
	required_step = Director.Step.PICK_DRUGS
	blocked_text = "现在不需要取药"


func _ready() -> void:
	# 先建几何再 super()：Interactable._ready 会遍历子节点采集材质做高亮，
	# 顺序反了就是「盒子上永远不会亮」这种查半天的问题。
	_build_visual()
	on_interact = _on_take
	super()


func is_taken() -> bool:
	return _taken


## 取药（T10.3）：沿弧线飞向暂存区 + 清单打勾。
##
## 打勾走 EventBus 而不是直接调 Director.request(&"pick_done") ——
## 「勾满才推进」是 Director 的规则（FLOW[PICK_DRUGS].accept），
## 药盒自己跳过它，等于把流程规则复制了一份到业务层。
func _on_take(_node: Node) -> void:
	if _taken:
		return
	_taken = true
	# 退出交互不只是 enabled=false —— 还要移出交互层，
	# 否则射线仍会命中它并弹出「现在不需要取药」的提示
	enabled = false
	collision_layer = 0
	# M11：离柜时轻微放大再回弹。静止的盒子直接起飞会像「被擦掉」，
	# 有一个 0.2 s 的形变，视线才跟得上。缩放与位置是两条独立通道，不冲突。
	var pop := create_tween()
	pop.tween_property(self, "scale", Vector3.ONE * 1.12, 0.10).set_ease(Tween.EASE_OUT)
	pop.tween_property(self, "scale", Vector3.ONE, 0.12).set_ease(Tween.EASE_IN)
	_tween = DrugFlight.fly(self, staging_pos, PICK_ARC, flight_time)
	EventBus.checklist_toggled.emit(index, true)


## 之后的两段路程（暂存区 → 扫描区 → 交付区）
##
## 必须先杀掉在飞的补间：两条补间同时写同一个 global_position 时，
## 后结束的那条说了算 —— 表现为「药盒飞到了扫描区又被拽回暂存区」。
## 取药动画还没走完就点了「放入扫描区」时，这个竞态必然出现。
func move_to(target: Vector3, apex: float, duration: float) -> Tween:
	kill_flight()
	_tween = DrugFlight.fly(self, target, apex, duration)
	return _tween


func kill_flight() -> void:
	if _tween != null and _tween.is_valid():
		_tween.kill()
	_tween = null


# -------------------------------------------------------------------- 几何

## 外观由 `DrugBoxVisual` 造（M18 抽出，形似药复用同一份），
## 这里只补上药盒**独有**的那一件：命中体。
##
## 顺序不能反：`Interactable._ready` 会遍历子节点采集材质做高亮，
## 几何必须在 `super()` 之前建好，否则就是「盒子上永远不会亮」这种查半天的问题。
##
## M18 起标签**加规格**（两行、字号 32）。M10 当时只写名称，理由是
## 「1.5 m 外两行字会糊」——那时盒子旁边没有参照物，糊不糊无所谓。
## 现在旁边摆了一盒同药不同规格的形似药，只写名称的话两盒看起来完全一样，
## 「药名与规格核对」这条灰色条目就没有依据了。规格必须两边都写，对比才成立。
##
## M29：字号与排布交给 `DrugBoxVisual.STYLE`，这里不再传数字。
## 药名与规格拆成两个标签（折行 + 独立字号），见 `DrugBoxVisual` 的注释。
func _build_visual() -> void:
	DrugBoxVisual.build(self, drug.name if drug != null else "",
		drug.spec if drug != null else "", index)

	# 命中体比模型大一圈（M5 的代理体思路）：2 m 外仍能稳定对准
	var cs := CollisionShape3D.new()
	cs.name = "Hit"
	var shape := BoxShape3D.new()
	shape.size = SIZE + Vector3(0.05, 0.05, 0.05)
	cs.shape = shape
	add_child(cs)
