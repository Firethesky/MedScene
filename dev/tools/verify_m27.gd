extends SceneTree
## M27 验收检查：扫描打包
##
## 判据（DESIGN_V3 §2-M27）：
##   ① 一个动作走完三阶段（飞行 → 扫描 → 打包）
##   ② 期间重复触发被拒
##   ③ **缺药也能完成**（不设数量门禁）
##   ④ 动画全部结束才迁移（不是按下即迁移）
##   ⑤ 复位打断时不留残影（纸袋与药盒都被清）
##   ⑥ 步骤条在 `PICK` 内不动
##
## ③ 是需求的核心表达：需求 §4.3「系统不数数」—— 取了两盒也能扫描、也能交付，
## 代价只是复盘记红。任何「顺手加个数量校验」的改动都会被这条断言挡住。
##
## ④ 的判据是**结构性的**：`checkout` 在迁移表里是 `in_place`，
## 出口是 `pack_done`（Station 演完三段才提交）。所以这里既量时间，也量
## 「`pack_finished` 一定早于步骤迁移」。
##
## ⚠️ 同 verify_m5–m29：不写业务类的类型注解，用 Node + call()/get()。
##
## 用法：
##   godot --headless --path . --script res://dev/tools/verify_m27.gd

const SCENE_PATH := "res://scenes/main.tscn"

const STEP_IDLE := 0
const STEP_PICK := 5
const STEP_DELIVER := 7

## 压短后的三段时长（与脚本里 set 的值一致）
const FLY := 0.12
const SCAN := 0.15
const PACK := 0.18

var _fail := 0
var _scene: Node3D
var _station: Node
var _director: Node
var _bus: Node
var _paper: Node

var _started := false
var _events: Array[StringName] = []
var _steps: Array[int] = []


func _initialize() -> void:
	var packed: PackedScene = load(SCENE_PATH)
	if packed == null:
		push_error("[M27] 无法加载 %s" % SCENE_PATH)
		_fail += 1
		quit(1)
		return
	_scene = packed.instantiate() as Node3D
	root.add_child(_scene)
	_station = _scene.get_node_or_null("Station")
	_director = root.get_node_or_null("Director")
	_bus = root.get_node_or_null("EventBus")
	if _station == null or _director == null:
		push_error("[M27] 场景或单例缺失")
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
	print("=== M27 扫描打包 ===")
	if _fail > 0:
		print("场景加载失败，终止")
		quit(1)
		return
	_paper = _station.get_node_or_null("RxPaper")
	_station.set("place_time", FLY)
	_station.set("scan_time", SCAN)
	_station.set("pack_time", PACK)

	_bus.connect("pack_started", func() -> void: _events.append(&"pack_started"))
	_bus.connect("pack_finished", func() -> void: _events.append(&"pack_finished"))
	_bus.connect("step_changed", func(s: int, _p: Dictionary) -> void: _steps.append(s))

	await _check_phases()
	await _check_missing_drug()
	await _check_reset()
	_check_timing_params()

	print("\n=== 失败 %d 项 ===" % _fail)
	quit(1 if _fail > 0 else 0)


# ------------------------------------------------------------ 三阶段

