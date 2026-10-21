extends SceneTree
## M29 验收检查：3D 文字清晰度
##
## 判据（DESIGN_V3 §M29）：
##   ① 正常站位正视时药名字高 ≥ 18 px（1080p）
##   ② 6 盒同屏时每个药名都能读（最外格 ≥ 13 px）
##   ③ 墙面标语标题字高 ≥ 20 px
##   ④ 文字不溢出盒面、不与色条 / 规格行重叠
##   ⑤ 三处 3D 文字（药盒 / 名称标签 / 指引标记 / 标识）都走距离场字形
##   ⑥ 修复前的参数在 0.13 m 盒宽下必然溢出（证明放大与折行是必要的）
##
## 「偏航 ±10° 清晰度不下降」不在本脚本里：它只能从截图判，
## 由 `dev/dev_m29.gd -- --shot` 拍 `m29_final_yaw{p,m}10.png` 并打印梯度能量，
## 结果记在 `docs/TEXT.md`。headless 下相机只旋转不平移，解析像素数不随偏航变化 ——
## 在这里写一条「偏航前后像素相同」的断言是恒真的，属于假验收。
##
## ⚠️ 同 verify_m5–m18：不写业务类的类型注解，用 Node + call()/get()。
## 全局类名在 `--script` 下不可靠，所以 TextMetrics / DrugBoxVisual 用 preload。
##
## 用法：
##   godot --headless --path . --script res://dev/tools/verify_m29.gd

const SCENE_PATH := "res://scenes/main.tscn"
const TM := preload("res://scripts/util/text_metrics.gd")
const DV := preload("res://scripts/business/drug_box_visual.gd")

## V2 基线（M10/M18 原样）：盒宽 0.13、font 32 × pixel 0.0006。
## 写死在这里是为了让「修复前一定溢出」这条断言不依赖 dev 场景。
const LEGACY_SIZE := Vector3(0.13, 0.070, 0.060)
const LEGACY_FONT := 32
const LEGACY_PX := 0.0006

## 1080p 下的判据
const NAME_MIN_PX := 18.0
const OUTER_MIN_PX := 13.0
const SIGN_MIN_PX := 20.0
const SIGN_BODY_MIN_PX := 12.0
const MIN_GAP := 0.008
const MAX_LINE_CHARS := 5

var _fail := 0
var _scene: Node3D
var _station: Node
var _signs: Node
var _rig: Node
var _guide: Node
var _director: Node

var _started := false


func _initialize() -> void:
	var packed: PackedScene = load(SCENE_PATH)
	if packed == null:
		push_error("[M29] 无法加载 %s" % SCENE_PATH)
		_fail += 1
		quit(1)
		return
	_scene = packed.instantiate() as Node3D
	root.add_child(_scene)
	_station = _scene.get_node_or_null("Station")
	_signs = _scene.get_node_or_null("Signs")
	_rig = _scene.get_node_or_null("CameraRig")
	_guide = _scene.get_node_or_null("StepGuide")
	_director = root.get_node_or_null("Director")
	if _station == null or _signs == null or _rig == null or _guide == null:
		push_error("[M29] 场景或单例缺失：station=%s signs=%s rig=%s guide=%s"
			% [str(_station), str(_signs), str(_rig), str(_guide)])
		_fail += 1


func _process(_delta: float) -> bool:
	# 返回 false = 继续跑。返回 true 会让 SceneTree 立刻退出主循环，
	# 表现为「打印了前几条断言就静默结束」。
	if _started:
		return false
	_started = true
	_run()
	return false


func _run() -> void:
	await physics_frame
	await physics_frame
	print("=== M29 3D 文字清晰度 ===")
	if _fail > 0:
		print("场景加载失败，终止")
		quit(1)
		return
	await _check_box_geometry()
	await _check_name_readability()
	await _check_layout()
	await _check_distance_field()
	await _check_signs()
	await _check_legacy_baseline()
	await _check_regression()

	print("\n=== 失败 %d 项 ===" % _fail)
	quit(1 if _fail > 0 else 0)


# ------------------------------------------------------------------ 盒体几何

