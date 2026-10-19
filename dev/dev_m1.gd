extends Control
## M1 验收场景：工程基座自检
##
## 验收项（对应 DESIGN.md T1.x）：
##   1. 引擎版本与渲染后端显示正确（锁定 4.7.2 + Forward+）
##   2. 窗口分辨率 1920x1080
##   3. 实时 FPS（M1 要求空场景 1080p 下 >= 100 fps）
##   4. EventBus / Director 两个 Autoload 均可访问
##
## 运行方式：编辑器打开 dev/dev_m1.tscn 并运行，或命令行
##   godot --path . res://dev/dev_m1.tscn

const TARGET_FPS := 100

@onready var _label: Label = $Panel/Label

var _fps_accum: float = 0.0
var _fps_frames: int = 0
var _fps: float = 0.0


func _ready() -> void:
	# 空场景不接收输入，避免自检场景被鼠标事件干扰
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_render()


func _process(delta: float) -> void:
	_fps_accum += delta
	_fps_frames += 1
	if _fps_accum >= 0.5:
		_fps = float(_fps_frames) / _fps_accum
		_fps_accum = 0.0
		_fps_frames = 0
		_render()


func _render() -> void:
	var method: String = ProjectSettings.get_setting("rendering/renderer/rendering_method", "?")
	var vp := get_viewport()
	var size := Vector2i(
		int(ProjectSettings.get_setting("display/window/size/viewport_width", 0)),
		int(ProjectSettings.get_setting("display/window/size/viewport_height", 0))
	)
	var bus_ok := has_node("/root/EventBus")
	var dir_ok := has_node("/root/Director")
	var fps_color := "GREEN" if _fps >= TARGET_FPS else "YELLOW"

	_label.text = "MedScene · M1 工程基座自检\n\n" \
		+ "引擎版本    : %s\n" % Engine.get_version_info().get("string", "?") \
		+ "渲染后端    : %s\n" % method \
		+ "项目分辨率  : %dx%d\n" % [size.x, size.y] \
		+ "实际视口    : %dx%d\n" % [vp.get_window().size.x, vp.get_window().size.y] \
		+ "当前 FPS    : %.1f  (目标 >= %d) [%s]\n" % [_fps, TARGET_FPS, fps_color] \
		+ "EventBus    : %s\n" % ("就绪" if bus_ok else "缺失") \
		+ "Director    : %s\n" % ("就绪" if dir_ok else "缺失") \
		+ "Director 步骤: %s" % Director.STEP_NAMES.get(Director.current_step, "?")

	print("[M1] %s" % Engine.get_version_info().get("string", "?"))
