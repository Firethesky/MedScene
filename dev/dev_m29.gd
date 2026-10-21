extends Node3D
## M29 诊断场景：3D 文字清晰度
##
## 场景就是正式流程本身（main.tscn），没有替身 —— 只在柜前生成 6 个**探测盒**
## （3 真药 + 3 形似药），并把正式药盒藏起来。理由：
## 探测盒要能逐项改样式（尺寸 / 字号 / msdf / 间距），
## 而正式药盒的几何在 `_ready` 里已经定型，改它要重建节点、破坏高亮材质缓存。
##
## 操作：
##   0–5  切换变体（见 VARIANTS 表）
##   C    正视药柜（默认）
##   W    看左墙宣教栏
##   P    截图 + 打印当前变体的度量
##
## 命令行：
##   --shot   依次拍全部变体 + 终态的三个偏航角，打印度量表
##
## 判据（DESIGN_V3 §M29）：正视时药名字高 ≥ 18 px（1080p），
## 6 盒同屏全部可读；偏航 ±10° 内清晰度不下降。

const SHOT_DIR := "res://dev/shots"

## 修复前的样式（V2 的 M10/M18 原样）。
## 写在这里而不是从代码里读：这是被诊断对象的历史快照，
## 修复之后必须还能复现「当时的样子」，否则对照实验没有基线。
const LEGACY := {
	"size": Vector3(0.13, 0.070, 0.060),
	"layout": "inline",
	"name_font": 32,
	"name_px": 0.0006,
	"msdf": false,
	"gap": 0.002,
	"stripe_y": 0.010,
	"stripe_h": 0.020,
	"stripe_w": 0.72,
	"name_dy": -0.016,
}

## 变体表：每条只改一个变量（H1 / H2 / H3），最后一条是三条一起上的终态。
const VARIANTS := [
	{"id": "legacy", "label": "0 基线（font32/px0.0006/2mm/无msdf）", "over": {}},
	{"id": "msdf", "label": "1 H1 msdf", "over": {"msdf": true}},
	{"id": "gap", "label": "2 H2 间距 10mm", "over": {"gap": 0.010}},
	{"id": "res", "label": "3 H3 字形 2× 分辨率（64/0.0003）",
		"over": {"name_font": 64, "name_px": 0.0003}},
	{"id": "world", "label": "4 H1 世界字高 0.0328（单行溢出对照）",
		"over": {"name_font": 32, "name_px": 0.001025}},
	{"id": "final", "label": "5 终态（msdf + 0.18 盒 + 折行 + 8mm）", "final": true},
]

@onready var _main: Node3D = $Main
@onready var _rig: Node = $Main/CameraRig
@onready var _station: Node = $Main/Station
@onready var _signs: Node = $Main/Signs

var _dbg: Label
var _variant := 0
var _probes: Array[Node3D] = []
var _rows: Array[Dictionary] = []


func _ready() -> void:
	_dbg = _make_debug_hud()
	_hide_production_boxes()
	if "--shot" in OS.get_cmdline_user_args():
		await _shot_all()
		get_tree().quit()
		return
	_apply(0)


func _process(_delta: float) -> void:
	_update_dbg()


func _unhandled_input(event: InputEvent) -> void:
	if not (event is InputEventKey) or not event.pressed or event.echo:
		return
	var k := event as InputEventKey
	match k.keycode:
		KEY_0, KEY_1, KEY_2, KEY_3, KEY_4, KEY_5:
			_apply(k.keycode - KEY_0)
		KEY_C:
			_aim_at(_anchor("CabinetSlot_2"))
		KEY_W:
			var ed: Node3D = _signs.call("sign_node", "education") as Node3D
			if ed != null:
				_aim_at(ed.global_position)
		KEY_P:
			await _capture_one("manual_v%d" % _variant)


# ------------------------------------------------------------------ 变体切换

