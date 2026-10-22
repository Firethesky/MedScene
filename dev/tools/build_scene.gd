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
##   godot --headless --path . --script res://dev/tools/build_scene.gd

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

## 磨砂柜门差异表（M11 · T11.2）
##
## 9 扇门完全一致是「复制粘贴」最明显的来源。差异不能靠随机：
## 随机会让每次重建都长得不一样，截图无法对比，验收也无法断言。
## 所以写成确定性的表，每扇门声明自己的明度档、分缝数、是否装标签牌、把手在哪一侧。
##   tone   磨砂玻璃明度档 0/1/2
##   split  1 = 整扇，2 = 对开两扇
##   label  是否装标签牌（药名卡槽）
##   handle 把手侧：-1 靠左内沿，1 靠右内沿
##
## **刻意不做「半开门」**：第一版做了两扇 6–8° 半开的门，结果在透明材质下
## 门内是一块纯黑的空格，读起来是「这扇门掉了」而不是「门没关严」。
## 没有柜内细节支撑时，半开是负资产 —— 需求 3.2 也只要「封闭或磨砂」。
const DOOR_VARIANTS: Array[Dictionary] = [
	{"row": 0, "col": 0, "tone": 1, "split": 2, "label": false, "handle": -1},
	{"row": 0, "col": 1, "tone": 0, "split": 1, "label": true, "handle": 1},
	{"row": 0, "col": 2, "tone": 2, "split": 1, "label": false, "handle": -1},
	{"row": 1, "col": 0, "tone": 2, "split": 1, "label": false, "handle": 1},
	{"row": 1, "col": 1, "tone": 1, "split": 2, "label": false, "handle": -1},
	{"row": 1, "col": 2, "tone": 0, "split": 1, "label": true, "handle": 1},
	{"row": 3, "col": 0, "tone": 0, "split": 1, "label": true, "handle": -1},
	{"row": 3, "col": 1, "tone": 2, "split": 1, "label": false, "handle": 1},
	{"row": 3, "col": 2, "tone": 1, "split": 2, "label": false, "handle": -1},
]

## 患者
const PATIENT_STOP_X := 0.25
const PATIENT_STOP_Z := -2.55
const PATIENT_ENTRY_X := 2.30

## 显示器（M28）：位置与朝向。
##
## 需求 §7.1 三条：略向右移（仍偏左）、屏幕法线指向药师视点、修面片错位。
## 视点在 `(0, 1.20, 0.25)`，屏幕中心在 `(−0.65, 1.145, −0.72)`：
## 水平夹角 `atan2(0.65, 0.97) ≈ 34°`，仰角 `atan2(0.055, 1.169) ≈ 2.7°`。
##
## 俯角从 V2 的 −8° 改到 −3°：−8° 是「显示器略低于视线」的观感选择，
## 而 V3 要求法线指向视点 —— 保持 −8° 会让法线比视线高 5.3°，
## 正好卡在验收判据「法线与视线夹角 < 5°」之外。
const MON_X := -0.65
const MON_Z := -0.72
const MON_YAW := 34.0
const MON_PITCH := -3.0


var _mat_cache: Dictionary = {}


func _initialize() -> void:
	print("[M2] 开始生成灰盒")
	var main := Node3D.new()
	main.name = "Main"

	_build_shell(main)
	_build_backdrop(main)
	_build_workbench(main)
	_build_cabinet(main)
	_build_equipment(main)
	_build_desk_props(main)
	_build_anchors(main)
	_build_camera_rig(main)
	_build_interaction(main)
	_build_patient(main)
	_build_station(main)
	_build_step_guide(main)
	_build_signs(main)
	_build_lighting(main)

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
		Vector3(0, -0.05, z_center), _mat("floor", Color(0.30, 0.33, 0.37)))
	# 天花板不投射阴影。
	# 方向光从房间外部射入，吊顶一挡，整个房间就落在阴影里 —— 首版灰盒截图全黑
	# 就是这个原因。灰盒阶段的标准做法：吊顶不投影，方向光穿透后仍能在地面与
	# 物件上形成投影关系。M3 换烘焙光照后此设置无意义。
	var ceiling := _box(shell, "Ceiling", Vector3(ROOM_W, 0.1, z_span),
		Vector3(0, ROOM_H + 0.05, z_center), _mat("wall", Color(0.70, 0.74, 0.78)))
	var ceiling_mesh: MeshInstance3D = ceiling.get_node("Mesh")
	ceiling_mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

	var wall_m := _mat("wall", Color(0.70, 0.74, 0.78))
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

	var part_m := _mat("partition", Color(0.80, 0.84, 0.88))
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
		_mat("glass", Color(0.78, 0.88, 0.95, 0.12), 0.05, true), false)

	# 窗口台面：跨隔断两侧各探出一段，药师侧 0.50 m、患者侧 0.25 m
	var sill_center_z := (SILL_NEAR_Z + SILL_FAR_Z) * 0.5
	var sill_d := SILL_NEAR_Z - SILL_FAR_Z
	_box(part, "WindowSill", Vector3(SILL_W, 0.06, sill_d),
		Vector3(0, SILL_TOP - 0.03, sill_center_z), _mat("desk", Color(0.50, 0.49, 0.48)))


