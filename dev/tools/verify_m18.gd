extends SceneTree
## M18 验收检查：形似药与静态标识
##
## 验收项（DESIGN_V2 §M18）：
##   1. 目标药与形似药同屏可见（同一视野、并排、标签可读）
##   2. 形似药不可交互（对准无提示、没有任何碰撞体）
##   3. 3 个标识存在、无碰撞、不在交互层（M28 增右侧墙警示牌）
##   4. 12 个锚点坐标零变化
##   5. 标识文字在 1080p 下达到最小可读字号
##
## ⚠️ 同 verify_m5–m17：不写业务类的类型注解，用 Node + call()/get()。
## 判「是不是交互物」用鸭子类型（有没有 execute/is_available），不用 `is Interactable`：
## `--script` 下全局类名不可靠，而方法存在性在运行期是确定的。
##
## 用法：
##   godot --headless --path . --script res://dev/tools/verify_m18.gd

## 全局类名在 `--script` 下不可靠（与 verify_m29 同一条经验），工具类用 preload
const TM := preload("res://scripts/util/text_metrics.gd")

const SCENE_PATH := "res://dev/dev_m18.tscn"

## 锚点期望值（来自 build_scene 的尺度表，与 docs/SPACE.md §5 一致）。
## 抽三个代表点：视点、窗口交付区、药柜 1 号格位 —— 分别覆盖三个功能区。
const ANCHOR_SAMPLES := {
	"CameraAnchor": Vector3(0.0, 1.20, 0.25),
	"DeliveryArea": Vector3(0.25, 1.01, -1.20),
	"CabinetSlot_1": Vector3(-0.90, 1.30, 1.53),
}

var _fail := 0
var _scene: Node3D
var _station: Node
var _signs: Node
var _rig: Node
var _it: Node
var _director: Node

var _started := false


func _initialize() -> void:
	var packed: PackedScene = load(SCENE_PATH)
	if packed == null:
		push_error("[M18] 无法加载 %s" % SCENE_PATH)
		_fail += 1
		quit(1)
		return
	_scene = packed.instantiate() as Node3D
	root.add_child(_scene)
	_station = _scene.get_node_or_null("Main/Station")
	_signs = _scene.get_node_or_null("Main/Signs")
	_rig = _scene.get_node_or_null("Main/CameraRig")
	_it = _scene.get_node_or_null("Main/Interactor")
	_director = root.get_node_or_null("Director")
	if _station == null or _signs == null or _rig == null or _it == null:
		push_error("[M18] 场景或单例缺失：station=%s signs=%s rig=%s it=%s"
			% [str(_station), str(_signs), str(_rig), str(_it)])
		_fail += 1


func _process(_delta: float) -> bool:
	if _started:
		return false
	_started = true
	_run()
	return false


func _run() -> void:
	await physics_frame
	await physics_frame
	print("=== M18 验收检查 ===")
	_check_decoys()
	await _check_decoy_gate()
	await _check_same_view()
	_check_signs()
	_check_anchors()
	await _check_regression()
	print("=== 结论：%s（失败 %d 项）===" % ["通过" if _fail == 0 else "未通过", _fail])
	quit(0 if _fail == 0 else 1)


# ------------------------------------------------------------------ 形似药

