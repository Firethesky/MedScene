extends SceneTree
## M3 验收检查：光照、材质与视觉基调
##
## M3 是全项目唯一「验收项本身是观感」的模块（无死黑、不浮、阴影一致），
## 这类判据没法直接断言。本脚本的做法是把每条观感判据拆成**它成立的机制**：
##
##   观感判据            机制保障（可断言）
##   ────────────────────────────────────────────────────────────────
##   场景无死黑区域   →  环境光来源为 COLOR 且能量在 [0.25, 0.40]
##   阴影方向一致     →  无平行光；全部投影灯是朝下的 SpotLight
##   患者不浮         →  PatientFill 投影开 + 患者胸口落在光锥内 + 环境兜底覆盖
##   材质不成「最亮」 →  台面 albedo 亮度 < 墙面（ART §2 的踩坑记录）
##   灯带能发光       →  自发光峰值 > Glow 阈值 1.10
##   烘焙退路通       →  静态 BoxMesh 全部 add_uv2
##
## 唯一不在此断言的是「1080p 帧率下降 ≤ 15%」：headless 不渲染，测不了。
## 而且该条按字面本就不成立（501→246 fps），ART §6 已说明按「60 fps 预算」判通过。
## 帧时间请用 `dev_m3.tscn --bench` 或 `verify_m12.gd`。
##
## 用法：
##   godot --headless --path . --script res://dev/tools/verify_m3.gd

const SCENE_PATH := "res://scenes/main.tscn"
const CAMERA_ATTRS := "res://resources/camera/camera_attributes.tres"

## 环境光能量的可接受区间。下限对应「无死黑」，上限对应「不把明暗层次压平」。
const AMBIENT_MIN := 0.25
const AMBIENT_MAX := 0.40
## Glow 阈值下限：低于 1.0 时墙面高光也会发光（ART §5.1）
const GLOW_THRESHOLD_MIN := 1.0
const GLOW_THRESHOLD_MAX := 1.25
## SSAO 半径上限：0.7 会在 0.42 m 高的柜门上糊出一圈大暗角（ART §5.1）
const SSAO_RADIUS_MAX := 0.45

## 患者胸口相对站位的偏移。视点 1.20 m，坐姿患者胸口约 1.05 m。
const PATIENT_CHEST_Y := 1.05
## 患者站位到相机的距离（M11 定稿 2.84 m），用于核对 DOF 过渡带
const PATIENT_DISTANCE := 2.84

## 由 build_scene.gd 生成的静态子树。只在这些子树里查 UV2，
## 避免把 Station / PatientStage 等运行时或子场景生成的网格算进来。
const STATIC_ROOTS: Array[String] = [
	"Room", "Partition", "Workbench", "Cabinet", "Backdrop", "Equipment",
]

var _fail := 0
var _scene: Node3D
var _frame := 0


func _initialize() -> void:
	var packed: PackedScene = load(SCENE_PATH)
	if packed == null:
		push_error("[M3] 无法加载 %s" % SCENE_PATH)
		_fail += 1
		quit(1)
		return
	_scene = packed.instantiate() as Node3D
	root.add_child(_scene)


func _process(_delta: float) -> bool:
	_frame += 1
	# 第 1 帧节点尚未进树，global_transform 不可信；第 2 帧再读。
	if _frame < 2:
		return false
	_run()
	quit(0 if _fail == 0 else 1)
	return true


func _run() -> void:
	print("=== M3 验收检查 ===")
	_check_environment()
	_check_lights()
	_check_patient_fill()
	_check_materials()
	_check_uv2()
	_check_camera()
	print("[帧率] 本脚本不测渲染。请用 dev_m3.tscn --bench 或 verify_m12.gd")
	print("=== 结论：%s（失败 %d 项）===" % ["通过" if _fail == 0 else "未通过", _fail])


# ------------------------------------------------------------------ 断言工具

func _ok(cond: bool, msg: String, detail: String = "") -> void:
	var suffix := "" if detail == "" else "（%s）" % detail
	if cond:
		print("  ✓ %s%s" % [msg, suffix])
	else:
		_fail += 1
		print("  ✗ %s%s" % [msg, suffix])


