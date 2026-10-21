extends Node3D
## 步骤指引（M16 · T16.1–T16.5）
##
## 解决的问题是第一轮的真实缺陷：**提示的因果顺序反了**。
## 第一轮是「先对准才出提示」，没对准就一片空白 —— 玩家不知道该看哪。
## 这里改成「步骤一开始就指」，于是指引必须**独立于对准状态**，
## 不能挂在 `Interactor` 上（它只在命中时才知道目标），必须是单独一层。
##
## 两套呈现，一套判定：
##   目标在画面内 → 目标上方的 3D 悬浮标记（向下箭头 + 动作文字，上下浮动）
##   目标在画面外 → 屏幕左/右边缘箭头 + 方向文字（由 HUD 画，本节点只发信号）
## 判定共用 `ScreenProbe`，与 M9 的患者边缘引导是同一份投影逻辑。
##
## 三条边界，写死在这里，不要散到别处：
##   1. **本节点不判断流程** —— 目标表按 `Director.current_step` 查，步骤由 Director 改。
##   2. **不认识 UI** —— 边缘箭头是 `EventBus.step_guide_changed` 通知 HUD 去画的。
##   3. **不碰交互** —— 对准判定只读 `Interactor.get_target()`，不改它的状态。
##
## 目标取数一律问 `Station`（它持有代理与药盒），不自己扫场景树找节点：
## 代理体的位置/可用性/身份都在 Station 里，另找一套必然漂移。

## 标记相对目标的高度（米）。抬到物件上方而不是压在物件上：
## 压在目标上会挡住「按 F」时玩家最需要看清的那一小块。
const DEFAULT_OFFSET := 0.30
## 患者用矮一点：头部本身已经比台面高，再抬 0.30 会顶到窗框
const PATIENT_OFFSET := 0.24
## 药盒用更矮的偏移：盒子只有 7 cm 高，抬 0.30 会让箭头落进上一层柜门
const BOX_OFFSET := 0.20

## 浮动幅度与周期（M16 要求「上下浮动 0.06 m、周期 1.2 s」）
const BOB_AMP := 0.06
const BOB_PERIOD := 1.2

## 边缘判定的内缩余量，与 M9 的患者引导取同一个值 —— 两套判定共用一个常量，
## 免得出现「患者算在画面内、指引算在画面外」的矛盾
const EDGE_MARGIN_RATIO := 0.06

const PRIMARY_COLOR := Color(0.55, 0.88, 1.0)
const SECONDARY_COLOR := Color(0.62, 0.72, 0.78)

## 目标表（DESIGN_V2 §M16「目标表是数据，不是 match 分支」）。
##
## 每行三选一：
##   proxy      —— 取 Station 下同名的交互代理（位置与身份都从代理来）
##   dynamic    —— 运行期算出来的目标（取药步的「下一盒未取」）
##   patient    —— 患者本人（位置随时间变化，要跟着滑入轨迹走）
## secondary 只有交付步用：告知是可选动作，只指交付区等于暗示「跳过也没事」。
var _table: Dictionary = {}

## 当前步骤的目标列表，[0] 是主目标。元素字段：
##   node / pos / text / primary / patient / offset
var _specs: Array[Dictionary] = []

## 两个标记（主 / 次）。次标记只在交付步出现
var _markers: Array[Dictionary] = []

var _bob := 0.0

## 上一次广播出去的状态，用来「只在变化时发信号」
var _last_active := false
var _last_side := 0
var _last_text := ""
var _last_patient := false

var _station: Node
var _interactor: Node
var _patient_stage: Node


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_build_table()
	_markers.clear()
	_markers.append(_build_marker("PrimaryMarker", true))
	_markers.append(_build_marker("SecondaryMarker", false))

	EventBus.step_changed.connect(_on_step_changed)
	EventBus.checklist_toggled.connect(_on_checklist_toggled)
	EventBus.round_reset.connect(_on_round_reset)
	# 复盘阶段必须无指引（M16 验收 ⑤）。复盘不发 step_changed，
	# 所以这里单独订阅 —— 只靠步骤信号会让指引飘在复盘页上面。
	EventBus.review_requested.connect(_on_review_requested)
	EventBus.review_dismissed.connect(_refresh)

	_refresh()


