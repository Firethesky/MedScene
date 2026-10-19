class_name DrugInfoPanel
extends PanelContainer
## 药品信息面板（M6 · T6.4）
##
## 只显示名称与规格两项。需求 3.4 明确不显示适应症、用法用量、禁忌 ——
## 这三类信息一旦出现在画面里，答辩时一定会被追问，而本项目不做药理学讲解。
## 这不是「暂时没写」，是有意收窄。

@onready var _name: Label = $Body/Name
@onready var _spec: Label = $Body/Spec

var _lock_held := false


func _ready() -> void:
	visible = false
	($Body/Header/Close as Button).pressed.connect(close)


func show_item(name: String, spec: String) -> void:
	_name.text = name
	_spec.text = spec
	if visible:
		return
	visible = true
	if not _lock_held:
		_lock_held = true
		InputRouter.push_ui_lock()


func close() -> void:
	if not visible:
		return
	visible = false
	if _lock_held:
		_lock_held = false
		InputRouter.pop_ui_lock()


func is_open() -> bool:
	return visible
