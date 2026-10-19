extends CanvasLayer
## 交互提示 HUD（M5 · T5.4）
##
## 三个元素：中心准星、屏幕中下方的操作提示、屏幕中上方的 toast。
## 只订阅 EventBus，不持有任何其他节点的引用 —— M6 重做视觉时
## 只要保持信号契约，这个场景可以整体替换。
##
## 视觉刻意做到最简（纯 Label + 描边）：主题、字体、圆角都属 M6，
## 这里只保证「看得清、不挡画面」。

const FADE_IN := 0.12
const FADE_OUT := 0.10
## toast 停留时长。太短看不清，太长会和下一步的提示打架
const TOAST_HOLD := 1.6

@onready var _prompt: Label = $Root/Prompt
@onready var _toast: Label = $Root/Toast

var _prompt_tween: Tween
var _toast_tween: Tween


func _ready() -> void:
	_prompt.modulate.a = 0.0
	_toast.modulate.a = 0.0
	EventBus.prompt_show.connect(_on_prompt_show)
	EventBus.prompt_hide.connect(_on_prompt_hide)
	EventBus.toast.connect(show_toast)
	# 门禁反馈与普通 toast 共用一条通道：对玩家来说两者没有区别
	EventBus.step_blocked.connect(show_toast)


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