## 感知亮度（Rec.709 系数），用于比较两块材质的明度
func _lum(c: Color) -> float:
	return 0.2126 * c.r + 0.7152 * c.g + 0.0722 * c.b


## 自发光峰值 = emission 最大分量 × 能量倍数。> 1 才会被 Glow 拾取。
func _emission_peak(m: StandardMaterial3D) -> float:
	if m == null or not m.emission_enabled:
		return 0.0
	var peak: float = maxf(m.emission.r, maxf(m.emission.g, m.emission.b))
	return peak * m.emission_energy_multiplier


func _mesh_at(path: String) -> MeshInstance3D:
	var n := _scene.get_node_or_null(path)
	if n == null:
		return null
	if n is MeshInstance3D:
		return n as MeshInstance3D
	for c in n.get_children():
		if c is MeshInstance3D:
			return c as MeshInstance3D
	return null


func _mat_at(path: String) -> StandardMaterial3D:
	var mi := _mesh_at(path)
	if mi == null:
		return null
	return mi.material_override as StandardMaterial3D


func _all_meshes(n: Node, out: Array[MeshInstance3D]) -> void:
	if n is MeshInstance3D:
		out.append(n as MeshInstance3D)
	for c in n.get_children():
		_all_meshes(c, out)


func _find_all(n: Node, cls: String, out: Array[Node]) -> void:
	if n.is_class(cls):
		out.append(n)
	for c in n.get_children():
		_find_all(c, cls, out)


func _count_shapes(n: Node) -> int:
	var c := 0
	if n is CollisionShape3D:
		c += 1
	for ch in n.get_children():
		c += _count_shapes(ch)
	return c


# -------------------------------------------------------------------- 环境

func _check_environment() -> void:
	print("[环境] 无死黑区域 + 后处理基线（ART §5.1）")
	var we := _scene.get_node_or_null("Lighting/WorldEnvironment") as WorldEnvironment
	if we == null or we.environment == null:
		_fail += 1
		print("  ✗ 缺少 WorldEnvironment 或其 environment")
		return
	var env := we.environment

	_ok(env.background_mode == Environment.BG_COLOR, "背景为纯色（室内无天空）")
	_ok(_lum(env.background_color) < 0.10,
		"背景色足够暗，不与墙面争明度", "亮度 %.3f" % _lum(env.background_color))

	# 无死黑的机制：环境光必须真的在兜底，而不是靠「看起来还行」
	_ok(env.ambient_light_source == Environment.AMBIENT_SOURCE_COLOR,
		"环境光来源为 COLOR（不依赖天空）")
	_ok(env.ambient_light_energy >= AMBIENT_MIN and env.ambient_light_energy <= AMBIENT_MAX,
		"环境光能量在 [%.2f, %.2f]（无死黑的兜底强度）" % [AMBIENT_MIN, AMBIENT_MAX],
		"%.2f" % env.ambient_light_energy)
	_ok(_lum(env.ambient_light_color) >= 0.40,
		"环境光颜色足够亮", "亮度 %.3f" % _lum(env.ambient_light_color))

	_ok(env.tonemap_mode == Environment.TONE_MAPPER_ACES, "色调映射为 ACES")
	_ok(absf(env.tonemap_exposure - 1.0) <= 0.01,
		"曝光固定 1.0（转向时不「呼吸」）", "%.2f" % env.tonemap_exposure)

	_ok(env.glow_enabled, "Glow 开启")
	_ok(env.glow_intensity >= 0.25 and env.glow_intensity <= 0.45,
		"Glow 强度在 [0.25, 0.45]（不做全屏柔光）", "%.2f" % env.glow_intensity)
	_ok(env.glow_hdr_threshold >= GLOW_THRESHOLD_MIN and env.glow_hdr_threshold <= GLOW_THRESHOLD_MAX,
		"Glow 阈值在 [%.2f, %.2f]（只让 HDR 元素发光）" % [GLOW_THRESHOLD_MIN, GLOW_THRESHOLD_MAX],
		"%.2f" % env.glow_hdr_threshold)

	_ok(env.ssao_enabled, "SSAO 开启")
	_ok(env.ssao_radius >= 0.25 and env.ssao_radius <= SSAO_RADIUS_MAX,
		"SSAO 半径 ≤ %.2f（0.7 会在柜门糊出暗角）" % SSAO_RADIUS_MAX,
		"%.2f" % env.ssao_radius)
	_ok(env.ssao_intensity >= 1.2 and env.ssao_intensity <= 2.0,
		"SSAO 强度在 [1.2, 2.0]", "%.2f" % env.ssao_intensity)