func _check_decoys() -> void:
	print("[形似药] 数量、位置、标签、可取（M25 反转）")
	var boxes: Array = _station.call("drug_boxes")
	var decoys: Array = _station.call("decoys")
	_expect(boxes.size() == 3, "本轮 3 盒药", str(boxes.size()))
	# M29 内容扩充：每味药两盒形似药（一左一右），共 6 盒
	_expect(decoys.size() == 6, "6 盒形似药（每味药两盒）", str(decoys.size()))

	# M25 反转：形似药必须可取。V2 的「不继承 Interactable / 无碰撞」两条
	# 断言在这里逐条反了过来 —— 保留原位置，是为了让下一个人一眼看到
	# 「这条判据被推翻过」，而不是以为它从来没存在
	var interactable := 0
	var has_collision := 0
	for d: Node in decoys:
		if d.has_method("execute") and d.has_method("is_available"):
			interactable += 1
		if d is CollisionObject3D:
			has_collision += 1
	_expect(interactable == decoys.size(), "形似药是可交互物（M25 起可取）",
		"%d / %d" % [interactable, decoys.size()])
	_expect(has_collision == decoys.size(), "形似药有命中体（可被射线命中）",
		"%d / %d" % [has_collision, decoys.size()])

	# 逐个格位：三盒以 0.19 m 等距排开、同高同深；两盒形似药的标签各自对得上数据
	var bad_pos := 0
	var bad_label := 0
	var same_spec := 0
	var pair_short := 0
	var real_rank: Array[int] = []
	for i in boxes.size():
		var b: Node3D = boxes[i]
		var pair: Array = _station.call("decoys_for", i)
		if pair.size() != 2:
			pair_short += 1
			continue
		var drug: Resource = b.get("drug")
		var expect_items: Array = drug.call("decoy_items")

		# 三盒的 x 排序：真药落在第几个位置（0 左 / 1 中 / 2 右）
		var xs: Array[float] = [b.global_position.x]
		for d: Node3D in pair:
			xs.append(d.global_position.x)
		xs.sort()
		var gaps_ok := true
		for g in range(1, xs.size()):
			if absf((xs[g] - xs[g - 1]) - 0.19) > 0.005:
				gaps_ok = false
		if not gaps_ok:
			bad_pos += 1
		real_rank.append(xs.find(b.global_position.x))

		for k in 2:
			var d: Node3D = pair[k]
			if absf(d.global_position.y - b.global_position.y) > 0.005 \
					or absf(d.global_position.z - b.global_position.z) > 0.005:
				bad_pos += 1
			# M29 起药名按剂型折行（「阿莫西林 / 胶囊」），断言必须先去换行再比 ——
			# 否则实现正确时这条也会红（看起来像「标签缺药名」）。
			var txt: String = String(d.call("box_label_text")).replace("\n", "")
			var item: Dictionary = expect_items[k] if k < expect_items.size() else {}
			if not txt.contains(String(item.get("name", ""))) \
					or not txt.contains(String(item.get("spec", ""))):
				bad_label += 1
			# 形似点必须成立：规格不同，否则「药名与规格核对」的灰色条目没有依据
			if String(item.get("spec", "")) == String(drug.get("spec")):
				same_spec += 1
	_expect(pair_short == 0, "每味药都摆了两盒形似药", "%d 味不足" % pair_short)
	_expect(bad_pos == 0, "同格位三盒以 0.19 m 等距排开、同高同深", "错位 %d 处" % bad_pos)
	_expect(bad_label == 0, "两盒形似药的标签各自含药名与规格", "缺项 %d 盒" % bad_label)
	_expect(same_spec == 0, "两盒形似药的规格都与真药不同（形似点成立）", "%d 盒相同" % same_spec)
	# 真药不能永远居中：否则观众两轮就学会「拿中间那盒」，绕过「看清药名」
	real_rank.sort()
	_expect(real_rank == [0, 1, 2], "真药位置按药错开（左 / 中 / 右各一次）", str(real_rank))

	# 数据层：三味药都配了形似药
	var rx: Resource = _director.get("prescription")
	var drugs: Array = rx.get("drugs") if rx != null else []
	var missing := 0
	for dr: Resource in drugs:
		if not bool(dr.call("has_decoy")):
			missing += 1
	_expect(missing == 0, "处方内每味药都配了形似药", "缺 %d" % missing)


