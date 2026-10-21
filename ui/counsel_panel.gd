class_name CounselPanel
extends Control
## 用药交代面板（M19 · T19.1）
##
## 需求 §4.2 只要求「弹出若干条注意事项」。3 种药 × 2 条 ≈ 6 行，
## 加标题与按钮约 8 行 —— 所以是**居中卡片（720×560），不做全屏**。
## 不占满屏的理由：讲解时观众要同时看到药柜和患者，
## 「刚才那盒药」与「这条注意事项」的对应关系靠画面里的实物建立，遮住场景等于拆掉因果。
##
## 数据只走 `Prescription.to_counsel_items()`（M13 定下的契约）：
## 本面板不认识 `Drug`，也不认识 `MedicationCounsel` —— 换数据源不用改这里。
##
## 文案红线（需求 §3.4）在这里开一个**有理由的例外**：
## 面板会显示 `source`（出处），其中含「【用法用量】」等栏目名。
## 那是「说法有依据」的可见证据，不是给观众看的用法用量内容；
## `verify_m6` 的红线因此排除本面板子树，理由写在那边。
##
## 「打开即算」的停留门控（DESIGN_V2 §5.1-A3）落在**本文件**：
## Director 在 `request(counsel)` 那一刻就记下 `counseled=true`（它不认识 UI），
## 门控在这里保证「打开后 1.5 s 内关不掉」，挡住手滑按一下就走的演示事故。
## 门控只影响关闭时机，不改写事实 —— 否则 Director 要等面板回调，M14 的断言全要重写。

## 最短停留（毫秒）。与 Director.MIN_REVIEW_MS 同一手法：
## 只挡手速，不影响真实阅读（讲解要几十秒）。
const MIN_DWELL_MS := 1500

const HINT_WAIT := "正在记录本次告知…"
const HINT_READY := "按 F / ESC 关闭，或点「已交代」继续交付"

@onready var _patient: Label = $Center/Card/Body/Patient
@onready var _groups: VBoxContainer = $Center/Card/Body/Groups
@onready var _hint: Label = $Center/Card/Body/Footer/Hint
@onready var _confirm: Button = $Center/Card/Body/Footer/ConfirmBtn

var _items: Array[Dictionary] = []
var _open_msec := 0
var _lock_held := false
## 最近一次渲染出的分组容器。验收用它数「按药分组」的组数
var _group_nodes: Array[VBoxContainer] = []


func _ready() -> void:
	visible = false
	($Center/Card/Body/Header/Close as Button).pressed.connect(close)
	_confirm.pressed.connect(close)
	EventBus.counsel_requested.connect(_on_counsel_requested)
	EventBus.round_reset.connect(_on_round_reset)


# ------------------------------------------------------------------ 数据接口

## 打开并渲染。重复打开是安全的（讲解时想再看一遍是合理动作）：
## 内容重渲染，但**不重置停留计时** —— 否则反复按 F 会把门控一直往后推，永远关不掉。
func open(rx: Prescription) -> void:
	if rx == null:
		EventBus.toast.emit("处方数据缺失")
		return
	_render(rx.to_counsel_items())
	_apply_patient(rx)
	var was_open := visible
	visible = true
	if not was_open:
		_open_msec = Time.get_ticks_msec()
		_hold_lock(true)
		_arm_hint()


## 按药分组渲染。分组顺序 = 处方药品顺序，组内顺序 = `points` 顺序。
func _render(items: Array[Dictionary]) -> void:
	_items = items
	for c in _groups.get_children():
		_groups.remove_child(c)
		c.queue_free()
	_group_nodes.clear()

	for item in items:
		var box := VBoxContainer.new()
		box.name = "Group_%d" % _group_nodes.size()
		box.add_theme_constant_override("separation", 3)
		_groups.add_child(box)
		_group_nodes.append(box)

		var head := HBoxContainer.new()
		head.add_theme_constant_override("separation", 10)
		box.add_child(head)

		var nm := Label.new()
		nm.name = "Name"
		nm.text = String(item.get("name", ""))
		nm.theme_type_variation = "Body"
		head.add_child(nm)

		var sp := Label.new()
		sp.name = "Spec"
		sp.text = String(item.get("spec", ""))
		sp.theme_type_variation = "Caption"
		sp.vertical_alignment = VERTICAL_ALIGNMENT_BOTTOM
		head.add_child(sp)

		var points: Array = item.get("points", [])
		for i in points.size():
			var row := Label.new()
			row.name = "Point_%d" % i
			row.text = "· %s" % String(points[i])
			row.theme_type_variation = "Body"
			row.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			row.custom_minimum_size = Vector2(0, 26)
			box.add_child(row)

		# 出处：视觉权重压到最低（Caption 暗色小字）。
		# 它不承担阅读，承担的是「被追问时能指出来」。
		var src := Label.new()
		src.name = "Source"
		src.text = "出处：%s" % String(item.get("source", ""))
		src.theme_type_variation = "Caption"
		src.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		box.add_child(src)


