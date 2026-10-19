extends SceneTree
## M2 灰盒生成器（T2.1 / T2.2 / T2.3 + T2.8 静态碰撞）
##
## 为什么用脚本生成而不是手写 .tscn：
##   1. 灰盒的价值在「尺度表」，不在节点树。尺寸集中成常量后，改一个数就能整体
##      重排，手写 .tscn 改尺寸要同步改 6 个 offset，必错。
##   2. 锚点与体块由同一组常量推导，杜绝「锚点飘在体块外面」这种低级错位。
##   3. 生成结果仍是普通 .tscn，后续在编辑器里手工精修完全不受影响。
##
## 代价：重跑本脚本会覆盖 scenes/main.tscn 的人工修改。M2 灰盒定稿后就不再重跑，
## 后续精修直接在场景里做。
##
## 用法：
##   godot --headless --path . --script res://dev/tools/build_m2_graybox.gd

const OUT_SCENE := "res://scenes/main.tscn"

# ============================================================ 尺度表（T2.1）
# 所有数值单位为米。改这里 = 改整个房间。

## 视点高度（坐姿）
const EYE_HEIGHT := 1.20
## 药师座位位置（Z 向；X 固定为 0）
const SEAT_Z := 0.25
## 工作台台面高度
const DESK_TOP := 0.78
## 窗口台面高度（需求：窗口台面 1.00 m）
const SILL_TOP := 1.00
## 递药口高度（台面到玻璃下沿）
const PASS_H := 0.25

## 房间净尺寸
const ROOM_W := 6.0
const ROOM_D := 5.7
const ROOM_H := 3.0
## 房间 Z 范围
const ROOM_Z_MIN := -3.6
const ROOM_Z_MAX := 2.1
## 隔断平面 Z
const PART_Z := -1.45
## 隔断厚度
const PART_T := 0.12
## 窗口开口半宽 / 上沿高度
const WIN_HALF_W := 1.05
const WIN_TOP := 2.10

## 工作台
const DESK_W := 3.2
const DESK_NEAR_Z := -0.05
const DESK_FAR_Z := -0.95
## 窗口台面
const SILL_W := 2.3
const SILL_NEAR_Z := -0.95
const SILL_FAR_Z := -1.70

## 药柜：柜体范围
## 居中放正（需求 3.1「身后药柜」）。首版为了迁就 M4 的 ±120° 偏航限位把它左移了，
## 结果既没解决「中心射线对不准格位」的问题，又在对侧留下一大片空墙。
## 正确解法是放开偏航限位，见 docs/SPACE.md §6。
const CAB_X_MIN := -1.35
const CAB_X_MAX := 1.35
const CAB_Y_MIN := 0.10
const CAB_Y_MAX := 2.10
const CAB_FRONT_Z := 1.55
const CAB_DEPTH := 0.50
## 药柜 3 列中心（列宽 0.90）
const CAB_COL_X: Array[float] = [-0.90, 0.0, 0.90]
## 药柜 4 行中心
const CAB_ROW_Y: Array[float] = [0.325, 0.80, 1.30, 1.815]
## 精细格位所在行索引（中间行）
const FINE_ROW := 2

## 患者
const PATIENT_STOP_X := 0.25
const PATIENT_STOP_Z := -2.55
const PATIENT_ENTRY_X := 2.30


var _mat_cache: Dictionary = {}


func _initialize() -> void:
	print("[M2] 开始生成灰盒")
	var main := Node3D.new()
	main.name = "Main"

	_build_shell(main)
	_build_workbench(main)
	_build_cabinet(main)
	_build_equipment(main)
	_build_anchors(main)
	_build_temp_light(main)

	_assign_owner(main, main)
	_save(main)
	# 生成树未挂进 SceneTree，退出前必须手动释放，否则引擎会报一堆 RID 泄漏警告，
	# 把真正的错误淹没掉。
	main.free()
	quit()


# ------------------------------------------------------------------ 房间外壳

