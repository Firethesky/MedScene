extends Node
## 输入路由（Autoload: InputRouter）
##
## M4 引入，M5 会在这里补 F 键分发。当前职责只有两件：
##   1. 鼠标模式状态机 —— 默认光标可见；按住右键进入环顾；松开即恢复（决策 A）。
##   2. UI 锁 —— M6 的面板打开时请求锁，环顾被禁用、光标保持可见。
##
## 为什么单独做一个单例，而不是让 CameraRig 自己判断：
## 「面板打开要释放光标」「F 键要按步骤分发」都不是相机该管的事。
## 把输入状态收在一处，相机只消费一个布尔量（能不能转），
## 后面 M5/M6 接进来时不用回头改相机。

enum Mode {
	CURSOR,  ## 光标可见，不环顾
	LOOK,    ## 光标锁定，环顾中
}

## 当前鼠标模式
var mode: Mode = Mode.CURSOR

## UI 锁计数。用计数而不是布尔：面板可能嵌套打开，
## 布尔量会让「关掉内层」把外层的锁一起解了。
var _ui_locks: int = 0


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_apply(Mode.CURSOR)


func _input(event: InputEvent) -> void:
	if event is InputEventKey:
		var k := event as InputEventKey
		if k.pressed and not k.echo and k.keycode == KEY_ESCAPE:
			# ESC = 应急复位：清空 UI 锁并强制回到光标模式。
			# 刻意不退出程序 —— 演示现场误按 ESC 直接退出是灾难性失败，
			# 退出交给窗口关闭或 Alt+F4。
			_ui_locks = 0
			_apply(Mode.CURSOR)
			return

	# F 键分发（M5 · T5.5）。面板打开时不转发 —— 面板内用鼠标点击，
	# 两套输入不混。这里只负责「转发」，具体执行由 Interactor 决定。
	#
	# M14：复盘阶段也不转发。复盘页还没落地时（M19 之前）没有面板去占锁，
	# 若照常转发，关页的那一下 F 会同时被 Interactor 收到 —— 复盘一关就直接叫了
	# 下一位患者。关页本身由 Director 的 _unhandled_input 消费，不经过这里。
	if event.is_action_pressed("interact"):
		if _ui_locks == 0 and not Director.is_review_open():
			EventBus.interact_requested.emit()
		return

	# R 键复位（M12）。走信号而不是直接调 Director.reset()：
	# 输入层不认识流程，它只知道「玩家按了复位」。
	if event.is_action_pressed("debug_reset"):
		EventBus.reset_requested.emit()
		return

	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_RIGHT:
			if mb.pressed:
				_apply(Mode.LOOK)
			else:
				_apply(Mode.CURSOR)


## 是否处于环顾状态。CameraRig 每帧问一次。
func is_looking() -> bool:
	return mode == Mode.LOOK


func is_ui_locked() -> bool:
	return _ui_locks > 0


## M6 的面板打开时调用；必须与 pop_ui_lock() 成对出现。
func push_ui_lock() -> void:
	_ui_locks += 1
	_apply(Mode.CURSOR)


func pop_ui_lock() -> void:
	_ui_locks = maxi(_ui_locks - 1, 0)


func _apply(new_mode: Mode) -> void:
	# UI 锁优先级高于环顾请求：面板开着就不该锁光标
	if new_mode == Mode.LOOK and _ui_locks > 0:
		new_mode = Mode.CURSOR

	mode = new_mode
	Input.mouse_mode = (Input.MOUSE_MODE_CAPTURED if mode == Mode.LOOK
		else Input.MOUSE_MODE_VISIBLE)
	EventBus.mouse_mode_changed.emit(mode)