func _apply_patient(rx: Prescription) -> void:
	var ident: Dictionary = Director.identity.to_identity() \
		if Director.identity != null else {"id": rx.patient_id, "name": "患者", "age": 0}
	var name := String(ident.get("name", ""))
	var age := int(ident.get("age", 0))
	if age > 0:
		_patient.text = "患者 %s · %d 岁 · 处方 %s" % [name, age, rx.patient_id]
	else:
		_patient.text = "患者 %s · 处方 %s" % [name, rx.patient_id]


## 停留门控的提示文案切换。用一次性协程而不是 `_process`：
## 每帧改 Label.text 会触发字体重新排版，而这段时间屏幕上什么也没变。
func _arm_hint() -> void:
	_hint.text = HINT_WAIT
	var stamp := _open_msec
	await get_tree().create_timer(float(MIN_DWELL_MS) / 1000.0).timeout
	if visible and _open_msec == stamp:
		_hint.text = HINT_READY


# ------------------------------------------------------------------ 读接口

func is_open() -> bool:
	return visible


func group_count() -> int:
	return _group_nodes.size()


func item_count() -> int:
	return _items.size()


func point_count() -> int:
	var n := 0
	for it in _items:
		n += (it.get("points", []) as Array).size()
	return n


## 第 i 组的药名 / 规格 / 交代点 / 出处。验收逐条比对数据用
func group_at(index: int) -> Dictionary:
	if index < 0 or index >= _items.size():
		return {}
	return _items[index]


func can_close() -> bool:
	return Time.get_ticks_msec() - _open_msec >= MIN_DWELL_MS


# ------------------------------------------------------------------ 开 / 关

## 返回 false 表示「被停留门控挡住了」，面板仍然开着
func close() -> bool:
	if not visible:
		return true
	if not can_close():
		EventBus.toast.emit("请先看一眼用药交代")
		return false
	_do_close()
	return true


## 无条件关闭。给 ESC（应急）与 round_reset（清场）用 ——
## 两者都不该被门控拦住：一个是不想看，一个是这一轮已经结束了。
func force_close() -> void:
	if not visible:
		return
	_do_close()


func _do_close() -> void:
	visible = false
	_hold_lock(false)
	_hint.text = HINT_READY


## 与 ChecklistPanel 同一套 UI 锁模式：面板开着就禁环顾、光标保持可见，
## 于是「面板里能点、关掉能继续环顾」不需要玩家切换任何模式。
func _hold_lock(on: bool) -> void:
	if on == _lock_held:
		return
	_lock_held = on
	if on:
		InputRouter.push_ui_lock()
	else:
		InputRouter.pop_ui_lock()


# -------------------------------------------------------------------- 信号

func _on_counsel_requested() -> void:
	open(Director.prescription)


## 一轮结束必须清场。交付 → 待机的 `round_reset` 早于复盘开页 0.4 s，
## 所以「交代面板与复盘页不同时出现」这一条在这里就已经成立 ——
## HUD 的互斥裁决是第二道保险，不是唯一一道。
func _on_round_reset() -> void:
	force_close()


# -------------------------------------------------------------------- 输入

## F / ESC 关闭。两条路径都要能走通：
##   F   —— InputRouter 在 `_ui_locks > 0` 时不转发 `interact`，事件落到这里；
##   ESC —— InputRouter 的 `_input` 先清空 UI 锁（应急语义），事件再落到这里。
## 两者都要 `set_input_as_handled()`：否则 F 会继续传给 Interactor，
## 变成「关掉交代的同时把药交出去了」。
func _unhandled_input(event: InputEvent) -> void:
	if not visible:
		return
	if event.is_action_pressed("interact"):
		close()
		get_viewport().set_input_as_handled()
		return
	if event is InputEventKey:
		var k := event as InputEventKey
		if k.pressed and not k.echo and k.keycode == KEY_ESCAPE:
			force_close()
			get_viewport().set_input_as_handled()
