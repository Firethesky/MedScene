extends Node3D
## M2 验收场景：灰盒空间与锚点自检
##
## 验收项（DESIGN M2）：
##   1. 原地转头 360°，窗口 / 台面 / 药柜均可看到且无穿墙
##   2. 台面高度与坐姿视点的比例合理（1 m 参照物比对）
##   3. 药柜 3 个精细格位在 1.3 m 第一人称距离下不露破绽
##   4. 12 个锚点位置与体块对齐
##
## 操作：
##   1–5  切换预设视角（对应不同的偏航角，用于逐条核对限位内的可见性）
##   6    俯视全景（检查布局与碰撞体摆放）
##   按住右键  自由环顾（M4 的交互方式预演）
##   P    截图到 dev/shots/
##
## 命令行自动截图（用于回归与留档）：
##   godot --path . res://dev/dev_m2.tscn -- --shot
##   会依次截 6 张图后自动退出。

const SHOT_DIR := "res://dev/shots"
## 截图前等待的帧数：等光照与 TAA 收敛，否则第一帧是灰的
const WARMUP_FRAMES := 8

## 预设视角。yaw 为绕 Y 轴角度，正 = 向左转（朝 -X 侧回头）。
const PRESETS: Array[Dictionary] = [
	{"name": "① 正视窗口", "yaw": 0.0, "pitch": -6.0, "overview": false},
	{"name": "② 左转 90°", "yaw": 90.0, "pitch": -6.0, "overview": false},
	{"name": "③ 左转 120°（M4 当前限位）", "yaw": 120.0, "pitch": -6.0, "overview": false},
	{"name": "④ 正对药柜 175°", "yaw": 175.0, "pitch": 4.0, "overview": false},
	{"name": "⑤ 右转 90°", "yaw": -90.0, "pitch": -6.0, "overview": false},
	{"name": "⑥ 正交俯视（布局诊断）", "yaw": 0.0, "pitch": -90.0, "overview": true},
]

@onready var _cam: Camera3D = $Camera
@onready var _hud: Label = $HUD/Root/Panel/Label
@onready var _anchor: Marker3D = $Main/Anchors/CameraAnchor

var _preset := 0
var _yaw := 0.0
var _pitch := -6.0
var _looking := false

## --bench：灰盒帧率实测（DESIGN §5.2-1 的前置数据点）
var _bench := false
var _bench_t := 0.0
var _bench_frames := 0
var _bench_min := 99999.0


func _ready() -> void:
	_make_shot_dir()
	_add_scale_references()
	# main.tscn 里的 CameraRig 会把自己的相机设为 current，
	# 验收场景要抢回来，否则预设视角全部失效。
	_cam.current = true
	_apply_preset(0)

	var args := OS.get_cmdline_user_args()
	if "--shot" in args:
		await _capture_all()
		get_tree().quit()
	elif "--bench" in args:
		DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
		_bench = true


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo:
		var k := event as InputEventKey
		var idx := k.keycode - KEY_1
		if idx >= 0 and idx < PRESETS.size():
			_apply_preset(idx)
			return
		if k.keycode == KEY_P:
			_capture_one("manual")
			return

	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_RIGHT:
			_looking = mb.pressed
			Input.mouse_mode = (Input.MOUSE_MODE_CAPTURED if _looking
				else Input.MOUSE_MODE_VISIBLE)
			return

	if event is InputEventMouseMotion and _looking:
		var mm := event as InputEventMouseMotion
		_yaw -= mm.relative.x * 0.12
		_pitch = clampf(_pitch - mm.relative.y * 0.12, -60.0, 60.0)
		_apply_transform()


func _process(delta: float) -> void:
	_update_hud()
	if not _bench:
		return
	_bench_t += delta
	if _bench_t > 1.0:
		_bench_frames += 1
		_bench_min = minf(_bench_min, 1.0 / maxf(delta, 0.00001))
	if _bench_t >= 6.0:
		var avg := float(_bench_frames) / (_bench_t - 1.0)
		print("[BENCH] 灰盒 1920x1080 vsync=off  avg=%.0f fps  min=%.0f fps  (%.1f s)"
			% [avg, _bench_min, _bench_t - 1.0])
		get_tree().quit()


# ---------------------------------------------------------------------- 视角

