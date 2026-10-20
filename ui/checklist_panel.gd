class_name ChecklistPanel
extends PanelContainer
## 处方清单面板（M6 · T6.3）
##
## 只负责「把处方渲染成可勾选的条目」，不判断业务：
## 打勾由 M10 的业务动作通过 EventBus.checklist_toggled 驱动，
## 点击条目只打开药品信息面板（T6.4），不改勾选态。
##
## 数据契约（M7 落地前的过渡形态）：
##   items: Array[Dictionary]，每项 { "name": String, "spec": String }
## M7 的 Prescription Resource 只需在外层适配成这个结构，本面板不用改。
##
## 文案红线（需求 3.4）：只显示名称与规格，不出现适应症 / 用法用量 / 禁忌。

signal row_clicked(index: int)

## 行高。40 是 1080p 下「看得清两行字、又不会把面板撑太长」的折中
const ROW_H := 46

@onready var _patient: Label = $Body/Patient
@onready var _items: VBoxContainer = $Body/Items
@onready var _counter: Label = $Body/Footer/Counter

var _rows: Array[PanelContainer] = []
var _ticks: Array[Label] = []
var _names: Array[Label] = []
var _specs: Array[Label] = []
var _checked: Array[bool] = []
var _items_data: Array[Dictionary] = []
var _lock_held := false


func _ready() -> void:
	visible = false
	($Body/Header/Close as Button).pressed.connect(close)
	EventBus.checklist_toggled.connect(_on_checklist_toggled)
	EventBus.round_reset.connect(_on_round_reset)


# ------------------------------------------------------------------ 数据接口

func set_prescription(patient: String, items: Array[Dictionary]) -> void:
	_items_data = items
	_patient.text = patient
	_clear_rows()
	_checked.clear()
	for i in items.size():
		_add_row(i, items[i])
		_checked.append(false)
	_update_counter()


func item_count() -> int:
	return _items_data.size()


func checked_count() -> int:
	var n := 0
	for c in _checked:
		if c:
			n += 1
	return n


func is_complete() -> bool:
	return not _checked.is_empty() and checked_count() == _checked.size()


## 单行勾选态。验收要断言「取第 N 盒药 → 第 N 行打勾」，需要一个读接口
func is_checked(index: int) -> bool:
	if index < 0 or index >= _checked.size():
		return false
	return _checked[index]


func get_item(index: int) -> Dictionary:
	if index < 0 or index >= _items_data.size():
		return {}
	return _items_data[index]


# ------------------------------------------------------------------ 勾选状态

func set_checked(index: int, checked: bool, animate: bool = true) -> void:
	if index < 0 or index >= _checked.size():
		return
	if _checked[index] == checked:
		return
	_checked[index] = checked
	var tick: Label = _ticks[index]
	tick.text = "✓" if checked else "○"
	tick.add_theme_color_override("font_color",
		Color(0.46, 0.80, 0.58) if checked else Color(0.45, 0.50, 0.56))
	_rows[index].theme_type_variation = "RowChecked" if checked else "Row"
	if animate and checked:
		_animate_tick(tick)
		_flash_row(_rows[index])
	_update_counter()


## 打勾的过渡动画（T6.3 明确要求「勾选有过渡动画」）。
## 只动 scale 与 modulate：改字号会触发字体重新排版，在 1080p 下有明显卡顿。
func _animate_tick(tick: Label) -> void:
	tick.pivot_offset = tick.size * 0.5
	tick.scale = Vector2(0.55, 0.55)
	tick.modulate = Color(1.4, 1.4, 1.4, 1.0)
	var tw := create_tween()
	tw.set_parallel(true)
	tw.tween_property(tick, "scale", Vector2.ONE, 0.22).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	tw.tween_property(tick, "modulate", Color.WHITE, 0.22)


## 整行提亮再回落（M11 · T11.3）。
##
## 只有勾号在动是不够的：玩家此刻正转身看着药柜，清单在画面边角，
## 22 px 的勾号动画根本抓不住余光。整行闪一次，才知道「刚才那盒药记上了」。
func _flash_row(row: PanelContainer) -> void:
	row.modulate = Color(1.30, 1.30, 1.30, 1.0)
	var tw := create_tween()
	tw.tween_property(row, "modulate", Color.WHITE, 0.38)


