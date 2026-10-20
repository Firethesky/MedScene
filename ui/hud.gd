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

@onready var _prompt: Label = $Root/Prompt
@onready var _toast: Label = $Root/Toast
@onready var _step_num: Label = $Root/StepBar/HBox/Num
@onready var _step_name: Label = $Root/StepBar/HBox/Name
@onready var _toggle_btn: Button = $Root/Toolbar/ChecklistBtn
@onready var _checklist: ChecklistPanel = $ChecklistPanel
@onready var _drug_info: DrugInfoPanel = $DrugInfoPanel

var _prompt_tween: Tween
var _toast_tween: Tween


func _ready() -> void:
	_prompt.modulate.a = 0.0
	_toast.modulate.a = 0.0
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
