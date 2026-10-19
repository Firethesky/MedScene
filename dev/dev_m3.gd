extends Node3D
## M3 验收场景：光照、材质与视觉基调
##
## 验收项（DESIGN M3）：
##   1. 场景无死黑区域
##   2. 静态几何的阴影方向一致
##   3. 患者在窗口前不显得「浮在场景上」
##   4. 1080p 下帧率下降不超过 15%
##
## 操作：
##   1–4   切换预设视角
##   G     Glow 开关        （对比「灯带发光」是否有必要）
##   D     DOF 开关         （对比远景虚化）
##   S     SSAO 开关        （对比接触阴影）
##   P     截图
##   按住右键  自由环顾
##
## 命令行：
##   --shot   依次截 4 个视角后退出
##   --bench  连测「全开 / 关后处理」两种配置的帧率，用于量化后处理成本

const SHOT_DIR := "res://dev/shots"
const WARMUP_FRAMES := 8
const BENCH_SECONDS := 5.0
const CAMERA_ATTRS := "res://resources/camera/camera_attributes.tres"

const PRESETS: Array[Dictionary] = [
	{"name": "① 正视窗口（含患者）", "yaw": 0.0, "pitch": -4.0},
	{"name": "② 工作台特写", "yaw": -22.0, "pitch": -22.0},
	{"name": "③ 正对药柜", "yaw": 178.0, "pitch": 2.0},
	{"name": "④ 侧向 90°", "yaw": 90.0, "pitch": -4.0},
]

@onready var _cam: Camera3D = $Camera
@onready var _hud: Label = $HUD/Root/Panel/Label
@onready var _anchor: Marker3D = $Main/Anchors/CameraAnchor
@onready var _env: Environment = ($Main/Lighting/WorldEnvironment as WorldEnvironment).environment

var _preset := 0
var _yaw := 0.0
var _pitch := -4.0
var _looking := false

var _bench := false
var _bench_phase := 0
var _bench_t := 0.0
var _bench_frames := 0
var _bench_min := 99999.0


func _ready() -> void:
	_make_shot_dir()
	_add_patient()
	# 同上：抢回验收场景自己的相机
	_cam.current = true
	_apply_preset(0)

	var args := OS.get_cmdline_user_args()
	if "--shot" in args:
		await _capture_all()
		get_tree().quit()
	elif "--bench" in args:
		DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
		_attrs = _cam.attributes
		_bench = true


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo:
		var k := event as InputEventKey
		var idx := k.keycode - KEY_1
		if idx >= 0 and idx < PRESETS.size():
			_apply_preset(idx)
			return
		match k.keycode:
			KEY_P:
				_capture_one("manual")
			KEY_G:
				_env.glow_enabled = not _env.glow_enabled
			KEY_D:
				_cam.attributes = null if _cam.attributes != null else load(CAMERA_ATTRS)
			KEY_S:
				_env.ssao_enabled = not _env.ssao_enabled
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
	if _bench:
		_bench_tick(delta)


func _apply_preset(idx: int) -> void:
	_preset = idx
	var p: Dictionary = PRESETS[idx]
	_yaw = p["yaw"]
	_pitch = p["pitch"]
	_cam.position = _anchor.global_position
	_apply_transform()


func _apply_transform() -> void:
	_cam.rotation_degrees = Vector3(_pitch, _yaw, 0)


func _update_hud() -> void:
	var p: Dictionary = PRESETS[_preset]
	_hud.text = "M3 光照自检 · %s\n偏航 %.0f°  俯仰 %.0f°\n\n" % [p["name"], _yaw, _pitch] \
		+ "1–4 视角  G Glow  D DOF  S SSAO\n右键拖动环顾  P 截图\n\n" \
		+ "当前：Glow %s / DOF %s / SSAO %s" % [
			"开" if _env.glow_enabled else "关",
			"开" if _cam.attributes != null else "关",
			"开" if _env.ssao_enabled else "关",
		]


# ---------------------------------------------------------------- 患者与接地

func _add_patient() -> void:
	# 占位患者。M9 会换成正式模型，此处只为验证「动态物体在静态光照下不脱节」。
	var body := MeshInstance3D.new()
	body.name = "PatientPlaceholder"
	var cm := CapsuleMesh.new()
	cm.radius = 0.24
	cm.height = 1.70
	body.mesh = cm
	body.position = Vector3(0.25, 0.85, -2.55)
	var pm := StandardMaterial3D.new()
	pm.albedo_color = Color(0.52, 0.58, 0.64)
	pm.roughness = 0.85
	body.material_override = pm
	add_child(body)

	# 关于「假接触阴影」——DESIGN M3/T3.4 原本建议在患者脚下贴一张径向渐变贴片。
	# 实测否决：视点 1.20 m、窗口台面 1.00 m、患者距台面 1.1 m，视线越过台面前沿后
	# 在患者位置的高度约 0.91 m —— 患者的脚和脚下地面从头到尾不在画面内，
	# 贴片是白做的。真正决定「浮不浮」的是光照匹配，而本项目走实时灯光路线，
	# PatientFill 这盏聚光灯本身就会给患者投下真实阴影，落在其身后的墙上，
	# 那面墙正是窗口里能看到的背景。所以这一项不需要额外手段。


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
	# 额外两张 A/B：关掉后处理，用于判断 Glow/SSAO 的实际贡献
	_apply_preset(0)
	_env.glow_enabled = false
	_env.ssao_enabled = false
	_cam.attributes = null
	for f in WARMUP_FRAMES:
		await get_tree().process_frame
	await _capture_one("nopost")


func _capture_one(tag: String) -> void:
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	var path := "%s/m3_%s.png" % [SHOT_DIR, tag]
	var err := img.save_png(path)
	print("[M3] 截图 %s err=%d" % [path, err])


# ------------------------------------------------------------------ 帧率实测
#
# 逐项关闭后处理，分离每项的成本。
# 这组数据直接对应 M12 的三档降级预案：知道关掉哪一项能换回多少毫秒，
# 演示前掉帧时才有的放矢。

const BENCH_PHASES: Array[String] = [
	"全开（光照+Glow+SSAO+DOF）",
	"关 Glow",
	"关 SSAO",
	"关 DOF",
	"仅光照（三者全关）",
]

var _attrs: CameraAttributes


func _apply_bench_phase(i: int) -> void:
	_env.glow_enabled = true
	_env.ssao_enabled = true
	_cam.attributes = _attrs
	match i:
		1:
			_env.glow_enabled = false
		2:
			_env.ssao_enabled = false
		3:
			_cam.attributes = null
		4:
			_env.glow_enabled = false
			_env.ssao_enabled = false
			_cam.attributes = null


func _bench_tick(delta: float) -> void:
	_bench_t += delta
	if _bench_t > 1.0:
		_bench_frames += 1
		_bench_min = minf(_bench_min, 1.0 / maxf(delta, 0.00001))
	if _bench_t < BENCH_SECONDS + 1.0:
		return

	var avg := float(_bench_frames) / (_bench_t - 1.0)
	var ms := 1000.0 / maxf(avg, 1.0)
	print("[BENCH] %-28s avg=%4.0f fps (%.2f ms/frame) min=%3.0f fps"
		% [BENCH_PHASES[_bench_phase], avg, ms, _bench_min])

	_bench_phase += 1
	if _bench_phase >= BENCH_PHASES.size():
		get_tree().quit()
		return
	_apply_bench_phase(_bench_phase)
	_bench_t = 0.0
	_bench_frames = 0
	_bench_min = 99999.0