# ------------------------------------------------------- 窗口外的走廊暗示（M11）

## T11.1 的背景纵深。
##
## 改造前窗口外是 3.85 m 处的一面纯色墙：患者站在它前面，人像「浮」在背景上；
## DOF 也没有远景层可以虚化，远近关系全靠明度猜。
##
## 这里的做法是**先压暗、再分层**：
##   1. 整面背墙压暗一档（0.52 vs 房间的 0.70）。远处的墙本来就该比近处暗 ——
##      第一版只加了灯没压暗，结果走廊比室内还亮，窗口读起来像一块发光灯箱。
##   2. 墙裙做到 1.05 m 并配深色压条。窗口在坐姿视点下只露出 y≈0.75 以上，
##      墙裙必须做到这个高度才看得见，否则「横向分层」等于没做。
##   3. 门 + 灯箱 + 公告栏 —— 纵深、第二个光源、窗口右半边的落点。
##
## 全部不做碰撞：玩家不会走过去，交互射线也只查第 3 层。
func _build_backdrop(root: Node3D) -> void:
	var bg := Node3D.new()
	bg.name = "Backdrop"
	root.add_child(bg)

	var z_mid := (ROOM_Z_MIN + PART_Z) * 0.5
	var z_span := PART_Z - ROOM_Z_MIN

	# 走廊背墙：贴在 WallFront 前面 1 cm，整面压暗
	_box(bg, "CorridorWall", Vector3(5.94, 2.98, 0.020),
		Vector3(0.0, 1.49, -3.575), _mat("corridor_wall", Color(0.52, 0.57, 0.63)), false)

	# 墙裙 + 压条：窗口下沿以上 1.05 m
	_box(bg, "Wainscot", Vector3(5.90, 1.05, 0.030),
		Vector3(0.0, 0.525, -3.552), _mat("wainscot", Color(0.38, 0.43, 0.49)), false)
	_box(bg, "ChairRail", Vector3(5.90, 0.035, 0.035),
		Vector3(0.0, 1.06, -3.548), _mat("chair_rail", Color(0.26, 0.30, 0.35)), false)

	# 走廊地面：比主地面深一档，给窗口下沿一条水平明度断线
	_box(bg, "CorridorFloor", Vector3(2.9, 0.006, z_span - 0.30),
		Vector3(0.10, 0.004, z_mid - 0.10), _mat("corridor_floor", Color(0.24, 0.26, 0.30)), false)

	# 门：门套 + 门板 + 观察窗 + 把手
	var door_x := -1.78
	_box(bg, "DoorJamb", Vector3(1.08, 2.16, 0.055),
		Vector3(door_x, 1.08, -3.530), _mat("door_jamb", Color(0.24, 0.28, 0.33)), false)
	_box(bg, "DoorLeaf", Vector3(0.94, 2.06, 0.030),
		Vector3(door_x, 1.03, -3.518), _mat("corridor_door", Color(0.46, 0.51, 0.57)), false)
	_box(bg, "DoorVision", Vector3(0.34, 0.62, 0.008),
		Vector3(door_x, 1.66, -3.500), _mat("frosted_c", Color(0.88, 0.91, 0.94, 0.88), 0.35, true), false)
	_box(bg, "DoorHandle", Vector3(0.030, 0.16, 0.030),
		Vector3(door_x + 0.42, 1.02, -3.496), _mat("door_handle", Color(0.62, 0.65, 0.69), 0.4), false)

	# 门头灯箱：走廊的第二个光源，也是唯一一处「有字」的地方
	_box(bg, "LightBox", Vector3(1.02, 0.30, 0.060),
		Vector3(door_x, 2.33, -3.520),
		_mat("lightbox", Color(0.95, 0.96, 0.97), 0.5, false, Color(1.0, 0.96, 0.90) * 0.92), false)
	var sign_label := Label3D.new()
	sign_label.name = "LightBoxText"
	sign_label.text = "西药房"
	sign_label.font = _cjk_font()
	sign_label.font_size = 72
	sign_label.pixel_size = 0.0030
	sign_label.modulate = Color(0.18, 0.24, 0.32)
	sign_label.outline_size = 0
	bg.add_child(sign_label)
	sign_label.position = Vector3(door_x, 2.33, -3.487)

	# 公告栏：窗口右半边的内容。之前那里是一片空白墙，视线没有落点
	var board_x := 1.52
	_box(bg, "NoticeFrame", Vector3(1.02, 0.74, 0.020),
		Vector3(board_x, 1.58, -3.545), _mat("notice_frame", Color(0.28, 0.32, 0.37)), false)
	_box(bg, "NoticeBoard", Vector3(0.94, 0.66, 0.020),
		Vector3(board_x, 1.58, -3.530), _mat("notice_board", Color(0.82, 0.84, 0.86)), false)
	var paper_m := _mat("notice_paper", Color(0.96, 0.96, 0.94))
	var paper_spots: Array[Vector3] = [
		Vector3(board_x - 0.28, 1.68, -3.516),
		Vector3(board_x - 0.05, 1.66, -3.516),
		Vector3(board_x + 0.26, 1.70, -3.516),
		Vector3(board_x + 0.20, 1.44, -3.516),
	]
	for i in paper_spots.size():
		var p := _box(bg, "NoticePaper_%d" % (i + 1), Vector3(0.20, 0.26, 0.004),
			paper_spots[i], paper_m, false)
		p.rotation_degrees.z = [-3.0, 2.0, -1.5, 3.5][i]

	# 走廊吊顶灯带：给远景一个自上而下的光，患者的轮廓才有背光可依
	_box(bg, "CorridorStrip", Vector3(1.90, 0.020, 0.14),
		Vector3(0.10, 2.93, z_mid + 0.05),
		_mat("corridor_strip", Color(0.96, 0.97, 1.0), 0.4, false, Color(1.0, 0.95, 0.88) * 2.0), false)