func _apply(i: int) -> void:
	_variant = clampi(i, 0, VARIANTS.size() - 1)
	var row: Dictionary = VARIANTS[_variant]
	var style: Dictionary
	if bool(row.get("final", false)):
		style = DrugBoxVisual.STYLE.duplicate(true)
	else:
		style = LEGACY.duplicate(true)
		style.merge(row.get("over", {}) as Dictionary, true)
	_rebuild_probes(style)
	_aim_at(_anchor("CabinetSlot_2"))


## 藏起正式药盒与形似药：它们和探测盒在同一位置，不藏就是两套字叠在一起
func _hide_production_boxes() -> void:
	for b: Node in _station.call("drug_boxes"):
		(b as Node3D).visible = false
	for d: Node in _station.call("decoys"):
		(d as Node3D).visible = false


func _rebuild_probes(style: Dictionary) -> void:
	for p in _probes:
		p.queue_free()
	_probes.clear()
	_rows.clear()

	var boxes: Array = _station.call("drug_boxes")
	for i in boxes.size():
		var b: Node3D = boxes[i]
		var drug: Resource = b.get("drug")
		var slot: int = int(drug.get("cabinet_slot"))
		var base: Vector3 = _anchor("CabinetSlot_%d" % clampi(slot, 1, 3))
		var size: Vector3 = style.get("size", DrugBoxVisual.SIZE)
		# 与 Station 的摆法一致：三盒以 0.19 m 等距，真药位置按药错开（左/中/右）
		var slots: Array[float] = [-0.19, 0.0, 0.19]
		var real_slot: int = i % slots.size()
		var pos := base + Vector3(slots[real_slot], size.y * 0.5, 0.0)
		_add_probe(String(drug.get("name")), String(drug.get("spec")), i, pos, style)
		var items: Array = drug.call("decoy_items")
		var free: Array[float] = []
		for si in slots.size():
			if si != real_slot:
				free.append(slots[si])
		for k in items.size():
			var item: Dictionary = items[k]
			_add_probe(String(item.get("name", "")), String(item.get("spec", "")), i,
				base + Vector3(free[k], size.y * 0.5, 0.0), style)


func _add_probe(name_text: String, spec_text: String, index: int, pos: Vector3,
		style: Dictionary) -> void:
	var p := Node3D.new()
	p.name = "Probe_%s_%d" % [name_text.substr(0, 2), _probes.size()]
	add_child(p)
	p.global_position = pos
	DrugBoxVisual.build(p, name_text, spec_text, index, style)
	_probes.append(p)


# ------------------------------------------------------------------ 度量

## 当前变体的度量表。每个探测盒一行：字高（解析）、行宽、盒宽、是否溢出。
func _measure(style: Dictionary) -> Array[Dictionary]:
	var cam: Camera3D = _rig.call("get_camera")
	# 判据定义在 1080p 投影上；窗口实际高度可能是 600/900，一律按 1080 归一
	var vh := 1080
	var size: Vector3 = style.get("size", DrugBoxVisual.SIZE)
	var out: Array[Dictionary] = []
	for p in _probes:
		var name_label := p.get_node_or_null("Name") as Label3D
		if name_label == null:
			continue
		var widest := 0.0
		for line: String in name_label.text.split("\n"):
			widest = maxf(widest, TextMetrics.text_width_m(name_label, line))
		var spec_label := p.get_node_or_null("Spec") as Label3D
		out.append({
			"node": p.name,
			"text": name_label.text.replace("\n", "/"),
			"px": TextMetrics.projected_glyph_px(name_label, cam, vh),
			"world_mm": TextMetrics.glyph_world_height(name_label) * 1000.0,
			"width_mm": widest * 1000.0,
			"box_mm": size.x * 1000.0,
			"overflow": widest > size.x,
			"spec_px": TextMetrics.projected_glyph_px(spec_label, cam, vh) if spec_label != null else 0.0,
			"spec_w_mm": TextMetrics.text_width_m(spec_label) * 1000.0 if spec_label != null else 0.0,
			"msdf": bool(name_label.font.get("multichannel_signed_distance_field")),
		})
	return out


