extends SubViewport
## 叫号面板屏显（M17 · T17.1–T17.3）
##
## 面板回答的是「**发给谁**」——需求 §3.2-C 的「身份核对」要可见，但不新增交互点。
## 所以它只显示、不可点，核对动作靠视觉暗示（到位时闪一次 + 一行「请核对姓名」）。
##
## 两态，不随 8 步逐格变化：
##   waiting  等待患者（待机、叫号中）
##   patient  显示身份（患者到位起，一直保持到本轮结束）
##
## 为什么不在「扫描处方」时再显示：那已经是核对之后的事了。
## 身份必须在**交付之前**一直可见，而最早的合理时刻就是患者到位。
##
## 为什么不做「已核对」第三态：需求 §9-10 明确不做身份核对的真实操作动作。
## 加一个「已核对」状态等于给了一个假的完成感，复盘页的灰色条目也会自相矛盾。

## 身份首次显示（含重复显示）。3D 承载订阅它做一次高亮。
signal identity_shown

const STATE_WAITING := "waiting"
const STATE_PATIENT := "patient"

const COLOR_DIM := Color(0.60, 0.66, 0.74)
const COLOR_ACCENT := Color(0.31, 0.70, 0.77)

@onready var _name: Label = $Root/Pad/VBox/Name
@onready var _meta: Label = $Root/Pad/VBox/Meta
@onready var _hint: Label = $Root/Pad/VBox/Hint

var _state := STATE_WAITING
var _identity: Dictionary = {}


func _ready() -> void:
	EventBus.step_changed.connect(_on_step_changed)
	EventBus.round_reset.connect(_show_waiting)
	_show_waiting()


func _on_step_changed(step: int, _payload: Dictionary) -> void:
	match step:
		Director.Step.ARRIVE:
			_show_patient()
		Director.Step.IDLE:
			_show_waiting()


# ------------------------------------------------------------------ 两种状态

func _show_waiting() -> void:
	_name.text = "等待患者"
	_meta.text = "—"
	_hint.text = "对准面板 · 按 F 叫号"
	_hint.add_theme_color_override("font_color", COLOR_DIM)
	_state = STATE_WAITING
	_identity = {}


## 从 `Director.identity` 现读（M23）。身份不再挂在处方上：
## 每轮叫号时掷一次，`round_reset` 清空 —— 复位后未叫号时不能显示上一位患者。
func _show_patient() -> void:
	var rid: RoundIdentity = Director.identity
	if rid == null or not rid.is_valid():
		_show_waiting()
		return
	var id: Dictionary = rid.to_identity()
	_name.text = String(id["name"])
	_meta.text = "%d 岁 · 处方 %s" % [int(id["age"]), String(id["id"])]
	_hint.text = "请核对姓名"
	_hint.add_theme_color_override("font_color", COLOR_ACCENT)
	_state = STATE_PATIENT
	_identity = id
	identity_shown.emit()


# ------------------------------------------------------------------ 对外查询

func state_id() -> String:
	return _state


func name_text() -> String:
	return _name.text


func meta_text() -> String:
	return _meta.text


func hint_text() -> String:
	return _hint.text


func identity() -> Dictionary:
	return _identity


## 面板上所有可见文本，供验收做「不该出现的字」的红线扫描
func all_text() -> String:
	return "%s\n%s\n%s" % [_name.text, _meta.text, _hint.text]