func _apply_preset(idx: int) -> void:
	_preset = idx
	var p: Dictionary = PRESETS[idx]
	_yaw = p["yaw"]
	_pitch = p["pitch"]
	var overview: bool = p["overview"]
	# 俯视机位在吊顶之上，不隐藏吊顶就只能看到一块天花板底面。
	$Main/Room/Ceiling.visible = not overview
	if overview:
		# 用正交俯视图而不是透视俯视：房间纵深只有 5.7 m，透视俯视在 3 m 层高
		# 约束下必然一半在画面外。正交俯视图能一次给出完整平面布局，
		# 是检查锚点与体块对齐最有效的诊断视角。
		_cam.projection = Camera3D.PROJECTION_ORTHOGONAL
		_cam.size = 7.0
		_cam.position = Vector3(0, 6.0, -0.75)
	else:
		_cam.projection = Camera3D.PROJECTION_PERSPECTIVE
		_cam.fov = 75.0
		_cam.position = _anchor.global_position
	_apply_transform()


func _apply_transform() -> void:
	_cam.rotation_degrees = Vector3(_pitch, _yaw, 0)


func _update_hud() -> void:
	var p: Dictionary = PRESETS[_preset]
	_hud.text = "M2 灰盒自检 · %s\n偏航 %.0f°  俯仰 %.0f°\n\n" \
		% [p["name"], _yaw, _pitch] \
		+ "1–5 预设视角  6 俯视\n右键拖动环顾  P 截图\n\n" \
		+ "参照：视点 1.20 m / 台面 0.78 m / 窗口台面 1.00 m / 药柜 2.00 m"


# ---------------------------------------------------------------- 尺度参照物

func _add_scale_references() -> void:
	# 1 m 立方体：用来肉眼校验「1 unit = 1 m」是否成立。
	# 放在药师侧地板上（工作台左端外侧）。首版放在患者侧窗内，结果被 1.00 m 的
	# 窗口台面挡成一个平面 —— 立方体顶面刚好与台面同高，侧面全被遮住。
	var cube := MeshInstance3D.new()
	cube.name = "RefCube1m"
	var bm := BoxMesh.new()
	bm.size = Vector3(1, 1, 1)
	cube.mesh = bm
	cube.position = Vector3(-2.15, 0.5, -0.55)
	var m := StandardMaterial3D.new()
	m.albedo_color = Color(0.85, 0.62, 0.20)
	m.roughness = 0.8
	cube.material_override = m
	add_child(cube)
	_label3d("1.00 m 参照立方体", Vector3(-2.15, 1.14, -0.55), Color(1.0, 0.80, 0.45))

	# 患者占位体：1.70 m 胶囊，用于校验窗口尺度与患者站位
	var body := MeshInstance3D.new()
	body.name = "PatientPlaceholder"
	var cm := CapsuleMesh.new()
	cm.radius = 0.24
	cm.height = 1.70
	body.mesh = cm
	body.position = Vector3(0.25, 0.85, -2.55)
	var pm := StandardMaterial3D.new()
	pm.albedo_color = Color(0.35, 0.55, 0.72)
	pm.roughness = 0.85
	body.material_override = pm
	add_child(body)
	_label3d("患者 1.70 m", Vector3(0.25, 1.86, -2.55), Color(0.55, 0.78, 0.95))

	_label3d("窗口台面 1.00 m", Vector3(0.0, 1.16, -1.20), Color(0.65, 0.85, 0.70))
	_label3d("工作台 0.78 m", Vector3(-0.10, 0.90, -0.30), Color(0.65, 0.85, 0.70))
	_label3d("药柜精细格位 y=1.30", Vector3(0.0, 1.58, 1.52), Color(0.85, 0.80, 0.55))


func _label3d(text: String, pos: Vector3, color: Color) -> void:
	var l := Label3D.new()
	l.text = text
	l.position = pos
	l.font_size = 32
	# pixel_size 是「每个像素对应多少米」。32 px × 0.0016 = 约 5 cm 字高，
	# 在 1–3 m 距离上刚好可读；首版用了 0.004（13 cm 字高）直接把画面糊死。
	l.pixel_size = 0.0016
	l.modulate = color
	l.outline_size = 6
	l.outline_modulate = Color(0, 0, 0, 0.85)
	l.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	# 开启深度测试：关掉的话标注会盖在所有几何之上，完全丧失空间感
	l.no_depth_test = false
	add_child(l)


# ---------------------------------------------------------------------- 截图

func _make_shot_dir() -> void:
	var abs_dir := ProjectSettings.globalize_path(SHOT_DIR)
	if not DirAccess.dir_exists_absolute(abs_dir):
		DirAccess.make_dir_recursive_absolute(abs_dir)


func _capture_all() -> void:
	for i in PRESETS.size():
		_apply_preset(i)
		for f in WARMUP_FRAMES:
			await get_tree().process_frame
		await _capture_one("preset_%d" % (i + 1))


func _capture_one(tag: String) -> void:
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	var path := "%s/m2_%s.png" % [SHOT_DIR, tag]
	var err := img.save_png(path)
	print("[M2] 截图 %s err=%d (%dx%d)" % [path, err, img.get_width(), img.get_height()])