# -------------------------------------------------------------------- 灯位

func _check_lights() -> void:
	print("[灯位] 灯位表与阴影方向一致性（ART §4.1）")
	var lighting := _scene.get_node_or_null("Lighting") as Node3D
	if lighting == null:
		_fail += 1
		print("  ✗ 缺少 Lighting 节点")
		return

	# 平行光是「阴影方向不一致」的根源：室内用平行光会在墙上留下长阴影。
	var dirs: Array[Node] = []
	_find_all(lighting, "DirectionalLight3D", dirs)
	_ok(dirs.is_empty(), "无平行光（避免不合理的长阴影）", "实际 %d 盏" % dirs.size())

	# 三盏筒灯：主光。位置、能量、角度、投影、朝向逐项核对。
	for i in 3:
		var nm := "Downlight_%d" % (i + 1)
		var s := lighting.get_node_or_null(nm) as SpotLight3D
		if s == null:
			_fail += 1
			print("  ✗ 缺少 %s" % nm)
			continue
		_ok(absf(s.light_energy - 1.2) <= 0.05, "%s 能量 1.2" % nm, "%.2f" % s.light_energy)
		_ok(absf(s.spot_angle - 58.0) <= 0.5, "%s 张角 58°" % nm, "%.1f°" % s.spot_angle)
		_ok(s.shadow_enabled, "%s 投影开启" % nm)
		_ok(s.global_position.y > 2.5, "%s 位于天花板附近" % nm,
			"y=%.2f" % s.global_position.y)
		var axis := -s.global_transform.basis.z
		_ok(axis.y <= -0.9, "%s 光轴朝下（阴影方向一致）" % nm,
			"y 分量 %.3f" % axis.y)

	# 所有投影灯都必须是「朝下」的 SpotLight —— 这是「阴影方向一致」的可判定形式。
	var casters := 0
	var bad_casters := 0
	var spots: Array[Node] = []
	_find_all(lighting, "SpotLight3D", spots)
	for n in spots:
		var l := n as SpotLight3D
		if not l.shadow_enabled:
			continue
		casters += 1
		if (-l.global_transform.basis.z).y > -0.5:
			bad_casters += 1
			print("  ✗ %s 投影但光轴不朝下" % l.name)
	_ok(casters >= 3, "投影灯数量合理", "%d 盏" % casters)
	_ok(bad_casters == 0, "全部投影灯朝下（阴影方向一致）")

	# 药柜灯带补光：发光材质不会照亮周围，必须有配套的 Omni。
	for i in 3:
		var nm := "SlotLed_%d" % (i + 1)
		var o := lighting.get_node_or_null(nm) as OmniLight3D
		if o == null:
			_fail += 1
			print("  ✗ 缺少 %s" % nm)
			continue
		_ok(absf(o.omni_range - 1.1) <= 0.05, "%s 射程 1.1 m" % nm, "%.2f" % o.omni_range)
		_ok(absf(o.light_energy - 0.8) <= 0.05, "%s 能量 0.8" % nm, "%.2f" % o.light_energy)
		_ok(not o.shadow_enabled, "%s 不投影（小范围补光不值得 shadow pass）" % nm)

	# 可见灯具本体：灯光必须有可见来源，否则是「无源之亮」。
	for i in 3:
		var nm := "CeilingFixture_%d" % (i + 1)
		var m := _mat_at("Lighting/%s" % nm)
		_ok(m != null, "%s 存在" % nm)
		if m == null:
			continue
		_ok(_emission_peak(m) > 1.0, "%s 自发光（HDR > 1）" % nm,
			"峰值 %.2f" % _emission_peak(m))


# ---------------------------------------------------------------- 患者补光