## 对准形似药 → **命中它本身**（M25 反转）。
##
## 仍然显式关掉吸附：判据要回答「形似药自己能不能被命中」，
## 不能靠吸附把准星从形似药拽到真药上去凑答案。
func _check_decoy_gate() -> void:
	print("[门禁] 对准形似药 → 命中且可取")
	_director.call("jump_to", int(_director.call("step_index", "PICK")), "M25 验收")  # 药盒全部可用
	await process_frame
	var decoy: Node3D = _station.call("decoy_for", 0) as Node3D
	if decoy == null:
		_expect(false, "存在 1 号形似药")
		return

	var old_snap: bool = bool(_it.get("snap_enabled"))
	_it.set("snap_enabled", false)
	_aim(decoy.global_position)
	await physics_frame
	_it.call("refresh")
	var t: Object = _it.call("get_target")
	_expect(t == decoy, "对准形似药 → 命中它本身（不是真药）",
		String(t.get("name")) if t != null else "null")
	_expect(String(decoy.call("get_prompt")) == "按 F · 取药", "形似药提示为「取药」",
		String(decoy.call("get_prompt")))
	_it.set("snap_enabled", old_snap)

	# 对照：对准真正的药盒仍能命中（排除「射线整体坏了」这种假通过）
	var box: Node3D = (_station.call("drug_boxes") as Array)[0] as Node3D
	_aim(box.global_position)
	await physics_frame
	_it.call("refresh")
	var t2: Object = _it.call("get_target")
	_expect(t2 != null and t2 == box, "对照：对准药盒仍命中",
		String(t2.get("name")) if t2 != null else "null")


# ------------------------------------------------------------ 同屏可见

func _check_same_view() -> void:
	print("[同屏] 目标药与形似药在同一视野内")
	var cam: Camera3D = _rig.call("get_camera")
	var vp: Viewport = cam.get_viewport()
	var boxes: Array = _station.call("drug_boxes")
	var visible := 0
	for i in boxes.size():
		var b: Node3D = boxes[i]
		var d: Node3D = _station.call("decoy_for", i) as Node3D
		if d == null:
			continue
		# 站在柜前看该格位中心
		_aim((b.global_position + d.global_position) * 0.5)
		await physics_frame
		var rect: Rect2 = vp.get_visible_rect()
		var ok_b: bool = not cam.is_position_behind(b.global_position) \
			and rect.has_point(cam.unproject_position(b.global_position))
		var ok_d: bool = not cam.is_position_behind(d.global_position) \
			and rect.has_point(cam.unproject_position(d.global_position))
		if ok_b and ok_d:
			visible += 1
	_expect(visible == 3, "3 组「药盒 + 形似药」都能同屏看到", "%d/3" % visible)


# -------------------------------------------------------------------- 标识

func _check_signs() -> void:
	print("[标识] 3 个静态标识，非交互、可读")
	_expect(int(_signs.call("sign_count")) == 3, "恰好 3 个标识（M28 新增警示牌）",
		str(_signs.call("sign_count")))
	var ids: Array = _signs.call("sign_ids")
	_expect(ids.has("high_alert") and ids.has("education") and ids.has("safety_notice"),
		"id 为高警示 + 宣教栏 + 警示牌", str(ids))

	var bad := 0
	for id: String in ids:
		var n: Node3D = _signs.call("sign_node", id) as Node3D
		if n == null:
			bad += 1
			continue
		# 无碰撞、无交互方法 —— 需求 §8「不得成为新的交互点」
		var stack: Array[Node] = [n]
		while not stack.is_empty():
			var c: Node = stack.pop_back()
			if c is CollisionObject3D or c is CollisionShape3D:
				bad += 1
			if c.has_method("execute"):
				bad += 1
			for ch in c.get_children():
				stack.append(ch)
	_expect(bad == 0, "标识无碰撞、无交互方法", "%d 处" % bad)

	var ha: String = String(_signs.call("sign_text", "high_alert"))
	var ed: String = String(_signs.call("sign_text", "education"))
	_expect(ha.contains("高警示") and ha.contains("双人核对"), "高警示标识文案完整", ha.replace("\n", " / "))
	_expect(ed.contains("用药交代"), "宣教栏有标题", ed.split("\n")[0])
	_expect(ed.contains("发药不是把药递出去"), "宣教栏含内核那句话")
	_expect(ed.contains("餐前") and ed.contains("过敏"), "宣教栏含三个交代点")

	# 最小字高（米）：字号 × 像素尺寸。1080p 下 3 m 处 4 cm 约 19 px，是本项目的下限
	var h: float = float(_signs.call("min_glyph_height"))
	_expect(h >= 0.040, "最小字高 ≥ 4 cm（1080p 可读）", "%.3f m" % h)

	# 位置：高警示在柜前（z>1.5），宣教栏在左墙（x<-2.9）
	var hp: Vector3 = (_signs.call("sign_node", "high_alert") as Node3D).global_position
	var ep: Vector3 = (_signs.call("sign_node", "education") as Node3D).global_position
	_expect(hp.z > 1.5, "高警示标识贴在药柜上", "z=%.3f" % hp.z)
	_expect(ep.x < -2.9, "宣教栏贴在左墙", "x=%.3f" % ep.x)

	# M28：右侧墙警示牌（需求 §6.6「纯装饰静态文字，不可交互」）
	var sp: Vector3 = (_signs.call("sign_node", "safety_notice") as Node3D).global_position
	_expect(sp.x > 2.9, "警示牌贴在右侧墙", "x=%.3f" % sp.x)
	var sn: String = String(_signs.call("sign_text", "safety_notice"))
	_expect(sn.contains("核对") and sn.contains("药名"), "警示牌是一句核对提示",
		sn.replace("\n", " / "))
	# 按这块牌自己的字高算像素：三块牌距离不同，不能用全局最小值
	var sglyph := float(_signs.call("sign_glyph_min", "safety_notice"))
	var sdist := Vector3(0.0, 1.20, 0.25).distance_to(sp)
	var spx := sglyph * TM.px_per_meter(sdist, 75.0, 1080)
	_expect(spx >= 14.0, "警示牌字高在 1080p 下 ≥ 14 px", "%.1f px（%.2f m）" % [spx, sdist])