## 中文标签用的字体。SystemFont 指向系统字体，不打包 CJK 字体文件 ——
## 与 M6 的 UI 主题同一个取舍（省 ~10 MB，观感无差异）。
func _cjk_font() -> SystemFont:
	var f := SystemFont.new()
	f.font_names = PackedStringArray(["Microsoft YaHei", "Noto Sans CJK SC", "SimHei", "sans-serif"])
	return f


# -------------------------------------------------------------------- 工作台

func _build_workbench(root: Node3D) -> void:
	var bench := Node3D.new()
	bench.name = "Workbench"
	root.add_child(bench)

	var top_c := Vector3(0, DESK_TOP - 0.03, (DESK_NEAR_Z + DESK_FAR_Z) * 0.5)
	var top_d := DESK_NEAR_Z - DESK_FAR_Z
	_box(bench, "Top", Vector3(DESK_W, 0.06, top_d), top_c,
		_mat("desk", Color(0.50, 0.49, 0.48)))

	var leg_h := DESK_TOP - 0.06
	var leg_x := DESK_W * 0.5 - 0.10
	var leg_m := _mat("metal", Color(0.20, 0.22, 0.25), 0.6)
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

	var body_m := _mat("cabinet", Color(0.34, 0.39, 0.44))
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
	var inner := _mat("slot_inner", Color(0.09, 0.10, 0.12))
	var led := _mat("led", Color(1.0, 0.93, 0.80), 0.4, false, Color(1.0, 0.88, 0.68) * 3.0)
	var plate := _mat("label_plate", Color(0.90, 0.92, 0.94), 0.7)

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

	_build_cabinet_doors(cab)