func _build_shell(root: Node3D) -> void:
	var shell := Node3D.new()
	shell.name = "Room"
	root.add_child(shell)

	var z_center := (ROOM_Z_MIN + ROOM_Z_MAX) * 0.5
	var z_span := ROOM_Z_MAX - ROOM_Z_MIN

	_box(shell, "Floor", Vector3(ROOM_W, 0.1, z_span),
		Vector3(0, -0.05, z_center), _mat("floor", Color(0.20, 0.21, 0.23)))
	# 天花板不投射阴影。
	# 方向光从房间外部射入，吊顶一挡，整个房间就落在阴影里 —— 首版灰盒截图全黑
	# 就是这个原因。灰盒阶段的标准做法：吊顶不投影，方向光穿透后仍能在地面与
	# 物件上形成投影关系。M3 换烘焙光照后此设置无意义。
	var ceiling := _box(shell, "Ceiling", Vector3(ROOM_W, 0.1, z_span),
		Vector3(0, ROOM_H + 0.05, z_center), _mat("wall", Color(0.50, 0.51, 0.53)))
	var ceiling_mesh: MeshInstance3D = ceiling.get_node("Mesh")
	ceiling_mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

	var wall_m := _mat("wall", Color(0.50, 0.51, 0.53))
	_box(shell, "WallLeft", Vector3(0.1, ROOM_H, z_span),
		Vector3(-ROOM_W * 0.5 - 0.05, ROOM_H * 0.5, z_center), wall_m)
	_box(shell, "WallRight", Vector3(0.1, ROOM_H, z_span),
		Vector3(ROOM_W * 0.5 + 0.05, ROOM_H * 0.5, z_center), wall_m)
	_box(shell, "WallFront", Vector3(ROOM_W, ROOM_H, 0.1),
		Vector3(0, ROOM_H * 0.5, ROOM_Z_MIN - 0.05), wall_m)
	_box(shell, "WallBack", Vector3(ROOM_W, ROOM_H, 0.1),
		Vector3(0, ROOM_H * 0.5, ROOM_Z_MAX + 0.05), wall_m)

	_build_partition(shell)


func _build_partition(parent: Node3D) -> void:
	var part := Node3D.new()
	part.name = "Partition"
	parent.add_child(part)

	var part_m := _mat("partition", Color(0.62, 0.63, 0.65))
	var side_w := ROOM_W * 0.5 - WIN_HALF_W
	var side_x := (ROOM_W * 0.5 + WIN_HALF_W) * 0.5

	_box(part, "PartLeft", Vector3(side_w, ROOM_H, PART_T),
		Vector3(-side_x, ROOM_H * 0.5, PART_Z), part_m)
	_box(part, "PartRight", Vector3(side_w, ROOM_H, PART_T),
		Vector3(side_x, ROOM_H * 0.5, PART_Z), part_m)
	# 窗口下墙：台面以下实体，避免玩家从窗口看到腿
	_box(part, "PartBelowWindow", Vector3(WIN_HALF_W * 2.0, SILL_TOP, PART_T),
		Vector3(0, SILL_TOP * 0.5, PART_Z), part_m)
	# 窗口上墙
	var above_h := ROOM_H - WIN_TOP
	_box(part, "PartAboveWindow", Vector3(WIN_HALF_W * 2.0, above_h, PART_T),
		Vector3(0, WIN_TOP + above_h * 0.5, PART_Z), part_m)

	# 玻璃：无碰撞。有碰撞会挡住 M5 的射线，且本项目无位移，碰撞无收益。
	var glass_h := WIN_TOP - (SILL_TOP + PASS_H)
	_box(part, "Glass", Vector3(WIN_HALF_W * 2.0, glass_h, 0.02),
		Vector3(0, SILL_TOP + PASS_H + glass_h * 0.5, PART_Z),
		_mat("glass", Color(0.72, 0.80, 0.86, 0.18), 0.05, true), false)

	# 窗口台面：跨隔断两侧各探出一段，药师侧 0.50 m、患者侧 0.25 m
	var sill_center_z := (SILL_NEAR_Z + SILL_FAR_Z) * 0.5
	var sill_d := SILL_NEAR_Z - SILL_FAR_Z
	_box(part, "WindowSill", Vector3(SILL_W, 0.06, sill_d),
		Vector3(0, SILL_TOP - 0.03, sill_center_z), _mat("desk", Color(0.38, 0.40, 0.43)))