func _check_box_geometry() -> void:
	print("\n[几何] 盒体尺寸与同屏可见")
	_director.call("jump_to", int(_director.call("step_index", "PICK")), "M29 验收")  # 九盒都在柜上
	await process_frame

	var boxes: Array = _station.call("drug_boxes")
	var decoys: Array = _station.call("decoys")
	_expect(boxes.size() == 3, "三味药各一个药盒", "%d 个" % boxes.size())
	# M29 内容扩充：每味药两盒形似药（同名不同规格 + 不同剂型），共 6 盒
	_expect(decoys.size() == 6, "三味药各两盒形似药", "%d 个" % decoys.size())

	var body: Node = boxes[0].get_node_or_null("Body")
	var size := Vector3.ZERO
	if body != null and body.get("mesh") is BoxMesh:
		size = (body.get("mesh") as BoxMesh).size
	_expect(absf(size.x - 0.18) < 0.001, "盒宽 0.18 m（B2 定案）", "%.3f" % size.x)
	_expect(size.y >= 0.12, "盒高 ≥ 0.12 m（装得下两行药名 + 规格）", "%.3f" % size.y)

	# 形似药与药盒同尺寸：两边都读 Body 的 BoxMesh，不看常量
	var same := 0
	for d: Node in decoys:
		var db: Node = d.get_node_or_null("Body")
		if db != null and db.get("mesh") is BoxMesh \
				and (db.get("mesh") as BoxMesh).size.is_equal_approx(size):
			same += 1
	_expect(same == decoys.size(), "形似药与药盒同尺寸", "%d/%d" % [same, decoys.size()])

	# 六盒同屏：先把视角对准药柜正中，再算最外一盒与视线的水平夹角。
	# 不能拿「世界坐标的 x/z 比」当角度 —— 相机在待机步朝 -z，那样算出来是 180°。
	var cam: Camera3D = _rig.call("get_camera")
	var slot2: Vector3 = (_scene.get_node("Anchors/CabinetSlot_2") as Node3D).global_position
	var to := slot2 - cam.global_position
	_rig.call("set_view_deg", rad_to_deg(atan2(-to.x, -to.z)),
		rad_to_deg(atan2(to.y, Vector2(to.x, to.z).length())))
	await physics_frame
	var fwd := -cam.global_transform.basis.z
	fwd.y = 0.0
	fwd = fwd.normalized()
	var vp := Vector2(1920, 1080)
	var half_h := rad_to_deg(atan(tan(deg_to_rad(cam.fov * 0.5)) * vp.x / vp.y))
	var worst := 0.0
	for n: Node in boxes + decoys:
		var d: Vector3 = (n as Node3D).global_position - cam.global_position
		d.y = 0.0
		worst = maxf(worst, rad_to_deg(acos(clampf(fwd.dot(d.normalized()), -1.0, 1.0))))
	_expect(worst < half_h, "九盒全部落在水平半视场内",
		"最外 %.1f° / 半视场 %.1f°" % [worst, half_h])


# ------------------------------------------------------------------ 药名可读性

func _check_name_readability() -> void:
	print("\n[可读性] 药名字高（1080p / 正视）")
	var cam: Camera3D = _rig.call("get_camera")
	var boxes: Array = _station.call("drug_boxes")
	var decoys: Array = _station.call("decoys")

	var center: Label3D = _center_name_label(boxes)
	_expect(center != null, "取到正中药盒的药名标签")
	if center == null:
		return
	var px := TM.projected_glyph_px(center, cam, 1080)
	_expect(px >= NAME_MIN_PX, "正中药名字高 ≥ %.0f px" % NAME_MIN_PX, "%.1f px" % px)
	print("      em 尺寸 %.1f mm，实测 %.1f px" % [
		TM.glyph_world_height(center) * 1000.0, px])

	# 最外一盒（含形似药）
	var worst_px := 999.0
	var worst_text := ""
	for n: Node in boxes + decoys:
		var l: Label3D = n.get_node_or_null("Name") as Label3D
		if l == null:
			continue
		var v := TM.projected_glyph_px(l, cam, 1080)
		if v < worst_px:
			worst_px = v
			worst_text = l.text.replace("\n", "/")
	_expect(worst_px >= OUTER_MIN_PX, "最外一盒药名字高 ≥ %.0f px" % OUTER_MIN_PX,
		"%.1f px（%s）" % [worst_px, worst_text])

	# 折行：≤ 2 行、每行 ≤ 5 字、最长行宽 ≤ 盒宽
	var bad_lines := 0
	var bad_chars := 0
	var bad_width := 0
	var box_w := 0.18
	for n: Node in boxes + decoys:
		var l: Label3D = n.get_node_or_null("Name") as Label3D
		if l == null:
			continue
		var lines := l.text.split("\n")
		if lines.size() > 2:
			bad_lines += 1
		for line: String in lines:
			if line.length() > MAX_LINE_CHARS:
				bad_chars += 1
		if TM.text_width_m(l) > box_w + 0.0001:
			bad_width += 1
	_expect(bad_lines == 0, "药名最多两行", "%d 个超行" % bad_lines)
	_expect(bad_chars == 0, "每行不超过 %d 字" % MAX_LINE_CHARS, "%d 行超字" % bad_chars)
	_expect(bad_width == 0, "最长行宽不超过盒宽", "%d 个溢出" % bad_width)

	# 规格行：必须存在、必须放得下（形似药的差异全靠它）
	var missing_spec := 0
	var spec_overflow := 0
	for n: Node in boxes + decoys:
		var s: Label3D = n.get_node_or_null("Spec") as Label3D
		if s == null or s.text.strip_edges().is_empty():
			missing_spec += 1
			continue
		if TM.text_width_m(s) > box_w + 0.0001:
			spec_overflow += 1
	_expect(missing_spec == 0, "每个盒面都印规格", "%d 个缺" % missing_spec)
	_expect(spec_overflow == 0, "规格行宽度不超过盒宽", "%d 个溢出" % spec_overflow)