func _check_phases() -> void:
	print("\n[三阶段] 一个动作走完飞行 / 扫描 / 打包")
	await _to_pick()
	await _take_all(3)
	_events.clear()
	_steps.clear()

	var t0 := Time.get_ticks_msec()
	var ok := bool(_director.call("request", &"checkout"))
	_expect(ok, "checkout 被接受")
	_expect(_step() == STEP_PICK, "按下那一刻仍停在取药（不是立刻迁移）", _step_name())
	_expect(bool(_director.call("is_packing")), "进入打包状态")

	# ② 期间重复触发被拒
	var again := bool(_director.call("request", &"checkout"))
	_expect(not again, "打包期间再次 checkout 被拒")
	_expect(_step() == STEP_PICK, "被拒后仍在取药", _step_name())

	# ⑥ 打包期间步骤条不动：循环条件是 `step == PICK`，
	# 所以「循环跑了多轮」本身就证明这段时间里步骤没变
	var samples := 0
	while _step() == STEP_PICK and Time.get_ticks_msec() - t0 < 3000:
		samples += 1
		await create_timer(0.03).timeout
	var elapsed := Time.get_ticks_msec() - t0
	_expect(_step() == STEP_DELIVER, "三段演完后迁移到交付", _step_name())
	_expect(samples >= 3, "打包期间停留了多帧（步骤条没有提前跳）", "%d 次采样" % samples)

	# ④ 时间下界：至少飞 + 扫 + 包
	var floor_ms := int((FLY + SCAN + PACK) * 1000.0 * 0.85)
	_expect(elapsed >= floor_ms, "迁移不早于三段动画（≥ 85% 时长）",
		"%d ms ≥ %d ms" % [elapsed, floor_ms])

	# 事件顺序：pack_started → pack_finished，且 finished 之后才迁移
	_expect(_events.size() == 2, "pack_started / pack_finished 各一次", str(_events))
	_expect(not _events.is_empty() and _events[0] == &"pack_started", "先 pack_started",
		str(_events))
	_expect(_events.size() >= 2 and _events[1] == &"pack_finished", "后 pack_finished",
		str(_events))
	_expect(_steps.size() == 1 and _steps[0] == STEP_DELIVER, "只发生一次步骤迁移",
		str(_steps))
	_expect(not bool(_director.call("is_packing")), "完成后打包状态已清")

	# 纸袋
	var bag: Node3D = _station.call("bag") as Node3D
	_expect(bag != null, "打包产生了纸袋")
	if bag != null:
		_expect(bag.get_child_count() >= 2, "纸袋有袋体 + 折口",
			str(bag.get_child_count()))
		var flap: Node3D = bag.get_node_or_null("Flap") as Node3D
		if flap != null:
			await create_timer(0.3).timeout
			_expect(absf(flap.rotation_degrees.x) < 5.0, "折口已合上",
				"%.0f°" % flap.rotation_degrees.x)
		var scan: Vector3 = _anchor("ScanArea")
		_expect(bag.global_position.distance_to(scan) < 0.35, "纸袋在扫描区",
			"%.2f m" % bag.global_position.distance_to(scan))

	var hidden := 0
	for b in _station.call("drug_boxes"):
		if is_instance_valid(b) and not bool((b as Node3D).visible):
			hidden += 1
	_expect(hidden == 3, "三盒都进袋（不可见）", "%d / 3" % hidden)


# ------------------------------------------------------------ 缺药也能完成

func _check_missing_drug() -> void:
	print("\n[缺药] 只取两盒也能扫描交付（系统不数数）")
	await _to_pick()
	await _take_all(2)
	_events.clear()
	var third: Node = (_station.call("drug_boxes") as Array)[2]
	_expect(not bool(third.call("is_taken")), "第 3 盒没取（留在柜上）")

	var ok := bool(_director.call("request", &"checkout"))
	_expect(ok, "只取两盒时 checkout 仍被接受")
	await _wait_until(func() -> bool: return _step() == STEP_DELIVER, 3.0)
	_expect(_step() == STEP_DELIVER, "缺药也能完成本步", _step_name())
	_expect(bool(third.call("is_available")) or not bool(third.call("is_taken")),
		"没取的那盒没被顺手捎走")
	var pos: Vector3 = (third as Node3D).global_position
	_expect(pos.distance_to(_anchor("CabinetSlot_3")) < 0.6, "第 3 盒仍在药柜",
		"%.2f m" % pos.distance_to(_anchor("CabinetSlot_3")))
	_expect(_events.has(&"pack_finished"), "缺药也走完了打包", str(_events))


# ------------------------------------------------------------ 复位打断