# -------------------------------------------------------------------- 锚点

func _check_anchors() -> void:
	print("[锚点] 13 个锚点坐标零变化")
	var anchors: Node = _scene.get_node_or_null("Main/Anchors")
	if anchors == null:
		_expect(false, "存在 Anchors 节点")
		return
	# M24 新增 PaperDesk（纸质清单的桌面落点），12 → 13。
	# 数量仍然要钉住：多出来的锚点意味着有人往场景里塞了未登记的空间基准
	_expect(anchors.get_child_count() == 13, "锚点为 13 个（M24 新增 PaperDesk）",
		str(anchors.get_child_count()))

	var off := 0
	for n: String in ANCHOR_SAMPLES:
		var m: Node3D = anchors.get_node_or_null(n) as Node3D
		if m == null or m.position.distance_to(ANCHOR_SAMPLES[n]) > 0.005:
			off += 1
	_expect(off == 0, "抽样锚点坐标与尺度表一致（容差 5 mm）", "偏 %d 个" % off)


# -------------------------------------------------------------------- 回归

func _check_regression() -> void:
	print("[回归] 形似药没有抢走药盒的交互")
	_director.call("jump_to", int(_director.call("step_index", "PICK")), "M18 验收")
	await process_frame
	var boxes: Array = _station.call("drug_boxes")
	var avail := 0
	for b: Node in boxes:
		if bool(b.call("is_available")):
			avail += 1
	_expect(avail == 3, "取药步 3 盒药全部可用", "%d/3" % avail)

	# 每盒药都还能被中心射线命中（形似药不挡）
	var hit := 0
	_it.set("snap_enabled", false)
	for b: Node3D in boxes:
		_aim(b.global_position)
		await physics_frame
		_it.call("refresh")
		if _it.call("get_target") == b:
			hit += 1
	_it.set("snap_enabled", true)
	_expect(hit == 3, "3 盒药都能被射线命中（形似药不挡）", "%d/3" % hit)


# -------------------------------------------------------------------- 工具

func _aim(pos: Vector3) -> void:
	var cam: Camera3D = _rig.call("get_camera")
	var d: Vector3 = pos - cam.global_position
	_rig.call("set_view_deg", rad_to_deg(atan2(-d.x, -d.z)),
		rad_to_deg(atan2(d.y, Vector2(d.x, d.z).length())))


func _expect(ok: bool, label: String, detail: String = "") -> void:
	var suffix := "" if detail == "" else "（%s）" % detail
	if ok:
		print("  ✓ %s%s" % [label, suffix])
	else:
		_fail += 1
		print("  ✗ %s%s" % [label, suffix])