# ------------------------------------------------------------------ 版面

func _check_layout() -> void:
	print("\n[版面] 文字块、色条、标签间距")
	var boxes: Array = _station.call("drug_boxes")
	var bad_gap := 0
	var bad_overlap := 0
	var bad_inside := 0
	for b: Node in boxes:
		var body: Node = b.get_node_or_null("Body")
		var size := Vector3.ZERO
		if body != null and body.get("mesh") is BoxMesh:
			size = (body.get("mesh") as BoxMesh).size
		var name_l: Label3D = b.get_node_or_null("Name") as Label3D
		var spec_l: Label3D = b.get_node_or_null("Spec") as Label3D
		var stripe: Node3D = b.get_node_or_null("Stripe") as Node3D
		if name_l == null or spec_l == null or stripe == null:
			bad_overlap += 1
			continue

		# 标签离盒面 ≥ 8 mm（2 mm 会与盒面共面，正视时 z-fighting）
		var gap := -name_l.position.z - size.z * 0.5
		if gap < MIN_GAP - 0.0001:
			bad_gap += 1

		# 判「压不压」要用字形框（em），不能用行高框：
		# 行高含 ascent+descent（雅黑 1.33 em），比字形高 33%，
		# 用行高判会把「本来有 3 mm 余量」的版面误判成重叠。
		var lines := name_l.text.split("\n").size()
		var adv := (name_l.font.get_height(name_l.font_size) + name_l.line_spacing) \
			* name_l.pixel_size
		var em := name_l.font_size * name_l.pixel_size
		var half_block := float(lines - 1) * adv * 0.5
		var name_top := name_l.position.y + half_block + em * 0.5
		var name_bottom := name_l.position.y - half_block - em * 0.5
		var spec_em := spec_l.font_size * spec_l.pixel_size
		var spec_top := spec_l.position.y + spec_em * 0.5
		var spec_bottom := spec_l.position.y - spec_em * 0.5

		var sm: Mesh = (stripe as MeshInstance3D).mesh
		var stripe_h := 0.0
		if sm is BoxMesh:
			stripe_h = (sm as BoxMesh).size.y
		var stripe_bottom := stripe.position.y - stripe_h * 0.5

		# 药名与规格不重叠、色条不压字、整块不越界
		if name_bottom < spec_top - 0.0005:
			bad_overlap += 1
		if name_top > stripe_bottom + 0.0005:
			bad_overlap += 1
		if name_top > size.y * 0.5 or spec_bottom < -size.y * 0.5:
			bad_inside += 1
	_expect(bad_gap == 0, "标签离盒面 ≥ %.0f mm" % (MIN_GAP * 1000.0),
		"%d 个太近" % bad_gap)
	_expect(bad_overlap == 0, "药名不压规格、色条不压药名", "%d 处重叠" % bad_overlap)
	_expect(bad_inside == 0, "文字块不越出盒面", "%d 个越界" % bad_inside)


# ------------------------------------------------------------------ 距离场