func _process(delta: float) -> void:
	_bob += delta
	_evaluate()


func _build_table() -> void:
	_table = {
		Director.Step.IDLE: {"proxy": "CallPanelHit", "text": "叫号"},
		Director.Step.CALL_PATIENT: {"patient": true, "text": "患者入场"},
		Director.Step.PATIENT_ARRIVE: {"proxy": "RxPaperHit", "text": "接单"},
		Director.Step.SCAN_RX: {"proxy": "ScannerHit", "text": "扫描处方"},
		Director.Step.PICK_DRUGS: {"dynamic": "next_box", "text": "取药"},
		Director.Step.PLACE_ON_SCANNER: {"proxy": "ScanAreaHit", "text": "放入扫描区"},
		Director.Step.CHECKOUT_SCAN: {"proxy": "ScannerHit", "text": "扫描出库"},
		Director.Step.DELIVER: {
			"proxy": "DeliveryHit",
			"text": "交付",
			"secondary": {"proxy": "RxPaperHit", "text": "告知用药（可选）"},
		},
	}


# ------------------------------------------------------------------ 状态刷新

func _on_step_changed(_step: int, _payload: Dictionary) -> void:
	_refresh()


## 取药步每取一盒都要改指下一盒。用 `checklist_toggled` 而不是轮询药盒状态：
## 这条信号本来就是「取药发生了」的唯一广播点（M10 的 DrugBox 发的）。
func _on_checklist_toggled(_index: int, _checked: bool) -> void:
	if int(Director.current_step) == Director.Step.PICK_DRUGS:
		_refresh()


func _on_review_requested(_record: Variant) -> void:
	_specs.clear()
	_hide_markers()
	set_process(false)
	_apply(false, 0, "", false)


## 复位：清空并**强制重播**当前状态。
##
## 为什么不能直接调 `_refresh()`：HUD 订阅同一个 `round_reset` 会把自己的引导状态
## 清成「不显示」。若这里沿用去重缓存，状态没变就不会重发，HUD 会一直停在清空态 ——
## 表现为「按 R 复位后，边缘箭头再也不出现」，而 StepGuide 自己认为一切正常。
## 这和 M8 里 `Interactor.refresh()` 跳过提示重播是同一类错：**状态有两个副本时，
## 重置的一方必须把另一方也带上，而不是指望下一次变化**。
func _on_round_reset() -> void:
	_last_active = false
	_last_side = 0
	_last_text = ""
	_last_patient = false
	_refresh()


## 重建目标列表并立刻算一次状态。
##
## 「立刻算」不是优化，是正确性：验收脚本 `jump_to()` 之后同一帧就要读状态，
## 等下一个 process 帧会把断言变成时序赌博。
func _refresh() -> void:
	if Director.is_review_open():
		_specs.clear()
		_hide_markers()
		set_process(false)
		_apply(false, 0, "", false)
		return
	_specs = _build_specs(int(Director.current_step))
	set_process(not _specs.is_empty())
	if _specs.is_empty():
		_hide_markers()
		_apply(false, 0, "", false)
		return
	_evaluate()