func _on_checklist_toggled(index: int, checked: bool) -> void:
	set_checked(index, checked)


## 一轮结束（T8.4）：清空条目、清空勾选、关掉面板。
## 顺序要紧：先 close 释放 UI 锁，再清数据 ——
## 反过来会在清数据的过程中留着一个「已勾满」的面板被玩家看到。
func _on_round_reset() -> void:
	close()
	_items_data.clear()
	_checked.clear()
	_clear_rows()
	_patient.text = "—"
	_update_counter()


# ---------------------------------------------------------------------- 行

func _add_row(index: int, item: Dictionary) -> void:
	var row := PanelContainer.new()
	row.name = "Row_%d" % index
	row.theme_type_variation = "Row"
	row.custom_minimum_size = Vector2(0, ROW_H)
	row.mouse_filter = Control.MOUSE_FILTER_STOP
	row.gui_input.connect(_on_row_input.bind(index))
	row.mouse_entered.connect(_on_row_hover.bind(index, true))
	row.mouse_exited.connect(_on_row_hover.bind(index, false))

	var hb := HBoxContainer.new()
	hb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hb.add_theme_constant_override("separation", 10)
	row.add_child(hb)

	var tick := Label.new()
	tick.name = "Tick"
	tick.text = "○"
	tick.theme_type_variation = "Tick"
	tick.custom_minimum_size = Vector2(30, 0)
	tick.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	tick.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	tick.mouse_filter = Control.MOUSE_FILTER_IGNORE
	tick.add_theme_color_override("font_color", Color(0.45, 0.50, 0.56))
	hb.add_child(tick)

	var vb := VBoxContainer.new()
	vb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	vb.add_theme_constant_override("separation", 0)
	hb.add_child(vb)

	var nm := Label.new()
	nm.name = "Name"
	nm.text = String(item.get("name", ""))
	nm.theme_type_variation = "Body"
	nm.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vb.add_child(nm)

	var sp := Label.new()
	sp.name = "Spec"
	sp.text = String(item.get("spec", ""))
	sp.theme_type_variation = "Caption"
	sp.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vb.add_child(sp)

	_items.add_child(row)
	_rows.append(row)
	_ticks.append(tick)
	_names.append(nm)
	_specs.append(sp)


func _on_row_input(event: InputEvent, index: int) -> void:
	if not (event is InputEventMouseButton):
		return
	var mb := event as InputEventMouseButton
	if mb.button_index == MOUSE_BUTTON_LEFT and mb.pressed:
		row_clicked.emit(index)


func _on_row_hover(index: int, inside: bool) -> void:
	if index < 0 or index >= _rows.size():
		return
	_rows[index].modulate = Color(1.12, 1.12, 1.12) if inside else Color.WHITE


func _clear_rows() -> void:
	for r in _rows:
		if is_instance_valid(r):
			r.queue_free()
	_rows.clear()
	_ticks.clear()
	_names.clear()
	_specs.clear()


func _update_counter() -> void:
	_counter.text = "已勾选 %d / %d" % [checked_count(), _checked.size()]


# ------------------------------------------------------------------ 开 / 关

func is_open() -> bool:
	return visible


func toggle() -> void:
	if visible:
		close()
	else:
		open()


## passive = true 时只显示、不占 UI 锁。
## 取药步必须用被动模式：清单要看得见（逐项打勾是核心演示点），
## 但玩家同时要能转身面向药柜 —— 占锁就转不了身。
func open(passive: bool = false) -> void:
	if visible:
		return
	visible = true
	_hold_lock(not passive)


func close() -> void:
	if not visible:
		return
	visible = false
	_hold_lock(false)


## 面板打开时请求 UI 锁（T6.6）：光标保持可见、环顾被禁用，
## 于是「面板里能点、关掉能继续环顾」不需要玩家切换任何模式。
func _hold_lock(on: bool) -> void:
	if on == _lock_held:
		return
	_lock_held = on
	if on:
		InputRouter.push_ui_lock()
	else:
		InputRouter.pop_ui_lock()
