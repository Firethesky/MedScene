extends SubViewport
## 显示器屏幕内容（M6 · T6.5）
##
## 用 SubViewport 把 Control 渲染到 3D 屏幕贴图上，而不是做一张静态贴图：
## 流程要求屏幕随步骤刷新（扫描前显示「等待患者」、扫单后显示处方、出库后显示完成），
## 静态贴图做不到，而换一张贴图等于重做一次美术资源。
##
## 内容契约（EventBus.screen_content_changed）：
##   "idle"         等待患者
##   "prescription" 显示处方（数据来自 prescription_updated）
##   "checkout"     已出库
##
## M7 的 Prescription Resource 落地后，只需改 _on_prescription 里的取字段方式。

@onready var _patient: Label = $Root/Pad/VBox/Patient
@onready var _items: VBoxContainer = $Root/Pad/VBox/Items
@onready var _status: Label = $Root/Pad/VBox/Status

var _data: Dictionary = {}


func _ready() -> void:
	EventBus.screen_content_changed.connect(_on_content_changed)
	EventBus.prescription_updated.connect(_on_prescription)
	EventBus.round_reset.connect(_on_round_reset)
	_show_idle()


## 一轮结束（T8.4）：屏幕复位。
## 只调 _show_idle() 不够 —— _data 里还留着上一轮的患者编号，
## 下一轮若在广播处方之前有人重绘一次，就会闪出上一位患者的号。
func _on_round_reset() -> void:
	_data.clear()
	_show_idle()


func _on_content_changed(content_id: StringName) -> void:
	match String(content_id):
		"prescription":
			_show_prescription()
		"checkout":
			_show_checkout()
		_:
			_show_idle()


func _on_prescription(prescription: Variant) -> void:
	# 两条数据通道都接：M7 之后的正式路径是 Prescription Resource，
	# Dictionary 留给 M10 的临时/调试调用
	if prescription is Prescription:
		var rx := prescription as Prescription
		_data = {"patient": rx.patient_id, "items": rx.to_items()}
	elif prescription is Dictionary:
		_data = prescription as Dictionary
	_show_prescription()


# ------------------------------------------------------------------ 三种状态

func _show_idle() -> void:
	_patient.text = "等待患者"
	_clear_items()
	_status.text = "对准叫号面板，按 F 叫号"
	_status.add_theme_color_override("font_color", Color(0.62, 0.68, 0.75))


func _show_prescription() -> void:
	_patient.text = String(_data.get("patient", "—"))
	_clear_items()
	var items: Array = _data.get("items", [])
	for it: Dictionary in items:
		_items.add_child(_make_row(String(it.get("name", "")), String(it.get("spec", ""))))
	_status.text = "处方已读取 · 请取药"
	_status.add_theme_color_override("font_color", Color(0.31, 0.70, 0.77))


func _show_checkout() -> void:
	_clear_items()
	_patient.text = String(_data.get("patient", "—"))
	_status.text = "已出库 · 请交付患者"
	_status.add_theme_color_override("font_color", Color(0.46, 0.80, 0.58))


# ---------------------------------------------------------------------- 行

func _make_row(name: String, spec: String) -> HBoxContainer:
	var hb := HBoxContainer.new()
	hb.add_theme_constant_override("separation", 8)

	var nm := Label.new()
	nm.text = name
	nm.theme_type_variation = "Body"
	nm.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hb.add_child(nm)

	var sp := Label.new()
	sp.text = spec
	sp.theme_type_variation = "Caption"
	sp.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	hb.add_child(sp)
	return hb


func _clear_items() -> void:
	for c in _items.get_children():
		c.queue_free()
