extends SceneTree
## 一次性脚本：写入 M1 工程基线（输入映射 + 渲染/物理/窗口设置）
##
## 为什么写成脚本而不是手改 project.godot：
##   1. InputEvent 的序列化是内联对象描述，手写极易出错且跨版本不兼容；
##   2. ProjectSettings.save() 只持久化「与内置默认值不同」或经 set_setting()
##      显式写入的项 —— 直接手写进 project.godot 的某些项会在引擎下一次保存时
##      被静默丢弃。因此所有基线项都经 set_setting() 写入一次。
##
## 用法（幂等，可重复执行）：
##   "E:/Code/GoDot/Engine/Godot_v4.7.2-stable_win64_console.exe" \
##     --headless --path "E:/Code/GoDot/Projects/MedScene" \
##     --script res://dev/tools/setup_project_baseline.gd

const DEADZONE := 0.2

## 鼠标灵敏度：弧度/像素（M4 的 T4.3 在此基础之上调参）
const LOOK_SENSITIVITY := 0.0022
## 视角阻尼：越大越跟手，越小越顺滑
const LOOK_DAMPING := 12.0


func _initialize() -> void:
	_setup_render_baseline()
	_setup_actions()
	_setup_custom_settings()

	var err := ProjectSettings.save()
	print("[baseline] ProjectSettings.save() err=%d" % err)

	# 回读校验，避免「写了但没落盘」
	for k in [
		"rendering/renderer/rendering_method",
		"display/window/size/viewport_width",
		"display/window/size/viewport_height",
		"display/window/vsync/vsync_mode",
		"physics/common/physics_ticks_per_second",
		"medscene/input/look_sensitivity",
	]:
		print("[baseline] %s = %s" % [k, ProjectSettings.get_setting(k, "<unset>")])

	for a in InputMap.get_actions():
		print("[baseline] action=%s events=%d" % [a, InputMap.action_get_events(a).size()])
	quit()


# ------------------------------------------------------------ 渲染 / 物理基线

func _setup_render_baseline() -> void:
	# 渲染后端：Forward+（DESIGN §3.2 取舍一）。Mobile 仅作为降级预案保留在
	# 文档里，不在此处切换 —— 切换需同步改 M3 的光照参数，不能只改一行。
	ProjectSettings.set_setting("rendering/renderer/rendering_method", "forward_plus")
	ProjectSettings.set_setting("rendering/renderer/rendering_method.mobile", "mobile")

	# 1080p 基准视口
	ProjectSettings.set_setting("display/window/size/viewport_width", 1920)
	ProjectSettings.set_setting("display/window/size/viewport_height", 1080)

	# VSync 开启（1 = Enabled）。验收测试要测「>= 100 fps」时需临时改为 0，
	# 但交付版本必须是 1，否则画面撕裂在投影仪上非常明显。
	ProjectSettings.set_setting("display/window/vsync/vsync_mode", 1)

	# 物理：本项目不做刚体模拟，保持默认 60Hz 即可，显式写出以免被误改
	ProjectSettings.set_setting("physics/common/physics_ticks_per_second", 60)
	ProjectSettings.set_setting("physics/common/max_physics_steps_per_frame", 8)

	# 贴图压缩：目标机为 Windows / NVIDIA，只留 S3TC+BPTC，关掉移动端格式
	# 以缩短导入时间并减少磁盘占用
	ProjectSettings.set_setting("rendering/textures/vram_compression/import_s3tc_bptc", true)
	ProjectSettings.set_setting("rendering/textures/vram_compression/import_etc2_astc", false)


# ------------------------------------------------------------------ 输入映射

func _setup_actions() -> void:
	# --- 业务交互 ---
	# interact 是全项目唯一的 3D 交互键（需求 4.2 / 验收标准「无例外」）
	_action("interact", [_key(KEY_F)])

	# --- 视角 ---
	# look_hold：按住鼠标右键环顾，松开恢复光标（决策 A，DESIGN §5.1-1）
	_action("look_hold", [_mouse(MOUSE_BUTTON_RIGHT)])

	# --- UI ---
	# Control 的点击由引擎 gui_input 原生处理，这里登记是为了让 M6 能用
	# Input.is_action_just_pressed() 统一判断，避免两套输入路径。
	_action("ui_click", [_mouse(MOUSE_BUTTON_LEFT)])

	# --- Godot 标准 UI 动作（默认工程自带；本工程由脚本重建，补齐以免 UI 导航失效）---
	_action("ui_accept", [_key(KEY_ENTER), _key(KEY_KP_ENTER), _key(KEY_SPACE)])
	_action("ui_cancel", [_key(KEY_ESCAPE)])
	_action("ui_focus_next", [_key(KEY_TAB)])
	_action("ui_focus_prev", [_key_shift(KEY_TAB)])
	_action("ui_left", [_key(KEY_LEFT)])
	_action("ui_right", [_key(KEY_RIGHT)])
	_action("ui_up", [_key(KEY_UP)])
	_action("ui_down", [_key(KEY_DOWN)])

	# --- 调试 ---
	# 触发 Director.reset()，用于 M8 的复位验收与演示现场的应急重置
	_action("debug_reset", [_key(KEY_R)])


# -------------------------------------------------------------- 自定义设置

func _setup_custom_settings() -> void:
	ProjectSettings.set_setting("medscene/input/look_sensitivity", LOOK_SENSITIVITY)
	ProjectSettings.add_property_info({
		"name": "medscene/input/look_sensitivity",
		"type": TYPE_FLOAT,
		"hint": PROPERTY_HINT_RANGE,
		"hint_string": "0.0005,0.01,0.0001",
	})

	ProjectSettings.set_setting("medscene/input/look_damping", LOOK_DAMPING)
	ProjectSettings.add_property_info({
		"name": "medscene/input/look_damping",
		"type": TYPE_FLOAT,
		"hint": PROPERTY_HINT_RANGE,
		"hint_string": "1,40,0.5",
	})


# ---------------------------------------------------------------- helpers

func _action(name: StringName, events: Array[InputEvent]) -> void:
	if InputMap.has_action(name):
		InputMap.erase_action(name)
	InputMap.add_action(name, DEADZONE)
	for e in events:
		InputMap.action_add_event(name, e)


func _key(k: Key) -> InputEventKey:
	var e := InputEventKey.new()
	e.keycode = k
	e.physical_keycode = k
	return e


func _key_shift(k: Key) -> InputEventKey:
	var e := _key(k)
	e.shift_pressed = true
	return e


func _mouse(button: MouseButton) -> InputEventMouseButton:
	var e := InputEventMouseButton.new()
	e.button_index = button
	return e