## 磨砂柜门（M11 · T11.2）：9 扇门不再长得一样。
##
## 四个改动，按收益从大到小：
##   1. **门做成一深一浅两层**：深色门梃（leaf）+ 略小的磨砂玻璃嵌板（glass）。
##      之前是一整块磨砂板，四条边被筒灯打亮，整柜看起来是九个白画框；
##      现在亮边属于深色门梃，磨砂只出现在嵌板里 —— 这才是药房柜门的样子。
##   2. **明度分三档**。同一批玻璃不可能完全一致，明度差 0.06 就够打破复制感。
##   3. **分缝**：9 扇里 3 扇做对开，中缝把「整齐的九宫格」打散。
##   4. **把手与标签牌**：近看有可读细节，而不是一张贴图重复九次。
func _build_cabinet_doors(cab: Node3D) -> void:
	const DOOR_W := 0.84
	const DOOR_T := 0.018
	## 门板中心 z。柜体前沿 CAB_FRONT_Z，门略微内凹
	const DOOR_Z := CAB_FRONT_Z - 0.002
	## 每行门高：行距 0.50，门比格位矮一点，留出横向缝隙
	const ROW_H := {0: 0.38, 1: 0.42, 3: 0.44}

	var leaf_m := _mat("door_leaf", Color(0.30, 0.34, 0.40), 0.6)
	var reveal_m := _mat("door_reveal", Color(0.10, 0.12, 0.15), 0.9)
	var tones: Array[StandardMaterial3D] = [
		_mat("frosted_a", Color(0.80, 0.86, 0.92, 0.88), 0.35, true),
		_mat("frosted_b", Color(0.68, 0.75, 0.83, 0.88), 0.35, true),
		_mat("frosted_c", Color(0.88, 0.91, 0.94, 0.88), 0.35, true),
	]
	var handle_m := _mat("door_handle", Color(0.62, 0.65, 0.69), 0.4)
	var holder_m := _mat("label_holder", Color(0.93, 0.95, 0.97), 0.6)

	for v: Dictionary in DOOR_VARIANTS:
		var r: int = int(v["row"])
		var col: int = int(v["col"])
		var cx: float = CAB_COL_X[col]
		var cy: float = CAB_ROW_Y[r]
		var h: float = float(ROW_H[r])
		var glass_m: StandardMaterial3D = tones[int(v["tone"]) % tones.size()]
		var split: int = int(v["split"])
		var tag := "%d_%d" % [r, col]

		# 格缝：比门大 3 cm 的近黑底板，让相邻两扇门之间有一道暗缝
		_box(cab, "DoorGap_" + tag, Vector3(0.90, h + 0.03, 0.010),
			Vector3(cx, cy, CAB_FRONT_Z + 0.012), reveal_m, false)

		# 整扇门 = 一个面板；对开 = 两块 0.405 的面板，中缝 0.03
		# 类型化数组不能用三元表达式赋值（右值是未类型化的 Array），必须显式 append
		var panel_x: Array[float] = []
		if split == 1:
			panel_x.append(cx)
		else:
			panel_x.append(cx - 0.2175)
			panel_x.append(cx + 0.2175)
		var panel_w: float = DOOR_W if split == 1 else 0.405

		for pi in panel_x.size():
			var px: float = panel_x[pi]
			# 门梃（深色）
			_box(cab, "DoorLeaf_%s_%d" % [tag, pi], Vector3(panel_w, h - 0.012, DOOR_T),
				Vector3(px, cy, DOOR_Z), leaf_m, false)
			# 磨砂嵌板：比门梃小一圈，贴在门梃前面 1 mm
			_box(cab, "DoorGlass_%s_%d" % [tag, pi],
				Vector3(panel_w - 0.075, h - 0.075, 0.006),
				Vector3(px, cy, DOOR_Z - 0.012), glass_m, false)

			# 把手：单扇门按表定侧；对开门各自贴中缝
			var side: int = int(v["handle"]) if split == 1 else (1 if pi == 0 else -1)
			var hx: float = px + float(side) * (panel_w * 0.5 - 0.048)
			_box(cab, "DoorHandle_%s_%d" % [tag, pi], Vector3(0.014, 0.10, 0.014),
				Vector3(hx, cy - 0.07, DOOR_Z - 0.020), handle_m, false)

		# 标签牌（药名卡槽）：只有部分门有 —— 全都有就又回到「整齐划一」
		if bool(v["label"]):
			_box(cab, "DoorLabel_" + tag, Vector3(0.20, 0.045, 0.008),
				Vector3(cx - 0.16, cy + h * 0.30, DOOR_Z - 0.018), holder_m, false)


# -------------------------------------------------------------------- 台面设备

func _build_equipment(root: Node3D) -> void:
	var eq := Node3D.new()
	eq.name = "Equipment"
	root.add_child(eq)

	var dev_m := _mat("device", Color(0.14, 0.16, 0.19), 0.5)
	var screen_m := _mat("screen", Color(0.05, 0.08, 0.11), 0.3, false, Color(0.05, 0.14, 0.18))
	var accent := _mat("accent", Color(0.12, 0.46, 0.52), 0.55, false, Color(0.08, 0.38, 0.44))
	var tray_m := _mat("tray", Color(0.26, 0.29, 0.33), 0.7)

	# --- 显示器（左后 · M28 转正对玩家）---
	# 整块显示器绕 Y 轴转 +34°：法线指向 `CameraAnchor`。
	# 位置右移 0.80 → 0.65（需求 §7.1「略向右移，仍偏左」）。
	# 局部偏移统一由 `_mon_offset()` 旋转，避免「面板转了、底座没转」这种半成品。
	var base := _box(eq, "MonitorBase", Vector3(0.26, 0.03, 0.18),
		_mon_offset(Vector3(0.0, 0.015, 0.0)), dev_m)
	base.rotation_degrees = Vector3(0.0, MON_YAW, 0.0)
	var stand := _box(eq, "MonitorStand", Vector3(0.05, 0.15, 0.05),
		_mon_offset(Vector3(0.0, 0.09, 0.0)), dev_m)
	stand.rotation_degrees = Vector3(0.0, MON_YAW, 0.0)
	var panel := _box(eq, "MonitorPanel", Vector3(0.56, 0.33, 0.03),
		_mon_offset(Vector3(0.0, 0.365, 0.0)), dev_m)
	panel.rotation_degrees = Vector3(MON_PITCH, MON_YAW, 0)
	var scr := _box(eq, "MonitorScreen", Vector3(0.52, 0.29, 0.004),
		_mon_offset(Vector3(0.0, 0.365, 0.017)), screen_m, false)
	scr.rotation_degrees = Vector3(MON_PITCH, MON_YAW, 0)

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

	# --- 叫号面板屏显（M17）---
	# 只实例化，不写坐标：面片在运行时贴到 CallPanelFace 的正面（见 call_panel_display.gd）。
	# 写死坐标的话，改一次面板尺寸就要重算一次，而且必然有算错的那一天。
	var call_disp: PackedScene = load("res://scenes/call_panel_display.tscn")
	if call_disp == null:
		push_error("[build] 无法加载 call_panel_display.tscn")
	else:
		var cd: Node3D = call_disp.instantiate() as Node3D
		cd.name = "CallPanelDisplay"
		eq.add_child(cd)

	# --- 药品暂存区（中前）---
	# M24：暂存盘右移到 +0.30，把「桌面正前方中央」让给纸质清单。
	# 定案见 DESIGN_V3 §5.1（B3）：纸落在桌面正中，暂存区在它右边
	_box(eq, "DrugStagingTray", Vector3(0.40, 0.02, 0.28),
		Vector3(0.30, DESK_TOP + 0.01, -0.30), tray_m)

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

	# --- 显示器内容（M6 · T6.5；M28 改为运行时贴合）---
	# **不再写坐标**：面片在 `monitor_display.gd` 的 `_ready()` 里贴到 MonitorScreen
	# 的正面（读 BoxMesh 半深 + 1.5 mm 间隙，并继承外壳的旋转）。
	# 写死一个 z 偏移的做法在 M28 之前就是这样，改一次外壳角度就会错位 ——
	# 而「面片歪着 / 浮在外面」正是本轮要修的缺陷。
	var disp_packed: PackedScene = load("res://scenes/monitor_display.tscn")
	if disp_packed == null:
		push_error("[build] 无法加载 monitor_display.tscn")
		return
	var disp: Node3D = disp_packed.instantiate() as Node3D
	disp.name = "MonitorDisplay"
	eq.add_child(disp)


