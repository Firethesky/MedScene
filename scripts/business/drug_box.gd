class_name DrugBox
extends Interactable
## 药盒（M10 · T10.3；M25 起形似药是它的子类）
##
## 继承 Interactable 而不是「Node3D + 挂一个交互代理」：
## 药盒本身就是被对准、被按 F 的那个东西，多套一层代理只会让
## 「射线命中的是谁」和「飞走的是谁」变成两个节点，交付时要同步两次。
##
## 模型来源：Drug.model_scene 目前全为 null（M2 的资产精细化没做），
## 这里回退到程序化方块 —— M7 的 docs/DATA.md §9 已把这条挂到 M10 名下。
##
## **M25 把「取药 / 放回」收敛到本文件**，因为形似药现在是它的子类：
##   `DrugDecoy` 只覆盖 `_visual_texts()` 与 `setup()` 的 id，
##   取药、飞行、放回、清单、事实全部走同一条代码路径。
##   两套实现是这类改动最容易出事的地方 —— 「真药能放回、形似药不能」
##   这种半坏状态在演示现场才被发现。

## 盒体尺寸。唯一来源是 `DrugBoxVisual.SIZE` —— 形似药与药盒必须同尺寸，
## 各写一份常量就是「改一处忘一处」的老路。
const SIZE := DrugBoxVisual.SIZE
## 取药弧线的拱高（米）
const PICK_ARC := 0.30
## 放回弧线的拱高（米）。比取药低：回柜是「放回去」，不是「递过去」
const RETURN_ARC := 0.20

var drug: Drug
## 处方里的序号（0 起）。清单行号、格位分配都用它
var index: int = 0
## 是否形似药（M25）。取药事实由它分流：真药进 `picked_correct`，形似药记 `picked_wrong`
var is_decoy := false
## 第几个形似药（0 / 1）。只有形似药有值
var variant := 0

## 取药后飞向的暂存区位置。由 station 注入 ——
## 药盒不该知道场景结构（同 M7 的 cabinet_slot 用编号而不是 NodePath）
var staging_pos := Vector3.ZERO
## 回柜目标（放回时飞回这里）。由 station 在摆好之后写入
var cabinet_pos := Vector3.ZERO
## 取药飞行时长，station 可调（M11 校准节奏）
var flight_time := 0.45

var _taken := false
## 已落在暂存区：此时按 F 是「放回柜台」而不是「取药」
var _staged := false
## 正在飞回柜台的途中
var _returning := false
var _tween: Tween
var _name_label: Label3D


## 在 add_child 之前调用。index 是处方里的序号，也就是清单行号 ——
## 取药时勾哪一行由它决定，不靠遍历顺序。
func setup(d: Drug, i: int) -> void:
	drug = d
	index = i
	id = StringName("drug_%d" % (i + 1))
	prompt_text = "取药"
	required_step = Director.Step.PICK
	blocked_text = "现在不需要取药"


func _ready() -> void:
	# 先建几何再 super()：Interactable._ready 会遍历子节点采集材质做高亮，
	# 顺序反了就是「盒子上永远不会亮」这种查半天的问题。
	_build_visual()
	super()


# ------------------------------------------------------------------ 状态

func is_taken() -> bool:
	return _taken


func is_staged() -> bool:
	return _staged


func is_returning() -> bool:
	return _returning


## 是否还能被取（柜上、未在飞）。步骤指引用它筛「下一盒」
func is_available_box() -> bool:
	return not _taken and not _returning


## 盒面文字全文（含换行）。验收用它断言「形似药与真药的名称 / 规格都对得上」。
##
## 名字不能叫 `label_text`：`Interactable` 已经有同名字段（3D 名称标签的文案），
## 同名的函数与属性在 GDScript 里直接编译不过（实测报
## 「Member "label_text" is not a function」，且错误会冒泡到所有引用 DrugBox 的脚本）
func box_label_text() -> String:
	if _name_label == null:
		return ""
	var spec := get_node_or_null("Spec") as Label3D
	if spec == null:
		return _name_label.text
	return "%s\n%s" % [_name_label.text, spec.text]


## 盒面文字。形似药覆盖这一处即可复用全部构造逻辑
func _visual_texts() -> Dictionary:
	return {
		"name": drug.name if drug != null else "",
		"spec": drug.spec if drug != null else "",
	}


# ------------------------------------------------------------------ 交互

