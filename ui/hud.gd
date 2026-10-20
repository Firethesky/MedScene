class_name Hud
extends CanvasLayer
## HUD 总装（M6 · T6.2）
##
## 一个 CanvasLayer 里放全部 2D 界面：准星、步骤条、操作提示、toast、两个面板。
## 只订阅 EventBus，不持有 3D 节点引用 —— M8 接上 step_changed 之后，
## 步骤条会自动跟着流程走，不需要再改这个文件。
##
## 面板的开关与鼠标模式联动（T6.6）由面板自己负责（open/close 里 push/pop UI 锁），
## 这里只负责「谁来触发」：Tab 键与右上角按钮。

const FADE_IN := 0.12
const FADE_OUT := 0.10
const TOAST_HOLD := 1.6
## 边缘引导的淡入淡出比提示慢一点：它是个「余光可见」的静态标记，不该抢注意力
const GUIDE_FADE_IN := 0.22
const GUIDE_FADE_OUT := 0.18

@onready var _prompt: Label = $Root/Prompt
@onready var _toast: Label = $Root/Toast
@onready var _guidance: Label = $Root/Guidance
@onready var _step_num: Label = $Root/StepBar/HBox/Num
@onready var _step_name: Label = $Root/StepBar/HBox/Name
@onready var _toggle_btn: Button = $Root/Toolbar/ChecklistBtn
@onready var _checklist: ChecklistPanel = $ChecklistPanel
@onready var _drug_info: DrugInfoPanel = $DrugInfoPanel

var _prompt_tween: Tween
var _toast_tween: Tween
var _guide_tween: Tween


func _ready() -> void:
	_prompt.modulate.a = 0.0
	_toast.modulate.a = 0.0
	_guidance.modulate.a = 0.0
	EventBus.prompt_show.connect(_on_prompt_show)
	EventBus.prompt_hide.connect(_on_prompt_hide)
	EventBus.toast.connect(show_toast)
	EventBus.step_blocked.connect(show_toast)
	EventBus.step_changed.connect(_on_step_changed)
	# M8：处方只有一条数据通道 —— Director 广播 prescription_updated，
	# HUD 负责渲染清单，显示器自己订阅同一个信号。
	# 这样 Director 不需要认识 HUD，M10 也不需要「先渲染再广播」地重复调用。
	EventBus.prescription_updated.connect(_on_prescription_updated)
	EventBus.round_reset.connect(_on_round_reset)
	# M9：患者不在画面里时的边缘引导
	EventBus.patient_offscreen_changed.connect(_on_patient_offscreen)
	# M10：流程驱动面板开关（取药步自动展开清单）
	EventBus.panel_requested.connect(_on_panel_requested)
	_toggle_btn.pressed.connect(toggle_checklist)
	_checklist.row_clicked.connect(_on_row_clicked)
	_on_step_changed(Director.current_step, {})


func _unhandled_input(event: InputEvent) -> void:
	if not (event is InputEventKey) or not event.pressed or event.echo:
		return
	var k := event as InputEventKey
	if k.keycode == KEY_TAB:
		toggle_checklist()
		get_viewport().set_input_as_handled()
		return
	if k.keycode == KEY_ESCAPE:
		# 先关最上层（药品信息），再关清单。InputRouter 的 ESC 已清空 UI 锁，
		# 这里再 pop 不会把计数压成负数（pop_ui_lock 内部有 maxi）。
		if _drug_info.visible:
			_drug_info.close()
		elif _checklist.visible:
			_checklist.close()


# ------------------------------------------------------------------ 对外接口

func toggle_checklist() -> void:
	_checklist.toggle()


func set_prescription(patient: String, items: Array[Dictionary]) -> void:
	_apply_prescription(patient, items)
	EventBus.prescription_updated.emit({"patient": patient, "items": items})


## 数据驱动入口（M7/M8）：直接从 Prescription Resource 渲染。
## 改 .tres 里的药名，界面随之变化、不需要碰代码 —— 这是 M7 验收的核心。
##
## M8 起它只负责「广播」，渲染由 _on_prescription_updated 统一完成：
## 一个入口两条路径（直接渲染 + 订阅渲染）迟早会渲染两次或漏一次。
func set_prescription_resource(rx: Prescription) -> void:
	if rx == null:
		EventBus.toast.emit("处方数据为空")
		return
	EventBus.prescription_updated.emit(rx)