# -------------------------------------------------------------------- 工作台

func _build_workbench(root: Node3D) -> void:
	var bench := Node3D.new()
	bench.name = "Workbench"
	root.add_child(bench)

	var top_c := Vector3(0, DESK_TOP - 0.03, (DESK_NEAR_Z + DESK_FAR_Z) * 0.5)
	var top_d := DESK_NEAR_Z - DESK_FAR_Z
	_box(bench, "Top", Vector3(DESK_W, 0.06, top_d), top_c,
		_mat("desk", Color(0.38, 0.40, 0.43)))

	var leg_h := DESK_TOP - 0.06
	var leg_x := DESK_W * 0.5 - 0.10
	var leg_m := _mat("metal", Color(0.24, 0.25, 0.27), 0.6)
	for i in 2:
		var sx := -leg_x if i == 0 else leg_x
		_box(bench, "LegL%d" % i, Vector3(0.07, leg_h, 0.07),
			Vector3(sx, leg_h * 0.5, DESK_NEAR_Z - 0.08), leg_m)
		_box(bench, "LegR%d" % i, Vector3(0.07, leg_h, 0.07),
			Vector3(sx, leg_h * 0.5, DESK_FAR_Z + 0.08), leg_m)


# ---------------------------------------------------------------------- 药柜

func _build_cabinet(root: Node3D) -> void:
	var cab := Node3D.new()
	cab.name = "Cabinet"
	root.add_child(cab)

	var body_m := _mat("cabinet", Color(0.28, 0.29, 0.31))
	var cab_w := CAB_X_MAX - CAB_X_MIN
	var cab_cx := (CAB_X_MIN + CAB_X_MAX) * 0.5
	var cab_h := CAB_Y_MAX - CAB_Y_MIN
	var cab_cy := (CAB_Y_MIN + CAB_Y_MAX) * 0.5
	var cab_cz := CAB_FRONT_Z + CAB_DEPTH * 0.5

	# 背板 + 两侧板 + 顶底板：做成开放格架，而不是实心体块。
	# 实心体块 + 贴面无法表现「凹进去的格位」，灰盒阶段就会误判观感。
	_box(cab, "Back", Vector3(cab_w, cab_h, 0.04),
		Vector3(cab_cx, cab_cy, CAB_FRONT_Z + CAB_DEPTH - 0.02), body_m)
	_box(cab, "SideLeft", Vector3(0.04, cab_h, CAB_DEPTH),
		Vector3(CAB_X_MIN + 0.02, cab_cy, cab_cz), body_m)
	_box(cab, "SideRight", Vector3(0.04, cab_h, CAB_DEPTH),
		Vector3(CAB_X_MAX - 0.02, cab_cy, cab_cz), body_m)

	# 水平层板：4 行格位的分隔
	var shelf_ys: Array[float] = [CAB_Y_MIN, 0.55, 1.05, 1.55, CAB_Y_MAX]
	for y: float in shelf_ys:
		_box(cab, "Shelf_%d" % int(y * 100), Vector3(cab_w - 0.08, 0.04, CAB_DEPTH),
			Vector3(cab_cx, y, cab_cz), body_m)

	# 内部竖隔板：把柜体分成 3 列
	for x: float in [-0.45, 0.45]:
		_box(cab, "Divider_%d" % int(-x * 100), Vector3(0.04, cab_h - 0.08, CAB_DEPTH),
			Vector3(x, cab_cy, cab_cz), body_m)

	_build_cabinet_slots(cab)