## 把显示器的局部偏移（相对底座中心、台面高度）按偏航角转到世界坐标。
##
## 手写旋转而不是插一个 `Node3D` 父节点：显示器现在是 `Equipment` 的平铺子节点，
## 6 个既有验收脚本按 `Main/Equipment/MonitorDisplay` 取它 ——
## 插一层父节点会把这些路径全部改掉，而本轮要改的是「朝向」，不是节点树。
func _mon_offset(local: Vector3) -> Vector3:
	var a := deg_to_rad(MON_YAW)
	return Vector3(
		MON_X + local.x * cos(a) + local.z * sin(a),
		DESK_TOP + local.y,
		MON_Z - local.x * sin(a) + local.z * cos(a))


# ---------------------------------------------------------------- 台面道具（M11）
## T11.2 的「台面密度」。
##
## 3.2 m 宽的台面原来只有 5 件设备，第一人称俯视时像一张模型展示台。
## 道具的作用不是好看，是**尺度参照**：有键盘才有「这是一个人的工位」的判断，
## 有笔和处方盘才有「这双手刚刚在这里工作过」的痕迹。
##
## 全部无碰撞、不进交互层 —— 它们不承担任何交互，只承担密度。
## 位置刻意避开三个交互物（暂存区 / 扫描区 / 交付区）的视线通道。
func _build_desk_props(root: Node3D) -> void:
	var props := Node3D.new()
	props.name = "DeskProps"
	root.add_child(props)

	var dark := _mat("prop_dark", Color(0.16, 0.18, 0.21), 0.55)
	var mid := _mat("prop_mid", Color(0.30, 0.34, 0.39), 0.65)
	var light := _mat("prop_light", Color(0.62, 0.66, 0.70), 0.7)
	var paper := _mat("prop_paper", Color(0.94, 0.94, 0.91), 0.92)
	var board := _mat("prop_board", Color(0.70, 0.64, 0.50), 0.8)

	# 键盘 + 鼠标垫 + 鼠标：正对座位，是「工位」最直接的信号。
	# 键区拆成主键区 + 数字键区两块，中间留缝 —— 一整块浅色板在俯视下
	# 读不出「键盘」，只读得出「一块板」
	_box(props, "Keyboard", Vector3(0.40, 0.012, 0.13),
		Vector3(-0.30, DESK_TOP + 0.006, -0.58), dark, false)
	_box(props, "KeyboardKeys", Vector3(0.24, 0.005, 0.10),
		Vector3(-0.34, DESK_TOP + 0.013, -0.585), mid, false)
	_box(props, "KeyboardNumpad", Vector3(0.07, 0.005, 0.10),
		Vector3(-0.155, DESK_TOP + 0.013, -0.585), mid, false)
	_box(props, "MousePad", Vector3(0.20, 0.003, 0.16),
		Vector3(0.06, DESK_TOP + 0.002, -0.54), _mat("prop_pad", Color(0.22, 0.26, 0.31), 0.85), false)
	_box(props, "Mouse", Vector3(0.055, 0.022, 0.095),
		Vector3(0.06, DESK_TOP + 0.013, -0.545), dark, false)

	# 处方盘：一叠待处理处方，压在左侧
	_box(props, "RxTray", Vector3(0.24, 0.030, 0.32),
		Vector3(-1.32, DESK_TOP + 0.015, -0.62), mid, false)
	for i in 3:
		var sheet := _box(props, "RxSheet_%d" % (i + 1), Vector3(0.21, 0.004, 0.29),
			Vector3(-1.32 + 0.006 * i, DESK_TOP + 0.034 + 0.005 * i, -0.62), paper, false)
		sheet.rotation_degrees.y = [-2.5, 1.5, -1.0][i]

	# 笔筒 + 两支笔
	_cyl(props, "PenCup", 0.036, 0.10, Vector3(-1.16, DESK_TOP + 0.050, -0.28), mid)
	for i in 2:
		var pen := _cyl(props, "Pen_%d" % (i + 1), 0.006, 0.15,
			Vector3(-1.16 + 0.014 * (i * 2 - 1), DESK_TOP + 0.115, -0.28 + 0.010 * i),
			dark if i == 0 else _mat("prop_pen_red", Color(0.62, 0.30, 0.28), 0.6))
		pen.rotation_degrees = Vector3(6.0 * (i * 2 - 1), 0.0, 5.0 * (i * 2 - 1))

	# 台面上随手放的笔
	var loose := _box(props, "LoosePen", Vector3(0.006, 0.006, 0.14),
		Vector3(0.18, DESK_TOP + 0.006, -0.44), dark, false)
	loose.rotation_degrees.y = 24.0

	# 药篮：右侧唯一的物件，顺便把「待发药品」这个概念落在台面上
	_box(props, "DrugBasket", Vector3(0.26, 0.11, 0.20),
		Vector3(1.30, DESK_TOP + 0.055, -0.50), light, false)
	_box(props, "DrugBasketRim", Vector3(0.28, 0.012, 0.22),
		Vector3(1.30, DESK_TOP + 0.112, -0.50), mid, false)

	# 处方夹（含纸与夹子）：压住窗口台面与工作台之间的空档
	_box(props, "Clipboard", Vector3(0.22, 0.008, 0.30),
		Vector3(0.40, DESK_TOP + 0.004, -0.78), board, false)
	_box(props, "ClipboardPaper", Vector3(0.19, 0.003, 0.27),
		Vector3(0.40, DESK_TOP + 0.009, -0.79), paper, false)
	_box(props, "ClipboardClip", Vector3(0.06, 0.012, 0.030),
		Vector3(0.40, DESK_TOP + 0.014, -0.925), mid, false)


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
		"Monitor": Vector3(MON_X, DESK_TOP + 0.36, MON_Z),
		"DrugStaging": Vector3(0.30, DESK_TOP + 0.02, -0.30),
		# 纸质清单的桌面落点（M24）：桌面正前方中央，台面上方 2 mm（避免与台面 z-fighting）
		"PaperDesk": Vector3(0.0, DESK_TOP + 0.002, -0.30),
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


