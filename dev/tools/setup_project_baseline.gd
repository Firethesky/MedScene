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
	_setup_physics_layers()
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


# ------------------------------------------------------------------ 物理层

## 第 3 层固定给交互代理体（M5）。
## 命名写进工程设置后，编辑器里勾选时能看到「interactable」而不是空白，
## 减少「层号记错导致射线打不中」的排查成本。
func _setup_physics_layers() -> void:
	ProjectSettings.set_setting("layer_names/3d_physics/layer_3", "interactable")


# ------------------------------------------------------------------ 输入映射

func _setup_actions() -> void:
	# --- 业务交互 ---
	# interact 是全项目唯一的 3D 交互键（需求 4.2 / 验收标准「无例外」）
	_custom_action("interact", [_key(KEY_F)])

	# --- 视角 ---
	# look_hold：按住鼠标右键环顾，松开恢复光标（决策 A，DESIGN §5.1-1）
	_custom_action("look_hold", [_mouse(MOUSE_BUTTON_RIGHT)])

	# --- UI ---
	# Control 的点击由引擎 gui_input 原生处理，这里登记是为了让 M6 能用
	# Input.is_action_just_pressed() 统一判断，避免两套输入路径。
	_custom_action("ui_click", [_mouse(MOUSE_BUTTON_LEFT)])

	# --- 调试 ---
	# 触发 Director.reset()，用于 M8 的复位验收与演示现场的应急重置
	_custom_action("debug_reset", [_key(KEY_R)])

	# --- 音频（M20）---
	# F4 静音开关。演示现场如果投影仪的音频输出有啸叫或延迟，
	# 需要在**不中断流程**的前提下关掉音效 —— 所以不进 UI，是一个全局热键。
	# 唯一的消费者是 AudioCue（Autoload），它订阅这个动作。
	_custom_action("toggle_mute", [_key(KEY_F4)])

	# --- Godot 标准 UI 动作 ---
	# 引擎自带完整绑定（含手柄）。这里只做「缺失则补」，绝不 erase 重建 ——
	# 重建会把引擎默认的手柄绑定一起丢掉，属于静默降级。
	_ensure_action("ui_accept", [_key(KEY_ENTER), _key(KEY_KP_ENTER), _key(KEY_SPACE)])
	_ensure_action("ui_cancel", [_key(KEY_ESCAPE)])
	_ensure_action("ui_focus_next", [_key(KEY_TAB)])
	_ensure_action("ui_focus_prev", [_key_shift(KEY_TAB)])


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

	# UI 主题（M6 · T6.1）。挂成工程默认主题后，所有 Control 自动继承，
	# 不需要在每个场景里逐个 assign —— 漏一个就会出现「这块 UI 没样式」。
	ProjectSettings.set_setting("gui/theme/custom", "res://resources/theme/medscene_theme.tres")
	# MSDF 渲染：字号被缩放时（显示器 SubViewport、DPI 变化）不会糊
	ProjectSettings.set_setting("gui/theme/default_font_multichannel_signed_distance_field", true)


# ---------------------------------------------------------------- helpers

## 写入一个「项目自定义」动作。
##
## 关键坑（M1 首版踩过）：InputMap.add_action() 只改内存中的输入表，
## 不会写回 ProjectSettings。不额外写 input/<name> 的话，进程退出后动作就消失了
## —— 表现为「本机编辑器里能跑，clone 到另一台机器没有输入」。
## 由 dev/tools/verify_m1.gd 的「落盘」检查兜底。
func _custom_action(name: StringName, events: Array[InputEvent]) -> void:
	if InputMap.has_action(name):
		InputMap.erase_action(name)
	InputMap.add_action(name, DEADZONE)
	var ev_array: Array[InputEvent] = []
	for e in events:
		InputMap.action_add_event(name, e)
		ev_array.append(e)
	ProjectSettings.set_setting("input/%s" % name, {
		"deadzone": DEADZONE,
		"events": ev_array,
	})


## 仅当动作不存在时才补建，已有则原样保留（保护引擎默认绑定）。
func _ensure_action(name: StringName, events: Array[InputEvent]) -> void:
	if InputMap.has_action(name):
		return
	_custom_action(name, events)


func _key(k: Key) -> InputEventKey:
	var e := InputEventKey.new()
	e.keycode = k
	e.physical_keycode = k
	# 必须显式置 -1（= 任意设备）。
	# Godot 4.7 的 InputEventKey.new() 默认 device = 16（键盘设备类型位），
	# 而 InputEvent::is_match() 只在存储端 device == -1 时才忽略设备匹配。
	# 结果是：脚本生成的动作在编辑器里看着正常，实际按 F 完全不触发。
	# 编辑器 UI 手动配置写的就是 -1，所以手配工程不会踩这个坑。
	e.device = -1
	return e


func _key_shift(k: Key) -> InputEventKey:
	var e := _key(k)
	e.shift_pressed = true
	return e


func _mouse(button: MouseButton) -> InputEventMouseButton:
	var e := InputEventMouseButton.new()
	e.button_index = button
	# 同上：InputEventMouseButton.new() 默认 device = 32（鼠标设备类型位）
	e.device = -1
	return e