func _build_specs(step: int) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var row: Dictionary = _table.get(step, {})
	if row.is_empty():
		return out

	if bool(row.get("patient", false)):
		var a: Node3D = _patient_actor()
		var pos: Vector3 = _anchor("PatientStop")
		if a != null:
			pos = _head_of(a)
		var one: Dictionary = {
			"node": a, "pos": pos, "text": String(row["text"]),
			"primary": true, "patient": true, "offset": PATIENT_OFFSET,
		}
		out.append(one)
		return out

	if String(row.get("dynamic", "")) == "next_box":
		var b: Node3D = _next_pending_box()
		if b == null:
			# 三盒都取完的那一瞬间：Director 正在迁移到「放入扫描区」，
			# 这一帧没有目标可指，安静地不显示比指一个已飞走的盒子好
			return out
		var ord: int = _station_value("pending_box_ordinal", 0)
		var total: int = _station_value("pending_box_total", 0)
		var box_spec: Dictionary = {
			"node": b, "pos": b.global_position,
			"text": "取药（第 %d/%d 盒）" % [ord, total],
			# 药盒只有 7 cm 高，抬 0.30 会让箭头落到上一层柜门上，
			# 读起来像「在指那个门」。抬 0.20 刚好压在格位口上方。
			"primary": true, "patient": false, "offset": BOX_OFFSET,
		}
		out.append(box_spec)
		return out

	var p: Node3D = _proxy(String(row.get("proxy", "")))
	if p != null:
		var ps: Dictionary = {
			"node": p, "pos": p.global_position, "text": String(row["text"]),
			"primary": true, "patient": false, "offset": DEFAULT_OFFSET,
		}
		out.append(ps)
	if row.has("secondary"):
		var sec: Dictionary = row["secondary"]
		var s: Node3D = _proxy(String(sec.get("proxy", "")))
		if s != null:
			var ss: Dictionary = {
				"node": s, "pos": s.global_position, "text": String(sec["text"]),
				"primary": false, "patient": false, "offset": DEFAULT_OFFSET,
			}
			out.append(ss)
	return out


# -------------------------------------------------------------------- 判定

func _evaluate() -> void:
	var cam: Camera3D = _camera()
	if cam == null or _specs.is_empty():
		_hide_markers()
		_apply(false, 0, "", false)
		return

	var vp: Viewport = cam.get_viewport()
	var primary: Dictionary = _specs[0]
	var ppos: Vector3 = _pos_of(primary)
	var p_on: bool = ScreenProbe.is_on_screen(vp, cam, ppos, EDGE_MARGIN_RATIO)

	# 已对准主目标 → 指引退场，把注意力交给 M5 的「按 F · xxx」（M16 验收 ③）
	if _aimed_at(primary):
		_hide_markers()
		_apply(false, 0, "", false)
		return

	_set_marker(0, p_on, ppos, float(primary.get("offset", DEFAULT_OFFSET)),
		String(primary.get("text", "")))

	if _specs.size() > 1:
		var sec: Dictionary = _specs[1]
		var spos: Vector3 = _pos_of(sec)
		var s_on: bool = ScreenProbe.is_on_screen(vp, cam, spos, EDGE_MARGIN_RATIO)
		# 次标记被对准时只收它自己，主标记继续指 —— 玩家可能只是想看看那张处方单
		_set_marker(1, s_on and not _aimed_at(sec), spos,
			float(sec.get("offset", DEFAULT_OFFSET)), String(sec.get("text", "")))
	else:
		_set_marker(1, false, Vector3.ZERO, DEFAULT_OFFSET, "")

	var side: int = 0 if p_on else ScreenProbe.side_of(cam, ppos)
	_apply(true, side, String(primary.get("text", "")), bool(primary.get("patient", false)))


func _pos_of(spec: Dictionary) -> Vector3:
	if bool(spec.get("patient", false)):
		var a: Node3D = spec.get("node") as Node3D
		if a != null and is_instance_valid(a):
			return _head_of(a)
		var fallback: Vector3 = spec.get("pos", Vector3.ZERO)
		return fallback
	var n: Node3D = spec.get("node") as Node3D
	if n != null and is_instance_valid(n):
		return n.global_position
	var p: Vector3 = spec.get("pos", Vector3.ZERO)
	return p


## 玩家此刻是否正对着这个目标。
##
## 只读 `Interactor.get_target()`，不复制它的射线/吸附逻辑 —— 复制一份就会漂移：
## 吸附半径一调，指引的「已对准」判定还按旧半径算，两个提示同时出现。
func _aimed_at(spec: Dictionary) -> bool:
	var it: Node = _resolve_interactor()
	if it == null:
		return false
	var t: Object = it.call("get_target")
	if t == null:
		return false
	var n: Object = spec.get("node")
	return n != null and t == n