# ------------------------------------------------------------------ 相机装配

func _build_camera_rig(root: Node3D) -> void:
	# 相机以子场景形式实例化，位置对齐 CameraAnchor。
	# 用子场景而不是在 main.tscn 里直接搭节点：M4 的旋转逻辑属于相机自己，
	# 场景化之后 M5/M10 拿到的永远是最新版本，不会出现「main 里存了一份旧拷贝」。
	var packed: PackedScene = load("res://scenes/camera_rig.tscn")
	if packed == null:
		push_error("[build] 无法加载 camera_rig.tscn")
		return
	var rig: Node3D = packed.instantiate() as Node3D
	rig.name = "CameraRig"
	rig.position = Vector3(0, EYE_HEIGHT, SEAT_Z)
	root.add_child(rig)


# ------------------------------------------------------------------ 交互装配

func _build_interaction(root: Node3D) -> void:
	# Interactor 挂成 CameraRig 的兄弟节点，而不是它的子节点：
	# 塞进 instanced 子场景的内部再保存，容易出现「节点归属不明确」的问题；
	# 而 Interactor 本来就只消费相机的全局变换，挂在哪一层都一样。
	var it_packed: PackedScene = load("res://scenes/interactor.tscn")
	if it_packed == null:
		push_error("[build] 无法加载 interactor.tscn")
		return
	var it: Node3D = it_packed.instantiate() as Node3D
	it.name = "Interactor"
	root.add_child(it)

	# 交互 HUD（M6 起由 ui/hud.tscn 承担：准星 / 提示 / toast / 步骤条 / 面板）。
	# 场景化之后，M6 改视觉不需要动 main.tscn。
	var hud_packed: PackedScene = load("res://ui/hud.tscn")
	if hud_packed == null:
		push_error("[build] 无法加载 hud.tscn")
		return
	var hud: CanvasLayer = hud_packed.instantiate() as CanvasLayer
	hud.name = "HUD"
	root.add_child(hud)


# ------------------------------------------------------------------ 患者装配

func _build_patient(root: Node3D) -> void:
	# 患者调度器（M9）：只订阅 Director 的步骤信号，自己不判断流程。
	# 与 CameraRig / HUD 同理，场景化之后改患者表现不用回头动 main.tscn。
	var packed: PackedScene = load("res://scenes/patient_stage.tscn")
	if packed == null:
		push_error("[build] 无法加载 patient_stage.tscn")
		return
	var stage: Node3D = packed.instantiate() as Node3D
	stage.name = "PatientStage"
	root.add_child(stage)


# ------------------------------------------------------------------ 工位装配