func _check_patient_fill() -> void:
	print("[患者] 补光覆盖与投影（T3.4「不浮在场景上」）")
	var lighting := _scene.get_node_or_null("Lighting") as Node3D
	if lighting == null:
		return
	var fill := lighting.get_node_or_null("PatientFill") as SpotLight3D
	if fill == null:
		_fail += 1
		print("  ✗ 缺少 PatientFill（患者是动态物体，拿不到静态光照）")
		return

	_ok(fill.shadow_enabled, "PatientFill 投影开启（患者要有落影才不「浮」）")
	_ok(fill.light_energy >= 0.6, "PatientFill 能量 ≥ 0.6", "%.2f" % fill.light_energy)
	_ok(fill.global_position.y > 2.10,
		"灯具位于窗口上沿之上（第一人称看不到灯具本体）",
		"y=%.2f" % fill.global_position.y)

	var stop_node := _scene.get_node_or_null("Anchors/PatientStop") as Marker3D
	if stop_node == null:
		_fail += 1
		print("  ✗ 缺少 Anchors/PatientStop，无法核对补光覆盖")
		return
	var stop := stop_node.global_position
	var chest := stop + Vector3(0.0, PATIENT_CHEST_Y, 0.0)

	# 光锥内判定：光轴与「灯→患者胸口」的夹角 < 半角
	var to_chest := chest - fill.global_position
	var axis := -fill.global_transform.basis.z
	var cos_a := clampf(axis.dot(to_chest.normalized()), -1.0, 1.0)
	var ang := rad_to_deg(acos(cos_a))
	var half := fill.spot_angle * 0.5
	_ok(ang <= half, "患者胸口落在 PatientFill 光锥内",
		"偏离光轴 %.1f° ≤ 半角 %.1f°" % [ang, half])
	_ok(to_chest.length() <= fill.spot_range, "患者在补光射程内",
		"%.2f m ≤ %.2f m" % [to_chest.length(), fill.spot_range])

	# 侧向兜底：避免补光边缘在患者身上硬截断
	var amb := lighting.get_node_or_null("PatientAmbient") as OmniLight3D
	if amb == null:
		_fail += 1
		print("  ✗ 缺少 PatientAmbient（补光边缘会硬截断）")
	else:
		var d := chest.distance_to(amb.global_position)
		_ok(d <= amb.omni_range, "PatientAmbient 覆盖患者胸口",
			"%.2f m ≤ %.2f m" % [d, amb.omni_range])

	# 站位距离与 DOF 过渡带的关系（M11 定稿：患者落在 51% 处）
	var eye := Vector3(0.0, 1.20, 0.25)
	var dist := Vector2(stop.x - eye.x, stop.z - eye.z).length()
	_ok(absf(dist - PATIENT_DISTANCE) <= 0.10, "患者站位距离约 %.2f m" % PATIENT_DISTANCE,
		"%.2f m" % dist)


# -------------------------------------------------------------------- 材质

func _check_materials() -> void:
	print("[材质] 色板明度关系与光学约定（ART §2/§3）")
	var top := _mat_at("Workbench/Top")
	var wall := _mat_at("Room/WallLeft")
	_ok(top != null, "取到工作台台面材质")
	_ok(wall != null, "取到墙面材质")
	if top != null and wall != null:
		_ok(_lum(top.albedo_color) < _lum(wall.albedo_color),
			"台面比墙面暗（大面积平面不得成为最亮区域）",
			"台面 %.2f < 墙面 %.2f" % [_lum(top.albedo_color), _lum(wall.albedo_color)])
		_ok(absf(top.roughness - 0.9) <= 0.05, "台面全漫反射 roughness 0.9",
			"%.2f" % top.roughness)

	# 玻璃：无碰撞。有碰撞会挡住 M5 的中心射线，而本项目无位移，碰撞无收益。
	var glass := _scene.get_node_or_null("Room/Partition/Glass")
	_ok(glass != null, "存在窗口玻璃")
	if glass != null:
		_ok(not (glass is StaticBody3D), "玻璃不是 StaticBody3D")
		_ok(_count_shapes(glass) == 0, "玻璃无碰撞形状（不挡 M5 射线）",
			"形状 %d 个" % _count_shapes(glass))

	# 灯带：唯一的暖色来源，必须过 Glow 阈值才「亮」得起来
	var led := _mat_at("Cabinet/FineSlot_1/LedStrip")
	_ok(led != null, "取到药柜灯带材质")
	if led != null:
		_ok(led.emission_enabled, "灯带自发光开启")
		_ok(_emission_peak(led) > 1.10, "灯带亮度超过 Glow 阈值 1.10",
			"峰值 %.2f" % _emission_peak(led))
		_ok(led.emission.r > led.emission.b, "灯带为暖色（冷色环境里唯一的高饱和点）",
			"R %.2f / B %.2f" % [led.emission.r, led.emission.b])

	# 交互标记不该再抢注意力（M11 已换成扩散环，静态贴面应压暗）。
	# 色板定稿 (0.12, 0.46, 0.52) 的感知亮度约 0.39 —— 上限取 0.45，
	# 留一点余量，但不允许回到「亮青色贴面」那种抢主体注意力的值。
	var zone := _mat_at("Equipment/ScanZone")
	if zone != null:
		_ok(_lum(zone.albedo_color) < 0.45, "扫描区静态标记已压暗（反馈交给扩散环）",
			"亮度 %.2f" % _lum(zone.albedo_color))