func _build_cabinet_slots(cab: Node3D) -> void:
	var frosted := _mat("frosted", Color(0.74, 0.78, 0.82, 0.55), 0.35, true)
	var inner := _mat("slot_inner", Color(0.10, 0.11, 0.12))
	var led := _mat("led", Color(1.0, 0.93, 0.80), 0.4, false, Color(1.0, 0.88, 0.68) * 1.6)
	var plate := _mat("label_plate", Color(0.85, 0.86, 0.88), 0.7)

	# 中间行 = 精细格位：内衬 + 标签板 + 灯带，无柜门
	# 其余 3 行 = 磨砂柜门（需求 3.2：其余格位封闭或磨砂）
	var fine_y: float = CAB_ROW_Y[FINE_ROW]
	for i in CAB_COL_X.size():
		var cx: float = CAB_COL_X[i]
		var slot := Node3D.new()
		slot.name = "FineSlot_%d" % (i + 1)
		cab.add_child(slot)

		# 格位内衬（贴在后板上，压暗内部，让格位有纵深）
		_box(slot, "Liner", Vector3(0.80, 0.40, 0.02),
			Vector3(cx, fine_y, CAB_FRONT_Z + 0.10), inner, false)
		# 标签板：压在层板前沿，模拟药名标牌
		_box(slot, "LabelPlate", Vector3(0.26, 0.06, 0.012),
			Vector3(cx - 0.24, fine_y - 0.16, CAB_FRONT_Z + 0.004), plate, false)
		# 灯带：格位顶部内侧，向下打亮标签
		_box(slot, "LedStrip", Vector3(0.78, 0.012, 0.02),
			Vector3(cx, fine_y + 0.21, CAB_FRONT_Z + 0.03), led, false)

	# 磨砂柜门
	var closed_rows: Array[float] = [CAB_ROW_Y[0], CAB_ROW_Y[1], CAB_ROW_Y[3]]
	var closed_h: Array[float] = [0.38, 0.42, 0.44]
	for r in closed_rows.size():
		for i in CAB_COL_X.size():
			var cx: float = CAB_COL_X[i]
			_box(cab, "Door_%d_%d" % [r, i], Vector3(0.84, closed_h[r], 0.02),
				Vector3(cx, closed_rows[r], CAB_FRONT_Z - 0.002), frosted, false)


# -------------------------------------------------------------------- 台面设备

func _build_equipment(root: Node3D) -> void:
	var eq := Node3D.new()
	eq.name = "Equipment"
	root.add_child(eq)

	var dev_m := _mat("device", Color(0.17, 0.18, 0.20), 0.5)
	var screen_m := _mat("screen", Color(0.06, 0.09, 0.12), 0.3, false, Color(0.10, 0.30, 0.42))
	var accent := _mat("accent", Color(0.08, 0.42, 0.52), 0.5, false, Color(0.10, 0.55, 0.68))
	var tray_m := _mat("tray", Color(0.30, 0.33, 0.36), 0.7)

	# --- 显示器（左后）---
	var mon_x := -0.80
	var mon_z := -0.72
	_box(eq, "MonitorBase", Vector3(0.26, 0.03, 0.18),
		Vector3(mon_x, DESK_TOP + 0.015, mon_z), dev_m)
	_box(eq, "MonitorStand", Vector3(0.05, 0.15, 0.05),
		Vector3(mon_x, DESK_TOP + 0.09, mon_z), dev_m)
	var panel := _box(eq, "MonitorPanel", Vector3(0.56, 0.33, 0.03),
		Vector3(mon_x, DESK_TOP + 0.365, mon_z), dev_m)
	panel.rotation_degrees = Vector3(-8, 0, 0)
	var scr := _box(eq, "MonitorScreen", Vector3(0.52, 0.29, 0.004),
		Vector3(mon_x, DESK_TOP + 0.365, mon_z + 0.017), screen_m, false)
	scr.rotation_degrees = Vector3(-8, 0, 0)

	# --- 叫号面板（左前）---
	var call_x := -0.80
	var call_z := -0.30
	_box(eq, "CallPanelBase", Vector3(0.24, 0.03, 0.18),
		Vector3(call_x, DESK_TOP + 0.015, call_z), dev_m)
	var face := _box(eq, "CallPanelFace", Vector3(0.22, 0.10, 0.16),
		Vector3(call_x, DESK_TOP + 0.075, call_z), dev_m)
	face.rotation_degrees = Vector3(-30, 0, 0)
	var btn := _box(eq, "CallPanelButton", Vector3(0.06, 0.012, 0.06),
		Vector3(call_x, DESK_TOP + 0.125, call_z + 0.03), accent, false)
	btn.rotation_degrees = Vector3(-30, 0, 0)

	# --- 药品暂存区（中前）---
	_box(eq, "DrugStagingTray", Vector3(0.40, 0.02, 0.28),
		Vector3(-0.10, DESK_TOP + 0.01, -0.30), tray_m)

	# --- 扫描仪（右后）---
	var sc_x := 0.85
	var sc_z := -0.68
	_box(eq, "ScannerBase", Vector3(0.36, 0.08, 0.28),
		Vector3(sc_x, DESK_TOP + 0.04, sc_z), dev_m)
	var head := _box(eq, "ScannerHead", Vector3(0.32, 0.12, 0.16),
		Vector3(sc_x, DESK_TOP + 0.14, sc_z + 0.02), dev_m)
	head.rotation_degrees = Vector3(-15, 0, 0)
	var beam := _box(eq, "ScannerBeam", Vector3(0.24, 0.004, 0.02),
		Vector3(sc_x, DESK_TOP + 0.082, sc_z + 0.10), accent, false)
	beam.rotation_degrees = Vector3(-15, 0, 0)

	# --- 扫描区（右前，药品放置位）---
	_box(eq, "ScanZone", Vector3(0.32, 0.006, 0.24),
		Vector3(sc_x, DESK_TOP + 0.003, -0.32), accent, false)

	# --- 交付区（窗口台面）---
	_box(eq, "DeliveryZone", Vector3(0.36, 0.006, 0.22),
		Vector3(0.25, SILL_TOP + 0.003, -1.20), accent, false)