func _build_station(root: Node3D) -> void:
	# 药房工位业务动作（M10）：交互代理、药盒、设备反馈都在它内部程序化生成。
	# 场景化之后改业务动作不用回头动 main.tscn。
	var packed: PackedScene = load("res://scenes/station.tscn")
	if packed == null:
		push_error("[build] 无法加载 station.tscn")
		return
	var station: Node3D = packed.instantiate() as Node3D
	station.name = "Station"
	root.add_child(station)


# ------------------------------------------------------------------ 步骤指引

func _build_step_guide(root: Node3D) -> void:
	# 步骤指引（M16）：3D 标记自己建，边缘箭头由 HUD 画。
	#
	# 必须排在 Station 之后：`_ready` 里要读 Station 的代理与药盒，
	# 节点顺序反了会拿到 null（Godot 的 _ready 是子节点先、按树序）。
	var packed: PackedScene = load("res://scenes/step_guide.tscn")
	if packed == null:
		push_error("[build] 无法加载 step_guide.tscn")
		return
	var guide: Node3D = packed.instantiate() as Node3D
	guide.name = "StepGuide"
	root.add_child(guide)


# ---------------------------------------------------------------- 静态标识

func _build_signs(root: Node3D) -> void:
	# 静态医学标识（M18）：2 个贴附物，内容与位置都在 signs.gd 的表里。
	# 场景化之后调位置/改文案不用回头动 main.tscn。
	var packed: PackedScene = load("res://scenes/signs.tscn")
	if packed == null:
		push_error("[build] 无法加载 signs.tscn")
		return
	var signs: Node3D = packed.instantiate() as Node3D
	signs.name = "Signs"
	root.add_child(signs)


# ---------------------------------------------------------------------- 光照

func _build_lighting(root: Node3D) -> void:
	# M3 的光照骨架：环境 + 顶灯 + 药柜灯带 + 患者补光。
	#
	# 为什么不用 LightmapGI：Godot 4.7.2 没有把 LightmapGI::bake() 暴露给 GDScript
	# （方法表里只有 set/get 参数），烘焙只能由编辑器工具栏触发。无法脚本化意味着
	# 无法自动化验收，且 W4 每次换资产都要人工重烘一次。
	# 本场景的负载（单房间 + 7 盏灯）在 3050 Ti 上实时阴影的余量充足，
	# 因此改用「实时灯光 + SSAO」路线。几何已开 UV2，若后续要切烘焙，
	# 加一个 LightmapGI 节点点一次 Bake 即可，不需要重建几何。
	var rig := Node3D.new()
	rig.name = "Lighting"
	root.add_child(rig)

	_build_environment(rig)
	_build_ceiling_fixtures(rig)
	_build_downlights(rig)
	_build_cabinet_led(rig)
	_build_patient_fill(rig)
	_build_corridor_light(rig)


func _build_environment(parent: Node3D) -> void:
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.03, 0.04, 0.055)
	# 环境光给背光面兜底，避免死角纯黑（M3 验收第 1 条）
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.46, 0.52, 0.60)
	env.ambient_light_energy = 0.30

	env.tonemap_mode = Environment.TONE_MAPPER_ACES
	env.tonemap_exposure = 1.0

	# Glow：只让灯带、灯盘、屏幕这类 HDR 值溢出的元素发光，不做全屏柔光
	env.glow_enabled = true
	env.glow_intensity = 0.35
	env.glow_strength = 1.0
	env.glow_bloom = 0.05
	env.glow_hdr_threshold = 1.10

	# SSAO：给接触面加暗角，是「物件不飘在台面上」最廉价的手段
	env.ssao_enabled = true
	env.ssao_radius = 0.35
	env.ssao_intensity = 1.6
	env.ssao_power = 1.5

	var we := WorldEnvironment.new()
	we.name = "WorldEnvironment"
	we.environment = env
	parent.add_child(we)


func _build_ceiling_fixtures(parent: Node3D) -> void:
	# 可见的灯具本体。灯光必须有可见来源，否则画面上会出现「无源之亮」，
	# 观众说不出哪里不对但会觉得假。
	var fixture_m := _mat("fixture", Color(0.95, 0.96, 0.98), 0.4, false,
		Color(1.0, 0.96, 0.88) * 2.0)
	var spots: Array[Vector3] = [
		Vector3(-1.2, 2.985, -0.95),
		Vector3(1.2, 2.985, -0.95),
		Vector3(0.0, 2.985, 1.15),
	]
	for i in spots.size():
		_box(parent, "CeilingFixture_%d" % (i + 1), Vector3(0.70, 0.02, 0.34),
			spots[i], fixture_m, false)