## 同一个物件两种语义（M25）：
##   柜上的盒子 → 取药
##   暂存区的盒子 → 放回柜台（`return_drug`，步骤不倒退）
##
## 不做成两个物件（比如暂存区另建一个「退回筐」）：需求 §6.4 要的是
## 「点那盒错药放回去」，载体就是盒子本身。台面已经有 5 件设备 + 16 件道具，
## 再加一个退回筐会变成第 6 个交互物。
func _on_interact() -> void:
	if _staged:
		_try_return()
	else:
		_take()


func _take() -> void:
	if _taken or _returning:
		return
	_taken = true
	# M31：拿起的瞬间响一次，**拿对拿错同一份资源**（需求 §8.2）。
	# 信号不带「是不是形似药」—— 接收端没有这个信息，想区分也做不到
	EventBus.drug_picked.emit()
	# 退出交互不只是 enabled=false —— 还要移出交互层，
	# 否则射线仍会命中它并弹出「现在不需要取药」的提示
	enabled = false
	collision_layer = 0
	# M11：离柜时轻微放大再回弹。静止的盒子直接起飞会像「被擦掉」，
	# 有一个 0.2 s 的形变，视线才跟得上。缩放与位置是两条独立通道，不冲突。
	var pop := create_tween()
	pop.tween_property(self, "scale", Vector3.ONE * 1.12, 0.10).set_ease(Tween.EASE_OUT)
	pop.tween_property(self, "scale", Vector3.ONE, 0.12).set_ease(Tween.EASE_IN)

	# 事实分流（M25）：清单只有三行（真药），形似药没有对应行，
	# 所以它不勾清单，只记「取错」。
	if is_decoy:
		Director.note_wrong_pick()
	else:
		EventBus.checklist_toggled.emit(index, true)

	_tween = DrugFlight.fly(self, staging_pos, PICK_ARC, flight_time)
	await _tween.finished
	if not is_instance_valid(self) or not _taken or _returning:
		return
	_on_staged()


## 落到暂存区：重新可交互，但语义变成「放回柜台」。
##
## 必须等飞行结束才放开：飞行途中放开会出现「盒子还在空中就被点回去」，
## 两条补间同时写 global_position，后结束的那条说了算。
func _on_staged() -> void:
	_staged = true
	enabled = true
	collision_layer = LAYER_MASK
	prompt_text = "放回柜台"


func _try_return() -> void:
	if _returning or not _staged:
		return
	# 放回是 `PICK` 里的 in_place 动作：被接受时步骤不动（需求 §4.2）
	if not Director.request(&"return_drug"):
		return
	_returning = true
	_staged = false
	enabled = false
	collision_layer = 0
	Director.note_box_returned(is_decoy)
	if not is_decoy:
		# 清单不打勾，但「这一行又回到未取」仍然是事实 —— 步骤指引据此重新指向它
		EventBus.checklist_toggled.emit(index, false)

	_tween = DrugFlight.fly(self, cabinet_pos, RETURN_ARC, flight_time)
	await _tween.finished
	if not is_instance_valid(self):
		return
	_returning = false
	_taken = false
	enabled = true
	collision_layer = LAYER_MASK
	prompt_text = "取药"


## 对准即算「核对过药品名」（M25 接上 `RoundRecord.drug_name_checked`）。
##
## 为什么用「对准」而不是「点开」：需求 §4.3 说核对药品名是**可选**动作，
## 玩家不会为了一个可选动作多点三下。把准星停在盒子上读标签，
## 本来就是药房里核对的样子 —— 这也是 M29 把药名做到 18 px 的原因。
##
## 只记真药：形似药的下标与真药相同，记进去会让「核对过」变成假事实。
func set_highlight(on: bool) -> void:
	super(on)
	if on and not is_decoy and not _taken:
		Director.note_name_checked(index)


## 装进纸袋（M27）。装袋之后这盒药既看不见也点不到 ——
## 只把 `visible` 设假是不够的：命中体还在袋子里，准星会停在上面并弹出
## 「按 F · 放回柜台」，而玩家看到的只是一个纸袋（第一版实测到的现象）。
func seal_in_bag() -> void:
	visible = false
	enabled = false
	collision_layer = 0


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
	var t := _visual_texts()
	_name_label = DrugBoxVisual.build(self, String(t.get("name", "")),
		String(t.get("spec", "")), index)

	# 命中体比模型大一圈（M5 的代理体思路）：2 m 外仍能稳定对准
	var cs := CollisionShape3D.new()
	cs.name = "Hit"
	var shape := BoxShape3D.new()
	shape.size = SIZE + Vector3(0.05, 0.05, 0.05)
	cs.shape = shape
	add_child(cs)