func _check_distance_field() -> void:
	print("\n[字形] 四处 3D 文字都走距离场")
	var boxes: Array = _station.call("drug_boxes")
	var name_msdf := 0
	var spec_msdf := 0
	for b: Node in boxes:
		var n: Label3D = b.get_node_or_null("Name") as Label3D
		var s: Label3D = b.get_node_or_null("Spec") as Label3D
		if n != null and _is_msdf(n):
			name_msdf += 1
		if s != null and _is_msdf(s):
			spec_msdf += 1
	_expect(name_msdf == boxes.size(), "药名字体开启距离场", "%d/%d" % [name_msdf, boxes.size()])
	_expect(spec_msdf == boxes.size(), "规格字体开启距离场", "%d/%d" % [spec_msdf, boxes.size()])

	# 字体缓存：六盒十二个标签共用同一份字体资源，否则每盒各生成一张 MSDF 图集
	var f0: Font = (boxes[0].get_node("Name") as Label3D).font
	var shared := true
	for b: Node in boxes:
		for c: String in ["Name", "Spec"]:
			var l: Label3D = b.get_node_or_null(c) as Label3D
			if l != null and l.font != f0:
				shared = false
	_expect(shared, "十二个标签共用一份字体资源（缓存生效）")

	# 名称标签（M15）：对准后出现的那种，走同一个字体入口
	var proxy: Node = _station.call("find_proxy", "CallPanelHit")
	if proxy != null:
		proxy.set("label_text", "测试 · 名称标签")
		proxy.call("build_label")
		var lbl: Label3D = proxy.call("get_label") as Label3D
		_expect(lbl != null and _is_msdf(lbl), "名称标签开启距离场")
		if lbl != null:
			lbl.queue_free()

	# 指引标记（M16）：PrimaryMarker/Text
	var mark: Label3D = _guide.get_node_or_null("PrimaryMarker/Text") as Label3D
	_expect(mark != null, "指引标记存在")
	if mark != null:
		_expect(_is_msdf(mark), "指引标记开启距离场")


func _is_msdf(l: Label3D) -> bool:
	if l.font == null:
		return false
	var v: Variant = l.font.get("multichannel_signed_distance_field")
	return bool(v) if v != null else false


# ------------------------------------------------------------------ 标识

func _check_signs() -> void:
	print("\n[标识] 墙面标语字高")
	var cam: Camera3D = _rig.call("get_camera")
	var ed: Node3D = _signs.call("sign_node", "education") as Node3D
	_expect(ed != null, "宣教栏存在")
	if ed == null:
		return
	var title: Label3D = ed.get_node_or_null("Title") as Label3D
	var body: Label3D = ed.get_node_or_null("Body") as Label3D
	_expect(title != null and body != null, "宣教栏有标题与正文")
	if title == null or body == null:
		return
	var tpx := TM.projected_glyph_px(title, cam, 1080)
	var bpx := TM.projected_glyph_px(body, cam, 1080)
	_expect(tpx >= SIGN_MIN_PX, "标语标题字高 ≥ %.0f px" % SIGN_MIN_PX, "%.1f px" % tpx)
	_expect(bpx >= SIGN_BODY_MIN_PX, "标语正文字高 ≥ %.0f px" % SIGN_BODY_MIN_PX,
		"%.1f px" % bpx)
	_expect(_is_msdf(title) and _is_msdf(body), "标识文字开启距离场")

	# 文字不能撑出面板（高警示 5 字标题在 0.42 m 面板上曾经溢出 22 mm）
	var bad_fit := 0
	var detail := ""
	for id: String in _signs.call("sign_ids"):
		var n: Node3D = _signs.call("sign_node", id) as Node3D
		if n == null:
			continue
		var panel: MeshInstance3D = n.get_node_or_null("Panel") as MeshInstance3D
		if panel == null or not (panel.mesh is BoxMesh):
			continue
		var pw: float = (panel.mesh as BoxMesh).size.x
		for c: String in ["Title", "Body"]:
			var l: Label3D = n.get_node_or_null(c) as Label3D
			if l != null and TM.text_width_m(l) > pw + 0.0001:
				bad_fit += 1
				detail += "%s/%s %.0f>%.0f mm  " % [id, c,
					TM.text_width_m(l) * 1000.0, pw * 1000.0]
	_expect(bad_fit == 0, "标语文字不超出面板宽度", detail)

	# 标识不参与交互：M29 只改字形，不该多出碰撞体
	var colliders := _count_colliders(ed)
	_expect(colliders == 0, "标识没有碰撞体（不成为交互点）", "%d 个" % colliders)


# ------------------------------------------------------------------ 对照实验