func _build_downlights(parent: Node3D) -> void:
	# 三盏筒灯：工作台上方两盏做主光，药柜前方一盏压住柜面。
	# 用 SpotLight 而不是 DirectionalLight —— 室内空间用平行光会在墙上留下
	# 不合理的长阴影，方向一致性反而更差。
	var lamps: Array[Vector3] = [
		Vector3(-1.2, 2.94, -0.95),
		Vector3(1.2, 2.94, -0.95),
		Vector3(0.0, 2.94, 1.15),
	]
	for i in lamps.size():
		var s := SpotLight3D.new()
		s.name = "Downlight_%d" % (i + 1)
		s.position = lamps[i]
		s.rotation_degrees = Vector3(-90, 0, 0)
		s.spot_range = 5.0
		s.spot_angle = 58.0
		s.spot_angle_attenuation = 0.9
		s.light_energy = 1.2
		s.light_color = Color(1.0, 0.98, 0.96)
		s.shadow_enabled = true
		s.shadow_blur = 1.2
		# 注意：这里**不加分组**。add_to_group 在程序化建树 + PackedScene.pack()
		# 的路径下不会写进 .tscn（实测 main.tscn 里没有 groups 字段），
		# M12 的降级档改用名字前缀找这三盏灯，见 scripts/autoload/quality.gd。
		parent.add_child(s)


func _build_cabinet_led(parent: Node3D) -> void:
	# 药柜精细格位的灯带补光。发光材质本身不会照亮周围，
	# 必须配一盏不投影的小范围 Omni，否则格位看起来只是「贴了一张亮纸条」。
	for i in CAB_COL_X.size():
		var o := OmniLight3D.new()
		o.name = "SlotLed_%d" % (i + 1)
		o.position = Vector3(CAB_COL_X[i], CAB_ROW_Y[FINE_ROW] + 0.12, CAB_FRONT_Z + 0.22)
		o.omni_range = 1.1
		o.light_energy = 0.8
		o.light_color = Color(1.0, 0.87, 0.70)
		o.shadow_enabled = false
		parent.add_child(o)


func _build_patient_fill(parent: Node3D) -> void:
	# 患者补光（T3.4）。患者是动态物体，拿不到任何静态光照的照顾，
	# 没有这盏灯就会明显「浮」在窗口前。
	# 位置在窗口上沿之上（y=2.6 > 窗口顶 2.10），第一人称看不到灯具本体。
	var fill := SpotLight3D.new()
	fill.name = "PatientFill"
	fill.position = Vector3(0.25, 2.60, -1.85)
	fill.rotation_degrees = Vector3(-66, 0, 0)
	fill.spot_range = 4.5
	fill.spot_angle = 36.0
	fill.spot_angle_attenuation = 1.2
	fill.light_energy = 0.75
	fill.light_color = Color(1.0, 0.95, 0.88)
	fill.shadow_enabled = true
	fill.shadow_blur = 1.5
	parent.add_child(fill)

	# 患者侧的环境补光：避免补光边缘出现硬截断
	var amb := OmniLight3D.new()
	amb.name = "PatientAmbient"
	amb.position = Vector3(0.25, 1.80, -2.20)
	amb.omni_range = 3.0
	amb.light_energy = 0.25
	amb.light_color = Color(0.80, 0.86, 0.95)
	amb.shadow_enabled = false
	parent.add_child(amb)


# --------------------------------------------------- 走廊光（M11 · T11.1）

## 走廊顶光（M11 · T11.1）。
##
## 患者在 2.8 m 外、正对着补光，如果没有顶光，他的头顶和肩线是平的 ——
## 一个纯色剪影贴在墙上，看起来就是「贴图」。走廊吊顶灯带从上方压下来，
## 头顶与肩膀出现一条亮边，人像才有体积。
##
## 只加一盏，且不投影：远景的阴影在 DOF 之后看不见，白付一遍 shadow pass。
## 第一版还加了一盏「墙面洗光」，结果走廊比室内还亮，窗口变成一块发光灯箱 ——
## 远处的墙本来就该比近处暗，光靠压暗背墙就够了。
func _build_corridor_light(parent: Node3D) -> void:
	var strip := OmniLight3D.new()
	strip.name = "CorridorStripLight"
	strip.position = Vector3(0.10, 2.72, -2.50)
	strip.omni_range = 3.4
	strip.light_energy = 0.32
	strip.light_color = Color(1.0, 0.95, 0.88)
	strip.shadow_enabled = false
	parent.add_child(strip)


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


## 圆柱体（笔筒 / 笔）。与 _box 同理：只建视觉，不建碰撞 ——
## 台面道具不参与交互，加碰撞只会让 M2 的碰撞统计变得难读。
func _cyl(parent: Node3D, node_name: String, radius: float, height: float,
		center: Vector3, material: Material) -> Node3D:
	var holder := Node3D.new()
	holder.name = node_name
	holder.position = center
	parent.add_child(holder)

	var mi := MeshInstance3D.new()
	mi.name = "Mesh"
	var mesh := CylinderMesh.new()
	mesh.top_radius = radius
	mesh.bottom_radius = radius
	mesh.height = height
	mesh.radial_segments = 16
	mi.mesh = mesh
	mi.material_override = material
	holder.add_child(mi)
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
		# 子场景实例只标记实例根，不递归进去。
		# 否则保存时会把 camera_rig.tscn 的内容「拍平」进 main.tscn，
		# 之后改子场景对 main 不再生效。
		if child.scene_file_path == "":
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