# ---------------------------------------------------------------------- 锚点

func _build_anchors(root: Node3D) -> void:
	var anchors := Node3D.new()
	anchors.name = "Anchors"
	root.add_child(anchors)

	var table := {
		"CameraAnchor": Vector3(0, EYE_HEIGHT, SEAT_Z),
		"PatientEntry": Vector3(PATIENT_ENTRY_X, 0, PATIENT_STOP_Z),
		"PatientStop": Vector3(PATIENT_STOP_X, 0, PATIENT_STOP_Z),
		"CallPanel": Vector3(-0.80, DESK_TOP + 0.08, -0.28),
		"Monitor": Vector3(-0.80, DESK_TOP + 0.36, -0.70),
		"DrugStaging": Vector3(-0.10, DESK_TOP + 0.02, -0.30),
		"Scanner": Vector3(0.85, DESK_TOP + 0.14, -0.68),
		"ScanArea": Vector3(0.85, DESK_TOP + 0.01, -0.32),
		"DeliveryArea": Vector3(0.25, SILL_TOP + 0.01, -1.20),
		"CabinetSlot_1": Vector3(CAB_COL_X[0], CAB_ROW_Y[FINE_ROW], CAB_FRONT_Z - 0.02),
		"CabinetSlot_2": Vector3(CAB_COL_X[1], CAB_ROW_Y[FINE_ROW], CAB_FRONT_Z - 0.02),
		"CabinetSlot_3": Vector3(CAB_COL_X[2], CAB_ROW_Y[FINE_ROW], CAB_FRONT_Z - 0.02),
	}
	for n: String in table:
		var m := Marker3D.new()
		m.name = n
		m.position = table[n]
		m.gizmo_extents = 0.08
		anchors.add_child(m)


# ------------------------------------------------------------------ 临时光照