# ---------------------------------------------------------------------- UV2

func _check_uv2() -> void:
	print("[UV2] 烘焙退路就绪（ART §4.2：切烘焙不需重建几何）")
	var total := 0
	var missing := 0
	for r: String in STATIC_ROOTS:
		var n := _scene.get_node_or_null(r)
		if n == null:
			continue
		var meshes: Array[MeshInstance3D] = []
		_all_meshes(n, meshes)
		for mi in meshes:
			var bm := mi.mesh as BoxMesh
			if bm == null:
				continue
			total += 1
			if not bm.add_uv2:
				missing += 1
				print("  - 未开 UV2：%s" % mi.get_path())
	_ok(total > 50, "静态盒体数量合理", "%d 个" % total)
	_ok(missing == 0, "所有静态 BoxMesh 已开 UV2", "缺 %d 个" % missing)


# -------------------------------------------------------------------- 相机

func _check_camera() -> void:
	print("[相机] 后处理参数（ART §5.2 / POLISH §2.2）")
	var attrs := load(CAMERA_ATTRS) as CameraAttributesPractical
	_ok(attrs != null, "camera_attributes.tres 可加载")
	if attrs == null:
		return

	_ok(attrs.dof_blur_far_enabled, "远景虚化开启")
	_ok(not attrs.dof_blur_near_enabled, "近景虚化关闭（否则交互物被糊掉）")
	# M29 修订：far 2.05 → 3.20、transition 1.55 → 1.10。
	# 原值会把 3.08 m 的宣教栏糊掉（梯度差 7.4 倍），而「墙上的标语正视可读」
	# 是需求 §7.2 的硬要求；房间最小墙距 2.95 m，没有任何墙面标语能在 2.05 m 内。
	_ok(absf(attrs.dof_blur_far_distance - 3.20) <= 0.02,
		"far_distance 3.20（交互物与墙面标语都零虚化）",
		"%.2f" % attrs.dof_blur_far_distance)
	_ok(absf(attrs.dof_blur_far_transition - 1.10) <= 0.02,
		"far_transition 1.10（走廊背墙 3.80 m 仍有 55% 虚化）",
		"%.2f" % attrs.dof_blur_far_transition)
	_ok(absf(attrs.dof_blur_amount - 0.09) <= 0.005,
		"amount 0.09（0.14 会把患者糊成全息投影）",
		"%.3f" % attrs.dof_blur_amount)

	# 主场景的相机必须真的挂了这份资源，否则上面的数值只是「文件里的数字」
	var cam: Camera3D = null
	var rig := _scene.get_node_or_null("CameraRig")
	if rig != null:
		var cams: Array[Node] = []
		_find_all(rig, "Camera3D", cams)
		if not cams.is_empty():
			cam = cams[0] as Camera3D
	_ok(cam != null, "主场景存在 Camera3D")
	if cam != null:
		_ok(cam.attributes != null, "相机已挂后处理资源")
		_ok(cam.current, "该相机为当前相机")