func _check_reset() -> void:
	print("\n[复位] 打包中途复位不留残影")
	await _to_pick()
	await _take_all(3)
	_director.call("request", &"checkout")
	# 等到打包段（纸袋已出现）再复位
	var ok := await _wait_until(func() -> bool:
		return _station.call("bag") != null, 3.0)
	_expect(ok, "打包中确实建出了纸袋")
	_expect(_station.call("bag") != null, "复位前纸袋存在")

	_director.call("reset")
	await create_timer(0.1).timeout
	_expect(_step() == STEP_IDLE, "复位回到待机", _step_name())
	_expect(_station.call("bag") == null, "复位清掉了纸袋")
	_expect(not bool(_director.call("is_packing")), "复位清掉了打包状态")
	var boxes: Array = _station.call("drug_boxes")
	_expect(boxes.size() == 3, "药盒重建 3 盒", str(boxes.size()))
	var fresh := 0
	for b in boxes:
		if is_instance_valid(b) and bool((b as Node3D).visible) \
				and not bool((b as Node).call("is_taken")):
			fresh += 1
	_expect(fresh == 3, "重建后的药盒都可见、都未取", "%d / 3" % fresh)

	# 复位后再扫一次仍然能走完（打包状态没有卡住）
	await _to_pick()
	await _take_all(3)
	_expect(bool(_director.call("request", &"checkout")), "复位后 checkout 仍可用")
	await _wait_until(func() -> bool: return _step() == STEP_DELIVER, 3.0)
	_expect(_step() == STEP_DELIVER, "复位后仍能完成打包", _step_name())


# ------------------------------------------------------------ 参数

## 三段时长都是 `@export`，验收里被压短了；这里只验「三段都存在且关系合理」。
## 设计值（0.40 / 0.50 / 0.60）写在 DESIGN_V3 §2-M27，不在这里复制一份 ——
## 复制的那份迟早和实现分叉，而这条断言又无法区分「读的是默认值还是实例值」。
func _check_timing_params() -> void:
	print("\n[节奏] 三段时长")
	var fly := float(_station.get("place_time"))
	var scan := float(_station.get("scan_time"))
	var pack := float(_station.get("pack_time"))
	_expect(fly > 0.0 and scan > 0.0 and pack > 0.0, "三段时长都是正数",
		"%.2f / %.2f / %.2f" % [fly, scan, pack])
	_expect(pack >= scan, "打包不短于扫描（袋子要张开再合上）",
		"%.2f vs %.2f" % [pack, scan])


# -------------------------------------------------------------------- 工具

func _to_pick() -> void:
	_director.call("reset")
	await create_timer(0.05).timeout
	_director.call("request", &"call")
	_director.call("request", &"patient_arrived")
	await create_timer(0.75).timeout
	_director.call("request", &"receive_rx")
	await create_timer(0.6).timeout
	if _step() != STEP_PICK:
		# 纸面放下：核对姓名 → 取药
		_director.call("request", &"paper_down")
		await create_timer(0.4).timeout
	if _step() != STEP_PICK:
		_expect(false, "（前置）到达取药", _step_name())


## 取 n 盒真药（等落地，避免还在飞的时候按扫描台）
func _take_all(n: int) -> void:
	var boxes: Array = _station.call("drug_boxes")
	for i in mini(n, boxes.size()):
		var b: Node = boxes[i]
		if not is_instance_valid(b):
			continue
		b.set("flight_time", 0.05)
		b.call("execute")
		await create_timer(0.08).timeout


func _anchor(n: String) -> Vector3:
	var m: Node3D = _scene.get_node_or_null("Anchors/" + n) as Node3D
	return m.global_position if m != null else Vector3.ZERO


func _step() -> int:
	return int(_director.get("current_step"))


func _step_name() -> String:
	return String(_director.call("step_name"))


func _wait_until(pred: Callable, timeout: float) -> bool:
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < int(timeout * 1000.0):
		if bool(pred.call()):
			return true
		await create_timer(0.03).timeout
	return bool(pred.call())


func _expect(ok: bool, label: String, detail: String = "") -> void:
	var suffix := "" if detail == "" else "（%s）" % detail
	if ok:
		print("  ✓ %s%s" % [label, suffix])
	else:
		_fail += 1
		print("  ✗ %s%s" % [label, suffix])