func _apply(active: bool, side: int, text: String, target_is_patient: bool) -> void:
	if active == _last_active and side == _last_side and text == _last_text \
			and target_is_patient == _last_patient:
		return
	_last_active = active
	_last_side = side
	_last_text = text
	_last_patient = target_is_patient
	EventBus.step_guide_changed.emit(active, side, text, target_is_patient)


# -------------------------------------------------------------------- 标记

func _build_marker(n: String, primary: bool) -> Dictionary:
	var root := Node3D.new()
	root.name = n
	add_child(root)

	# 向下指的锥体：CylinderMesh 的 top_radius 在 +Y、bottom_radius 在 -Y，
	# 把底半径收成 0 就是尖端朝下的箭头
	var cone := MeshInstance3D.new()
	cone.name = "Arrow"
	var mesh := CylinderMesh.new()
	mesh.top_radius = 0.045 if primary else 0.034
	mesh.bottom_radius = 0.0
	mesh.height = 0.10 if primary else 0.08
	mesh.radial_segments = 12
	mesh.rings = 1
	cone.mesh = mesh
	cone.material_override = _marker_material(primary)
	root.add_child(cone)

	var l := Label3D.new()
	l.name = "Text"
	# M29：距离场字形。指引标记是 billboard，正视与斜看的字形密度差在 75° FOV 下
	# 会被放大成「转一点反而清楚」，与药盒标签同源。
	l.font = MedFont.system_font(500, true)
	# 字号按「2–3 m 外要能读」定，不是按近距离好看定：
	# 48 × 0.0014 = 6.7 cm 字高，2.5 m 处约 23 px（1080p）。
	# M15 的名称标签是 3.2 cm，那是对准后才出现的近距离标签，两者不是同一场景。
	l.font_size = 48
	l.pixel_size = 0.0014 if primary else 0.0011
	l.modulate = Color(0.92, 0.97, 1.0) if primary else Color(0.76, 0.82, 0.86)
	l.outline_size = 10
	l.outline_modulate = Color(0.03, 0.05, 0.07, 0.92)
	l.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	l.position = Vector3(0.0, 0.17, 0.0)
	root.add_child(l)

	root.visible = false
	var d: Dictionary = {"root": root, "label": l, "cone": cone, "primary": primary}
	return d


## UNSHADED + 自发光：房间基调偏暗，受光材质在药柜前的深色凹槽里会读成一块灰。
## 这不是「发光特效」，是保证标记在任何背景下都有稳定对比度。
func _marker_material(primary: bool) -> StandardMaterial3D:
	var c: Color = PRIMARY_COLOR if primary else SECONDARY_COLOR
	var m := StandardMaterial3D.new()
	m.albedo_color = c
	m.emission_enabled = true
	m.emission = c
	m.emission_energy_multiplier = 1.8 if primary else 0.9
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.no_depth_test = false
	return m


func _set_marker(i: int, on: bool, pos: Vector3, offset: float, text: String) -> void:
	if i >= _markers.size():
		return
	var root: Node3D = _markers[i]["root"]
	var l: Label3D = _markers[i]["label"]
	# 文案先写：标记隐藏时也要保持文字正确，否则「重新显示」的那一帧
	# 会闪一下上一句文案（验收读到的也会是旧值）
	if l.text != text:
		l.text = text
	root.visible = on
	if not on:
		return
	var bob: float = sin((_bob / BOB_PERIOD) * TAU) * BOB_AMP
	root.global_position = pos + Vector3(0.0, offset + bob, 0.0)


func _hide_markers() -> void:
	for m in _markers:
		(m["root"] as Node3D).visible = false


## 标记当前是否可见（验收用）。i=0 主标记，i=1 次标记
func marker_visible(i: int = 0) -> bool:
	if i >= _markers.size():
		return false
	return (_markers[i]["root"] as Node3D).visible


