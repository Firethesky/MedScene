extends SceneTree
## M1 验收脚本：以「干净启动」视角检查工程基座是否真正落盘
##
## 与 dev_m1.tscn 的区别：dev_m1.tscn 是给人看的可视化自检；本脚本是给命令行看的
## 机器可读检查，专门验证「换一台机器 clone 下来是否还能跑」这一条验收标准。
##
## 检查项：
##   1. 引擎版本与渲染后端
##   2. 窗口 / VSync / 物理基线
##   3. 输入映射是否已持久化到 project.godot（而非仅存在于内存中的 InputMap）
##   4. Autoload 是否可解析
##
## 用法：
##   godot --headless --path . --script res://dev/tools/verify_m1.gd

## 期望存在的动作与事件数量（T1.3）
const EXPECTED_ACTIONS := {
	"interact": 1,
	"look_hold": 1,
	"ui_click": 1,
	"debug_reset": 1,
}

var _fail := 0


func _initialize() -> void:
	print("=== M1 验收检查 ===")
	_check_engine()
	_check_baseline()
	_check_input_map()
	_check_persistence()
	_check_autoload()
	print("=== 结论：%s（失败 %d 项）===" % ["通过" if _fail == 0 else "未通过", _fail])
	quit(0 if _fail == 0 else 1)


func _check_engine() -> void:
	var v: Dictionary = Engine.get_version_info()
	var method: String = ProjectSettings.get_setting("rendering/renderer/rendering_method", "?")
	print("[引擎] %s / 渲染后端 %s" % [v.get("string", "?"), method])
	if method != "forward_plus":
		_fail += 1
		print("  ✗ 渲染后端不是 forward_plus")


func _check_baseline() -> void:
	var w: int = ProjectSettings.get_setting("display/window/size/viewport_width", 0)
	var h: int = ProjectSettings.get_setting("display/window/size/viewport_height", 0)
	var vsync: int = ProjectSettings.get_setting("display/window/vsync/vsync_mode", -1)
	var phys: int = ProjectSettings.get_setting("physics/common/physics_ticks_per_second", 0)
	print("[基线] 分辨率 %dx%d / vsync %d / physics %d Hz" % [w, h, vsync, phys])
	if w != 1920 or h != 1080:
		_fail += 1
		print("  ✗ 基准分辨率不是 1920x1080")
	if phys != 60:
		_fail += 1
		print("  ✗ 物理帧率不是 60")


func _check_input_map() -> void:
	print("[输入] 已注册动作：")
	for a in InputMap.get_actions():
		var n: int = InputMap.action_get_events(a).size()
		print("  - %s (%d events)" % [a, n])
	for a: String in EXPECTED_ACTIONS:
		if not InputMap.has_action(a):
			_fail += 1
			print("  ✗ 缺少动作 %s" % a)
			continue
		var n: int = InputMap.action_get_events(a).size()
		var want: int = EXPECTED_ACTIONS[a]
		if n != want:
			_fail += 1
			print("  ✗ 动作 %s 事件数 %d，期望 %d" % [a, n, want])
	_check_input_match()


## 「动作存在」不等于「按键能命中」。
## InputEvent.device 若不是 -1，is_match() 会做设备比对，真实按键（device=0）匹配不上，
## 表现为「输入表里明明有 interact，按 F 却没反应」。
## 这里用模拟事件走一遍真实匹配路径，把这类静默失效挡在 M1。
func _check_input_match() -> void:
	var key := InputEventKey.new()
	key.keycode = KEY_F
	key.physical_keycode = KEY_F
	key.pressed = true
	key.device = 0
	var hit_key := InputMap.event_is_action(key, "interact")

	var mouse := InputEventMouseButton.new()
	mouse.button_index = MOUSE_BUTTON_RIGHT
	mouse.pressed = true
	mouse.device = 0
	var hit_mouse := InputMap.event_is_action(mouse, "look_hold")

	print("[匹配] F 键命中 interact = %s / 右键命中 look_hold = %s" % [hit_key, hit_mouse])
	if not hit_key:
		_fail += 1
		print("  ✗ interact 无法被真实按键命中（检查事件 device 是否为 -1）")
	if not hit_mouse:
		_fail += 1
		print("  ✗ look_hold 无法被真实鼠标按键命中（检查事件 device 是否为 -1）")


func _check_persistence() -> void:
	# InputMap.add_action() 只改内存，不会写回 project.godot。
	# 这里直接读 ProjectSettings 的 input/* 项来确认是否落盘 ——
	# 否则「本机能跑、clone 下来没有输入」这种坑会一直潜伏到 W4。
	print("[落盘] project.godot 中的 input/* 项：")
	var found := 0
	for a in InputMap.get_actions():
		var key := "input/%s" % a
		if ProjectSettings.has_setting(key):
			found += 1
		else:
			print("  ✗ %s 未写入 project.godot（仅存在于内存 InputMap）" % key)
	if found == 0:
		_fail += 1
		print("  ✗ 没有任何输入动作被持久化")


func _check_autoload() -> void:
	for p: String in ["EventBus", "Director"]:
		var ok := root.has_node(p)
		print("[Autoload] %s : %s" % [p, "就绪" if ok else "缺失"])
		if not ok:
			_fail += 1