func _build_temp_light(root: Node3D) -> void:
	# M3 会整体重做光照。这里只保证灰盒可读：一盏主光给方向感，
	# 两盏补光避免背光面死黑，外加一个环境光兜底。
	var lights := Node3D.new()
	lights.name = "TempLighting"
	root.add_child(lights)

	# 环境光：灰盒阶段用纯色环境光而不是天空盒，避免天空色干扰对材质的判断
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.04, 0.05, 0.06)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.55, 0.62, 0.72)
	env.ambient_light_energy = 0.12
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	var we := WorldEnvironment.new()
	we.name = "TempWorldEnvironment"
	we.environment = env
	lights.add_child(we)

	var key := DirectionalLight3D.new()
	key.name = "TempKeyLight"
	key.rotation_degrees = Vector3(-48, -35, 0)
	key.light_energy = 0.45
	key.shadow_enabled = true
	lights.add_child(key)

	# 窗口侧补光：M3 §5.2-2 的「动态患者光照不匹配」问题从这个前提开始验证
	var fill_window := OmniLight3D.new()
	fill_window.name = "TempWindowFill"
	fill_window.position = Vector3(0, 2.4, -2.2)
	fill_window.omni_range = 5.5
	fill_window.light_energy = 0.55
	lights.add_child(fill_window)

	# 工作台上方补光：让台面设备（扫描仪、显示器）有可读的明暗层次
	var fill_desk := OmniLight3D.new()
	fill_desk.name = "TempDeskFill"
	fill_desk.position = Vector3(0, 2.3, -0.3)
	fill_desk.omni_range = 4.5
	fill_desk.light_energy = 0.25
	lights.add_child(fill_desk)


# -------------------------------------------------------------------- helpers

## 建一个盒体。collide = true 时返回 StaticBody3D（含 MeshInstance3D + CollisionShape3D），
## 否则返回普通 Node3D 容器。
func _box(parent: Node3D, node_name: String, size: Vector3, center: Vector3,
		material: Material, collide: bool = true) -> Node3D:
	var holder: Node3D
	if collide:
		holder = StaticBody3D.new()
	else:
		holder = Node3D.new()
	holder.name = node_name
	holder.position = center
	parent.add_child(holder)

	var mi := MeshInstance3D.new()
	mi.name = "Mesh"
	var mesh := BoxMesh.new()
	mesh.size = size
	# 为 M3 的 LightmapGI 预留 UV2，避免到时候返工重建全部几何
	mesh.add_uv2 = true
	mi.mesh = mesh
	mi.material_override = material
	holder.add_child(mi)

	if collide:
		var cs := CollisionShape3D.new()
		cs.name = "Shape"
		var shape := BoxShape3D.new()
		shape.size = size
		cs.shape = shape
		holder.add_child(cs)

	return holder


## 材质缓存：同一 key 复用同一个 StandardMaterial3D 实例，减少 .tscn 里的资源数量。
func _mat(key: String, color: Color, roughness: float = 0.9,
		transparent: bool = false, emission: Color = Color(0, 0, 0)) -> StandardMaterial3D:
	if _mat_cache.has(key):
		var cached: StandardMaterial3D = _mat_cache[key]
		return cached

	var m := StandardMaterial3D.new()
	m.albedo_color = color
	m.roughness = roughness
	if transparent:
		m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		m.cull_mode = BaseMaterial3D.CULL_DISABLED
	if emission != Color(0, 0, 0):
		m.emission_enabled = true
		m.emission = emission
		m.emission_energy_multiplier = 1.0
	_mat_cache[key] = m
	return m


## PackedScene 只打包 owner 指向场景根的节点。程序化建树必须逐层补 owner，
## 否则保存出来的 .tscn 只有一个空根节点。
func _assign_owner(root: Node, node: Node) -> void:
	for child in node.get_children():
		child.owner = root
		_assign_owner(root, child)


func _save(root: Node3D) -> void:
	var packed := PackedScene.new()
	var pack_err := packed.pack(root)
	if pack_err != OK:
		push_error("[M2] pack 失败 err=%d" % pack_err)
		return
	var save_err := ResourceSaver.save(packed, OUT_SCENE)
	print("[M2] 保存 %s err=%d 节点数=%d" % [OUT_SCENE, save_err, _count(root)])
	if save_err != OK:
		push_error("[M2] 保存失败")


func _count(n: Node) -> int:
	var total := 1
	for c in n.get_children():
		total += _count(c)
	return total