func marker_position(i: int = 0) -> Vector3:
	if i >= _markers.size():
		return Vector3.ZERO
	return (_markers[i]["root"] as Node3D).global_position


func marker_text(i: int = 0) -> String:
	if i >= _markers.size():
		return ""
	return (_markers[i]["label"] as Label3D).text


# ------------------------------------------------------------------ 对外查询

## 当前指引状态快照。HUD 读信号，验收脚本读这个 —— 两条路径读同一份内部状态。
func state() -> Dictionary:
	return {
		"active": _last_active,
		"side": _last_side,
		"text": _last_text,
		"target_is_patient": _last_patient,
		"targets": _specs.size(),
		"marker_visible": marker_visible(0),
		"secondary_visible": marker_visible(1),
		"primary_pos": marker_position(0),
	}


## 当前步骤的主目标节点（无则 null）。验收脚本用它做「指向对不对」的比对。
func primary_target() -> Node3D:
	if _specs.is_empty():
		return null
	return _specs[0].get("node") as Node3D


func target_text() -> String:
	if _specs.is_empty():
		return ""
	return String(_specs[0].get("text", ""))


## 手动重建（验收脚本在改了药盒状态之后调用，模拟「取药发生」）
func refresh() -> void:
	_refresh()


# -------------------------------------------------------------------- 取数

func _station_node() -> Node:
	if _station != null and is_instance_valid(_station):
		return _station
	var p: Node = get_parent()
	if p != null:
		_station = p.get_node_or_null("Station")
	return _station


func _proxy(n: String) -> Node3D:
	if n.is_empty():
		return null
	var st: Node = _station_node()
	if st == null or not st.has_method("find_proxy"):
		return null
	var o: Object = st.call("find_proxy", n)
	return o as Node3D


func _next_pending_box() -> Node3D:
	var st: Node = _station_node()
	if st == null or not st.has_method("next_pending_box"):
		return null
	var o: Object = st.call("next_pending_box")
	return o as Node3D


func _station_value(method: String, fallback: int) -> int:
	var st: Node = _station_node()
	if st == null or not st.has_method(method):
		return fallback
	return int(st.call(method))


func _patient_actor() -> Node3D:
	if _patient_stage == null or not is_instance_valid(_patient_stage):
		var p: Node = get_parent()
		if p != null:
			_patient_stage = p.get_node_or_null("PatientStage")
	if _patient_stage == null:
		return null
	var a: Object = _patient_stage.call("get_current_actor")
	return a as Node3D


## 患者头部位置。演员不建面部（M9 的刻意选择），头就是标记该指的地方 ——
## 指脚下会让箭头被窗口台面挡住。
func _head_of(a: Node3D) -> Vector3:
	if a.has_method("get_head_position"):
		var h: Vector3 = a.call("get_head_position")
		return h
	return a.global_position + Vector3(0.0, 1.5, 0.0)


func _resolve_interactor() -> Node:
	if _interactor != null and is_instance_valid(_interactor):
		return _interactor
	var p: Node = get_parent()
	if p != null:
		_interactor = p.get_node_or_null("Interactor")
	return _interactor


## 相机从 CameraRig 拿（Interactor 也是这么解析的，见 `interactor.gd:_resolve_camera`），
## 退路是视口当前相机 —— 这样 dev 场景里没有 CameraRig 也能工作。
func _camera() -> Camera3D:
	var p: Node = get_parent()
	if p != null:
		var rig: Node = p.get_node_or_null("CameraRig")
		if rig != null and rig.has_method("get_camera"):
			var c: Object = rig.call("get_camera")
			if c is Camera3D:
				return c as Camera3D
	return get_viewport().get_camera_3d()


func _anchor(n: String) -> Vector3:
	var p: Node = get_parent()
	if p != null:
		var m: Node3D = p.get_node_or_null("Anchors/" + n) as Node3D
		if m != null:
			return m.global_position
	return Vector3.ZERO