func _on_prescription_updated(payload: Variant) -> void:
	# 两种载荷都收：Prescription 是正式路径，Dictionary 是 set_prescription 的
	# 低层通道（它已经自己渲染过，这里不能再渲染一次，否则行会被重建两遍）
	if payload is Prescription:
		var rx := payload as Prescription
		_apply_prescription(rx.patient_id, rx.to_items())


func _apply_prescription(patient: String, items: Array[Dictionary]) -> void:
	_checklist.set_prescription(patient, items)


## 一轮结束：药品信息面板持有的是上一轮的药名，必须关掉。
## 清单自己订阅 round_reset 清理，这里不重复处理。
func _on_round_reset() -> void:
	_drug_info.close()
	_fade_guide(false)


## 流程驱动的面板开关（M10）。被动模式只显示、不占 UI 锁。
func _on_panel_requested(panel: StringName, open: bool, passive: bool) -> void:
	match String(panel):
		"checklist":
			if open:
				_checklist.open(passive)
			else:
				_checklist.close()
		"drug_info":
			if not open:
				_drug_info.close()


# ---------------------------------------------------------------- 边缘引导

## 患者不在画面里时，在屏幕左/右边缘给一条静态提示（M9 · T9.4）。
## 无音效（需求 6.4），无动画箭头 —— 只是一个会淡入的标签，
## 因为演示时讲解正在说话，屏幕上不该再出现一个抢注意力的动效。
func _on_patient_offscreen(active: bool, side: int) -> void:
	if not active:
		_fade_guide(false)
		return
	_place_guidance(side)
	_fade_guide(true)


func _place_guidance(side: int) -> void:
	if side < 0:
		_guidance.anchor_left = 0.0
		_guidance.anchor_right = 0.0
		_guidance.offset_left = 30.0
		_guidance.offset_right = 250.0
		_guidance.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
		_guidance.text = "◀ 患者在此"
	else:
		_guidance.anchor_left = 1.0
		_guidance.anchor_right = 1.0
		_guidance.offset_left = -250.0
		_guidance.offset_right = -30.0
		_guidance.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		_guidance.text = "患者在此 ▶"


func _fade_guide(on: bool) -> void:
	if _guide_tween != null and _guide_tween.is_valid():
		_guide_tween.kill()
	_guide_tween = create_tween()
	_guide_tween.tween_property(_guidance, "modulate:a", 1.0 if on else 0.0,
		GUIDE_FADE_IN if on else GUIDE_FADE_OUT)


func get_checklist() -> ChecklistPanel:
	return _checklist


func get_drug_info() -> DrugInfoPanel:
	return _drug_info


# -------------------------------------------------------------------- 提示

func _on_prompt_show(text: String) -> void:
	_prompt.text = text
	if _prompt_tween != null and _prompt_tween.is_valid():
		_prompt_tween.kill()
	_prompt_tween = create_tween()
	_prompt_tween.tween_property(_prompt, "modulate:a", 1.0, FADE_IN)


func _on_prompt_hide() -> void:
	if _prompt_tween != null and _prompt_tween.is_valid():
		_prompt_tween.kill()
	_prompt_tween = create_tween()
	_prompt_tween.tween_property(_prompt, "modulate:a", 0.0, FADE_OUT)


func show_toast(text: String) -> void:
	_toast.text = text
	if _toast_tween != null and _toast_tween.is_valid():
		_toast_tween.kill()
	_toast_tween = create_tween()
	_toast_tween.tween_property(_toast, "modulate:a", 1.0, FADE_IN)
	_toast_tween.tween_interval(TOAST_HOLD)
	_toast_tween.tween_property(_toast, "modulate:a", 0.0, FADE_OUT)


# ------------------------------------------------------------------ 步骤条

func _on_step_changed(step: int, _payload: Dictionary) -> void:
	var total := Director.STEP_NAMES.size()
	_step_num.text = "%d / %d" % [step + 1, total]
	_step_name.text = String(Director.STEP_NAMES.get(step, "—"))


# -------------------------------------------------------------------- 面板

func _on_row_clicked(index: int) -> void:
	var item: Dictionary = _checklist.get_item(index)
	if item.is_empty():
		return
	_drug_info.show_item(String(item.get("name", "")), String(item.get("spec", "")))