func _update_dbg() -> void:
	if _dbg == null:
		return
	var row: Dictionary = VARIANTS[_variant]
	_rows = _measure(_current_style())
	var lines := ""
	for r: Dictionary in _rows:
		lines += "  %s  %.1f px  行宽 %.0f/%.0f mm%s\n" % [
			String(r["text"]).substr(0, 10), float(r["px"]),
			float(r["width_mm"]), float(r["box_mm"]),
			"  ⚠溢出" if bool(r["overflow"]) else ""]
	_dbg.text = "M29 3D 文字诊断\n\n变体 %s\n%s\n" % [String(row["label"]), lines] \
		+ "视口 %s\n\n0–5 切变体   C 药柜   W 宣教栏   P 截图" \
			% str(get_viewport().get_visible_rect().size)


func _current_style() -> Dictionary:
	var row: Dictionary = VARIANTS[_variant]
	if bool(row.get("final", false)):
		return DrugBoxVisual.STYLE.duplicate(true)
	var s: Dictionary = LEGACY.duplicate(true)
	s.merge(row.get("over", {}) as Dictionary, true)
	return s


# ---------------------------------------------------------------------- 截图

func _shot_all() -> void:
	for i in VARIANTS.size():
		_apply(i)
		await _warmup(14)
		var row: Dictionary = VARIANTS[i]
		print("\n[M29] 变体 %s" % String(row["label"]))
		_report(_measure(_current_style()))
		# 每个变体都量一次：同一机位、只改一个变量，梯度能量才可比
		await _capture_one(String(row["id"]), true)

	# 终态：偏航 ±10°，判「清晰度不下降」
	_apply(VARIANTS.size() - 1)
	var cam: Camera3D = _rig.call("get_camera")
	var target := _anchor("CabinetSlot_2")
	var base_yaw := rad_to_deg(atan2(-(target.x - cam.global_position.x),
		-(target.z - cam.global_position.z)))
	for deg: float in [-10.0, 0.0, 10.0]:
		_rig.call("set_view_deg", base_yaw + deg, _pitch_to(target))
		await _warmup(14)
		var tag := "final_yaw%s%d" % ["p" if deg > 0.0 else "m" if deg < 0.0 else "", int(absf(deg))]
		await _capture_one(tag, true)

	# 修复前的同一机位、三个偏航角：H1 的预测是「斜看反而更清晰」，
	# 这一组就是那条预测的判据（梯度能量随偏航增大而上升 = 正视被 mipmap 糊掉了）
	_apply(0)
	for deg: float in [-10.0, 0.0, 10.0]:
		_rig.call("set_view_deg", base_yaw + deg, _pitch_to(target))
		await _warmup(14)
		var tag2 := "legacy_yaw%s%d" % ["p" if deg > 0.0 else "m" if deg < 0.0 else "", int(absf(deg))]
		await _capture_one(tag2, true)

	# H4：标语模糊是不是景深（far 2.05 m 起虚）造成的？
	# 关掉 DOF 再拍同一机位：若字变清，成因就不是字形。
	var ed0: Node3D = _signs.call("sign_node", "education") as Node3D
	if ed0 != null:
		_rig.global_position = Vector3(0.0, 1.20, 0.25)
		_aim_at(ed0.global_position)
		await _warmup(14)
		var cam0: Camera3D = _rig.call("get_camera")
		var keep: bool = cam0.attributes.dof_blur_far_enabled
		cam0.attributes.dof_blur_far_enabled = false
		await _warmup(14)
		await _capture_one("wall_nodof", true, ed0.get_node_or_null("Title") as Label3D)
		cam0.attributes.dof_blur_far_enabled = keep

	# 墙面标语
	var ed: Node3D = _signs.call("sign_node", "education") as Node3D
	if ed != null:
		_rig.global_position = Vector3(0.0, 1.20, 0.25)
		_aim_at(ed.global_position)
		await _warmup(14)
		# 量标语正文（38 px × 0.0016 = 0.0608 m）：判据是「墙面标语字高 ≥ 20 px」
		await _capture_one("wall_education", true, ed.get_node_or_null("Title") as Label3D)