func _check_legacy_baseline() -> void:
	print("\n[对照] 修复前的参数在 0.13 m 盒宽下必然溢出")
	var host := Node3D.new()
	root.add_child(host)
	var legacy := {
		"size": LEGACY_SIZE,
		"layout": "inline",
		"name_font": LEGACY_FONT,
		"name_px": LEGACY_PX,
		"msdf": false,
		"gap": 0.002,
		"stripe_y": 0.010,
		"stripe_h": 0.020,
		"name_dy": -0.016,
	}
	var lbl: Label3D = DV.build(host, "奥美拉唑肠溶胶囊", "20mg × 14 粒", 0, legacy)
	var w := TM.text_width_m(lbl)
	_expect(w > LEGACY_SIZE.x, "8 字药名在 0.13 m 盒面上溢出（必须放大或折行）",
		"行宽 %.0f mm / 盒宽 %.0f mm" % [w * 1000.0, LEGACY_SIZE.x * 1000.0])
	var px := LEGACY_FONT * LEGACY_PX * TM.px_per_meter(1.257, 75.0, 1080)
	_expect(px < 12.0, "修复前的药名字高不足 12 px", "%.1f px" % px)
	host.queue_free()


# ------------------------------------------------------------------ 回归

func _check_regression() -> void:
	print("\n[回归] M18 的形似点仍然成立")
	var boxes: Array = _station.call("drug_boxes")
	var same_name := 0
	var same_spec := 0
	var same_stripe := 0
	var stripe_total := 0
	for b: Node in boxes:
		var drug: Resource = b.get("drug")
		var idx: int = int(b.get("index"))
		var mb: StandardMaterial3D = (b.get_node("Stripe") as MeshInstance3D) \
			.material_override as StandardMaterial3D
		for decoy: Node in _station.call("decoys_for", idx):
			var dn: Label3D = decoy.get_node_or_null("Name") as Label3D
			var ds: Label3D = decoy.get_node_or_null("Spec") as Label3D
			if dn != null and dn.text.replace("\n", "") == String(drug.get("name")):
				same_name += 1
			if ds != null and ds.text == String(drug.get("spec")):
				same_spec += 1
			var md: StandardMaterial3D = (decoy.get_node("Stripe") as MeshInstance3D) \
				.material_override as StandardMaterial3D
			stripe_total += 1
			if mb != null and md != null and mb.albedo_color.is_equal_approx(md.albedo_color):
				same_stripe += 1
	# 阿莫西林的形似药**同名**（都是「阿莫西林胶囊」），差异只在规格 ——
	# 那正是「必须印规格」的理由。所以判据是「药名或规格至少一项不同」。
	# 每味药两盒：同名的那盒规格必须不同，不同剂型的那盒名字必须不同 ——
	# 只要「同名且同规格」出现一次，那盒就是真药的复制品，形似点不成立。
	var both_same := 0
	for b: Node in boxes:
		var drug: Resource = b.get("drug")
		var idx: int = int(b.get("index"))
		for decoy: Node in _station.call("decoys_for", idx):
			var dn: Label3D = decoy.get_node_or_null("Name") as Label3D
			var ds: Label3D = decoy.get_node_or_null("Spec") as Label3D
			if dn != null and ds != null \
					and dn.text.replace("\n", "") == String(drug.get("name")) \
					and ds.text == String(drug.get("spec")):
				both_same += 1
	_expect(both_same == 0, "没有一盒形似药与真药完全相同", "%d 盒" % both_same)
	_expect(same_spec == 0, "形似药与真药的规格不同", "%d 个相同" % same_spec)
	_expect(same_stripe == stripe_total, "色条颜色完全相同（形似成立）",
		"%d/%d" % [same_stripe, stripe_total])


# -------------------------------------------------------------------- 工具

func _center_name_label(boxes: Array) -> Label3D:
	var best: Label3D = null
	var best_x := 999.0
	for b: Node in boxes:
		var x: float = absf((b as Node3D).global_position.x)
		if x < best_x:
			best_x = x
			best = b.get_node_or_null("Name") as Label3D
	return best


func _count_colliders(n: Node) -> int:
	var count := 0
	var stack: Array[Node] = [n]
	while not stack.is_empty():
		var c: Node = stack.pop_back()
		if c is CollisionObject3D or c is CollisionShape3D:
			count += 1
		for ch in c.get_children():
			stack.append(ch)
	return count


func _expect(ok: bool, label: String, detail: String = "") -> void:
	var suffix := "" if detail == "" else "（%s）" % detail
	if ok:
		print("  ✓ %s%s" % [label, suffix])
	else:
		_fail += 1
		print("  ✗ %s%s" % [label, suffix])