func _report(rows: Array[Dictionary]) -> void:
	for r: Dictionary in rows:
		print("  %-16s %6.1f px  字高 %.1f mm  行宽 %5.1f / 盒宽 %5.1f mm%s  msdf=%s"
			% [String(r["text"]), float(r["px"]), float(r["world_mm"]),
				float(r["width_mm"]), float(r["box_mm"]),
				"  ⚠溢出" if bool(r["overflow"]) else "",
				str(bool(r["msdf"]))])


## 截图并（可选）量清晰度。rect 由标签投影得到，只量文字本身，
## 不含色条与盒体边缘 —— 否则梯度能量会被高对比的色条淹没。
func _capture_one(tag: String, with_sharpness: bool = false,
		target: Label3D = null) -> void:
	var abs_dir := ProjectSettings.globalize_path(SHOT_DIR)
	if not DirAccess.dir_exists_absolute(abs_dir):
		DirAccess.make_dir_recursive_absolute(abs_dir)
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	var path := "%s/m29_%s.png" % [SHOT_DIR, tag]
	var err := img.save_png(path)
	var extra := ""
	if with_sharpness:
		var label := target if target != null else _center_label()
		if label != null:
			var cam: Camera3D = _rig.call("get_camera")
			# 用文字紧凑框，不用 AABB：AABB 会把盒外的暗背景算进扫描区
			var rect := TextMetrics.clamp_rect(
				TextMetrics.text_rect(label, cam, img.get_height(), 0), img.get_size())
			var bands := TextMetrics.dark_row_bands(img, rect)
			# 图像法的像素数是按实际窗口高度量的，归一到 1080p 才能与判据比
			var scale := 1080.0 / float(img.get_height())
			extra = "  量得字高 %.1f px(1080p)  梯度 %.4f  扫描框 %s" % [
				float(TextMetrics.glyph_band_px(bands)) * scale,
				TextMetrics.sharpness(img, rect), str(rect)]
	print("[M29] 截图 %s (%dx%d) err=%d%s"
		% [path, img.get_width(), img.get_height(), err, extra])


func _center_label() -> Label3D:
	for p in _probes:
		if absf(p.global_position.x) < 0.01:
			return p.get_node_or_null("Name") as Label3D
	return null


# ------------------------------------------------------------------ 工具

func _aim_at(pos: Vector3) -> void:
	_rig.call("set_view_deg", _yaw_to(pos), _pitch_to(pos))


func _yaw_to(pos: Vector3) -> float:
	var cam: Camera3D = _rig.call("get_camera")
	var d: Vector3 = pos - cam.global_position
	return rad_to_deg(atan2(-d.x, -d.z))


func _pitch_to(pos: Vector3) -> float:
	var cam: Camera3D = _rig.call("get_camera")
	var d: Vector3 = pos - cam.global_position
	return rad_to_deg(atan2(d.y, Vector2(d.x, d.z).length()))


func _warmup(frames: int = 8) -> void:
	for f in frames:
		await get_tree().process_frame


func _anchor(n: String) -> Vector3:
	var m: Node3D = _main.get_node_or_null("Anchors/" + n) as Node3D
	return m.global_position if m != null else Vector3.ZERO


func _make_debug_hud() -> Label:
	var layer := CanvasLayer.new()
	layer.name = "DebugHUD"
	layer.layer = 30
	add_child(layer)

	var panel := ColorRect.new()
	panel.color = Color(0.0, 0.0, 0.0, 0.55)
	panel.position = Vector2(20, 92)
	panel.size = Vector2(660, 430)
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.add_child(panel)

	var lbl := Label.new()
	lbl.position = Vector2(34, 104)
	lbl.size = Vector2(640, 410)
	lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	lbl.add_theme_font_size_override("font_size", 18)
	layer.add_child(lbl)
	return lbl
