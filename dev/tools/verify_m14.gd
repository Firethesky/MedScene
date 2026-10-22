extends SceneTree
## M14 验收检查：流程扩展（告知分支与复盘门控）
##
## 验收项（DESIGN_V2 §M14，复盘时机按 §6-11 的「回到待机之后」定稿）：
##   1. 8 步迁移表逐条仍成立
##   2. DELIVER 同时接受 counsel（原地）与 deliver（迁移）
##   3. 跳过告知 → 记录 counseled=false；告知后 → true
##   4. 进入 REVIEW 后所有流程动作失效（按 F 不推进步骤）
##   5. 复盘页有最小停留（0.3 s 防抖），关掉后回 RUNNING 且记录已清
##   6. 复盘期间按 R → 关页、丢记录、回待机
##   7. **记录在 round_reset 之后仍然可读**（先定格再清场）
##
## ⚠️ 同 verify_m5–m10：不写业务类的类型注解，用 Node + call()/get()。
##    --script 模式下脚本先于 autoload 注册编译，写 `Director.Phase` 会直接编译失败。
##
## 用法：
##   godot --headless --path . --script res://dev/tools/verify_m14.gd

const SCENE_PATH := "res://scenes/main.tscn"
const RULES_PATH := "res://resources/data/review_rules.tres"

## Director.Step / Director.Phase 的枚举值（不在 --script 模式下引用枚举）
const STEP_IDLE := 0
const STEP_CALL := 1
const STEP_ARRIVE := 2
const STEP_TAKE_RX := 3
const STEP_VERIFY_ID := 4
const STEP_PICK := 5
const STEP_DELIVER := 7
const STEP_NOTIFY := 6

const PHASE_RUNNING := 0
const PHASE_REVIEW := 1

var _fail := 0
var _scene: Node3D
var _bus: Node
var _director: Node
var _station: Node

var _elapsed := 0.0
var _started := false

## 信号计数
var _counsel_emits := 0
var _review_opens := 0
var _review_closes := 0
var _review_payload: Array = []


func _initialize() -> void:
	var packed: PackedScene = load(SCENE_PATH)
	if packed == null:
		push_error("[M14] 无法加载 %s" % SCENE_PATH)
		_fail += 1
		quit(1)
		return
	_scene = packed.instantiate() as Node3D
	root.add_child(_scene)
	_bus = root.get_node_or_null("EventBus")
	_director = root.get_node_or_null("Director")
	if _bus == null or _director == null:
		push_error("[M14] 单例缺失：bus=%s director=%s" % [str(_bus), str(_director)])
		_fail += 1
	_bus.connect("counsel_requested", func() -> void: _counsel_emits += 1)
	_bus.connect("review_requested", _on_review_requested)
	_bus.connect("review_dismissed", func() -> void: _review_closes += 1)


func _on_review_requested(record: Variant) -> void:
	_review_opens += 1
	_review_payload.append(record)


func _process(delta: float) -> bool:
	_elapsed += delta
	if _started:
		return false
	_started = true
	_run()
	return false


func _run() -> void:
	await physics_frame
	await physics_frame
	_station = _child("Station", "Main/Station")

	# 动画压到最短：headless 下 delta 与真实时间脱钩
	_director.set("loop_delay", 0.05)
	if _station != null:
		_station.set("pick_time", 0.01)
		_station.set("place_time", 0.01)
		_station.set("deliver_time", 0.01)

	print("=== M14 验收检查 ===")
	_check_flow_table()
	_check_proxy_wiring()
	await _check_in_place()
	await _check_review_gate()
	await _check_record_survives_reset()
	await _check_reset_during_review()
	await _check_skip_window()
	_check_timing_contract()
	print("=== 结论：%s（失败 %d 项）===" % ["通过" if _fail == 0 else "未通过", _fail])
	quit(0 if _fail == 0 else 1)


# ------------------------------------------------------------------ 迁移表

func _check_flow_table() -> void:
	print("[迁移表] 8 步仍闭合，出口写在 accept 映射里")
	var consts: Dictionary = (_director.get_script() as Script).get_script_constant_map()
	var flow: Dictionary = consts.get("FLOW", {})
	_expect(flow.size() == 8, "FLOW 仍为 8 条", str(flow.size()))

	# M22 起 accept 是「动作 → next」的映射，不再是数组 + 单一 next。
	# 这条断言原来比较 `accept == ["deliver"]`，M22 之后每次都抛
	# 「Invalid operands Dictionary and Array」并把整个函数打断 —— 四条断言静默消失。
	# 这正是项目里记过的「假绿」：套件报通过，其实什么都没验。
	var bad_shape := 0
	for s2: int in flow.keys():
		if not ((flow[s2] as Dictionary).get("accept", null) is Dictionary):
			bad_shape += 1
	_expect(bad_shape == 0, "每行的 accept 都是映射", "%d 行不是" % bad_shape)

	var deliver: Dictionary = flow.get(STEP_DELIVER, {})
	var d_accept: Dictionary = deliver.get("accept", {})
	_expect(int(d_accept.get(&"deliver", -1)) == STEP_IDLE,
		"DELIVER.accept = {deliver: IDLE}", str(d_accept))
	_expect((deliver.get("in_place", []) as Array).has(&"counsel"),
		"DELIVER.in_place 含 counsel", str(deliver.get("in_place")))

	# M27：取药步的出口是 pack_done（三段动画演完才迁移），checkout 是原地动作
	var pick: Dictionary = flow.get(STEP_PICK, {})
	var p_accept: Dictionary = pick.get("accept", {})
	var p_inplace: Array = pick.get("in_place", [])
	_expect(int(p_accept.get(&"pack_done", -1)) == STEP_DELIVER,
		"PICK.accept = {pack_done: DELIVER}", str(p_accept))
	_expect(p_inplace.has(&"checkout"), "PICK.in_place 含 checkout（M27）", str(p_inplace))
	_expect(p_inplace.has(&"return_drug"), "PICK.in_place 含 return_drug（M25）", str(p_inplace))

	# 其余 6 步没有 in_place（取药与交付各有自己的原地动作）
	var extra: Array[String] = []
	for s3: int in flow.keys():
		if s3 == STEP_DELIVER or s3 == STEP_PICK:
			continue
		if not ((flow[s3] as Dictionary).get("in_place", []) as Array).is_empty():
			extra.append(str(s3))
	_expect(extra.is_empty(), "其余 6 步没有 in_place 动作", ", ".join(extra))

	# 沿「第一个出口」走一遍主链。
	#
	# **主链只有 7 步**：第 7 步（`NOTIFY` 告知用法）是第 8 步的并发格，
	# 它没有独立出口，也不该出现在主链上。第一版按「8 步都要走到」写，
	# 走表时会在 DELIVER 之后又绕回 CALL —— 那不是缺陷，是并发格的结构。
	var seen: Array[int] = []
	var cur := STEP_IDLE
	while not seen.has(cur) and seen.size() < 9:
		seen.append(cur)
		var acc: Dictionary = (flow.get(cur, {}) as Dictionary).get("accept", {})
		if acc.is_empty():
			break
		cur = int(acc.values()[0])
	_expect(seen.size() == 7 and cur == STEP_IDLE, "主链 7 步闭合回到 IDLE",
		"路径 %s → %d" % [str(seen), cur])
	_expect(not seen.has(STEP_NOTIFY), "告知用法不在主链上（并发格）", str(seen))


# ---------------------------------------------------------------- 交互接线

## 交互物到动作的接线。
##
## M24 起纸质清单不再是 `StepProxy`（一步两个子态，表表达不了），
## 它的「哪一步做什么」在 `RxPaper` 里；这里只验代理存在与身份。
## M26 起喇叭承担拦截与告知 —— 这是「一个物件两个步骤两个动作」的第三个实例。
func _check_proxy_wiring() -> void:
	print("[接线] 清单代理 / 喇叭 / 交付区")
	var rx: Node = _station.get_node_or_null("RxPaperHit") if _station != null else null
	_expect(rx != null, "存在 RxPaperHit 代理")
	if rx != null:
		_expect(String(rx.get("id")) == "rx_paper", "清单代理 id = rx_paper",
			String(rx.get("id")))
		_expect(rx.get_parent() == _station, "清单代理是 Station 的直接子节点")

	var sp: Node = _station.get_node_or_null("SpeakerHit") if _station != null else null
	_expect(sp != null, "存在 SpeakerHit 代理（M26）")
	if sp != null:
		var actions: Dictionary = sp.get("actions")
		_expect(actions.get(STEP_VERIFY_ID) == &"intercept", "核对姓名步 → intercept",
			str(actions.get(STEP_VERIFY_ID)))
		_expect(actions.get(STEP_DELIVER) == &"counsel", "交付步 → counsel",
			str(actions.get(STEP_DELIVER)))

	var delivery: Node = _station.get_node_or_null("DeliveryHit") if _station != null else null
	_expect(delivery != null and (delivery.get("actions") as Dictionary).get(STEP_DELIVER) == &"deliver",
		"交付区仍负责 deliver")


# ------------------------------------------------------ 告知：接受但不迁移

func _check_in_place() -> void:
	print("[告知] 接受、记录、但不改步骤")
	_director.call("jump_to", STEP_IDLE)
	await process_frame

	# 待机步不接受 counsel
	_expect(not bool(_director.call("request", &"counsel")), "待机步拒绝 counsel")
	_expect(_step() == STEP_IDLE, "步骤未变", _step_name())

	await _to_deliver(false)
	_expect(_step() == STEP_DELIVER, "到达交付步", _step_name())

	var before: int = _counsel_emits
	_expect(bool(_director.call("request", &"counsel")), "交付步接受 counsel")
	await process_frame
	_expect(_step() == STEP_DELIVER, "告知后仍停在交付步（不迁移）", _step_name())
	_expect(_counsel_emits == before + 1, "counsel_requested 发射一次",
		"%d → %d" % [before, _counsel_emits])
	_expect(bool(_director.call("current_record").get("counseled")), "记录 counseled = true")

	# 重复告知是安全的（讲解时想再看一遍）
	var again: int = _counsel_emits
	_expect(bool(_director.call("request", &"counsel")), "重复告知仍被接受")
	_expect(_counsel_emits == again + 1, "再次发射（面板重开），记录不重复计数",
		"%d → %d" % [again, _counsel_emits])


# ------------------------------------------------------------ 复盘门控

func _check_review_gate() -> void:
	print("[复盘] 回到待机后才开页，期间流程冻结")
	var opens_before: int = _review_opens
	_expect(bool(_director.call("request", &"deliver")), "交付被接受")
	_expect(bool(_director.call("is_pending")), "进入循环间隔")

	await _wait_step(STEP_IDLE)
	_expect(_step() == STEP_IDLE, "间隔结束回到待机", _step_name())
	_expect(_phase() == PHASE_RUNNING, "此刻复盘尚未打开（延迟 0.4 s）", str(_phase()))

	# 记录必须在 round_reset 之后仍然可读 —— 「先定格再清场」
	var rec: Object = _director.call("last_record")
	_expect(rec != null, "记录已定格")
	if rec != null:
		_expect(bool(rec.get("counseled")), "定格记录保留 counseled = true")
		_expect(int(rec.get("picked")) == 3, "定格记录 picked = 3", str(rec.get("picked")))
		_expect(bool(rec.get("delivered")), "定格记录 delivered = true")

	# 未开页时关不掉（不是错误，是防误触）
	_expect(not bool(_director.call("dismiss_review")), "未开页时 dismiss 返回 false")

	await _wait_review_open()
	_expect(_phase() == PHASE_REVIEW, "延迟后进入 REVIEW", str(_phase()))
	_expect(_review_opens == opens_before + 1, "review_requested 发射一次",
		"%d → %d" % [opens_before, _review_opens])
	if not _review_payload.is_empty():
		var payload: Object = _review_payload[-1]
		_expect(payload == rec, "payload 就是定格的记录（同一对象）")

	# 流程冻结：按 F（request call）不能推进
	var step_before: int = _step()
	_expect(not bool(_director.call("request", &"call")), "REVIEW 期间 request(call) 被拒")
	_expect(_step() == step_before, "步骤未变", _step_name())
	_expect((_director.call("allowed_actions") as Array).is_empty(), "REVIEW 期间可用动作为空")

	# 最小停留防抖
	_expect(not bool(_director.call("dismiss_review")), "0.3 s 内关不掉（防连按）")
	await _wait_seconds(0.35)
	var closes_before: int = _review_closes
	_expect(bool(_director.call("dismiss_review")), "超过最小停留后可关闭")
	_expect(_phase() == PHASE_RUNNING, "回到 RUNNING", str(_phase()))
	_expect(_review_closes == closes_before + 1, "review_dismissed 发射一次")
	_expect(_director.call("last_record") == null, "关闭后记录已清空")

	# 关闭后流程恢复可用
	_expect(bool(_director.call("request", &"call")), "关闭后可叫下一轮")
	_expect(_step() == STEP_CALL, "步骤推进到叫号", _step_name())
	_director.call("reset")
	await process_frame


# --------------------------------------------------- 跳过告知 → 复盘内容

func _check_record_survives_reset() -> void:
	print("[求值] 跳过告知 → 1 条漏项；告知 → 0 条")
	var rules: Resource = load(RULES_PATH)
	_expect(rules != null, "规则表可加载")
	if rules == null:
		return

	# 跳过告知的一轮
	await _to_deliver(false)
	_expect(not bool(_director.call("current_record").get("counseled")), "未告知 → counseled = false")
	_director.call("request", &"deliver")
	await _wait_step(STEP_IDLE)
	var skipped: Object = _director.call("last_record")
	_expect(skipped != null and not bool(skipped.get("counseled")),
		"定格记录仍是 counseled = false（没有被清成默认值）")
	if skipped != null:
		var violated: Array = rules.call("evaluate", skipped.call("to_facts"))
		_expect(violated.size() == 1, "求值 → 1 条漏项", str(violated.size()))
		if violated.size() == 1:
			_expect(String(violated[0].get("id")) == "counsel_missing",
				"漏项 id = counsel_missing")

	# 告知过的一轮
	await _to_deliver(true)
	_director.call("request", &"deliver")
	await _wait_step(STEP_IDLE)
	var told: Object = _director.call("last_record")
	if told != null:
		var ok: Array = rules.call("evaluate", told.call("to_facts"))
		_expect(ok.is_empty(), "告知后求值 → 0 条", str(ok.size()))


# ------------------------------------------------------------ 复盘期间复位

func _check_reset_during_review() -> void:
	print("[复位] 复盘期间按 R")
	await _to_deliver(true)
	_director.call("request", &"deliver")
	await _wait_step(STEP_IDLE)
	await _wait_review_open()
	_expect(_phase() == PHASE_REVIEW, "进入复盘", str(_phase()))

	var closes_before: int = _review_closes
	_director.call("reset")
	await process_frame
	_expect(_phase() == PHASE_RUNNING, "复位后退出 REVIEW", str(_phase()))
	_expect(_review_closes == closes_before + 1, "review_dismissed 已广播（面板据此收尾）")
	_expect(_director.call("last_record") == null, "记录已清空")
	_expect(_step() == STEP_IDLE, "回到待机", _step_name())


# ------------------------------------------------ 复盘延迟窗口内复位

func _check_skip_window() -> void:
	print("[窗口] 回到待机后 0.4 s 内复位，不应再弹复盘")
	await _to_deliver(false)
	_director.call("request", &"deliver")
	await _wait_step(STEP_IDLE)
	_expect(_phase() == PHASE_RUNNING, "刚回待机时是 RUNNING")
	_director.call("reset")
	await _wait_seconds(0.6)
	_expect(_phase() == PHASE_RUNNING, "复位作废了延迟开页", str(_phase()))
	_expect(_step() == STEP_IDLE, "仍是待机", _step_name())


# ------------------------------------------------------------ 时长契约

func _check_timing_contract() -> void:
	print("[契约] 复盘不再承担患者滑出")
	var consts: Dictionary = (_director.get_script() as Script).get_script_constant_map()
	var loop_delay := float(consts.get("LOOP_DELAY", 0.0))
	var review_delay := float(consts.get("REVIEW_DELAY", 0.0))
	var min_review := float(consts.get("MIN_REVIEW_MS", 0.0)) / 1000.0
	var slide_out := 1.5
	var stage: Node = _child("PatientStage", "Main/PatientStage")
	if stage != null:
		slide_out = float(stage.get("slide_out_time"))

	_expect(is_equal_approx(loop_delay, 3.0), "LOOP_DELAY 保持 3.0（未降到 0.6）",
		"%.2f" % loop_delay)
	_expect(loop_delay > slide_out, "循环间隔 > 患者滑出（患者先离场）",
		"%.2f > %.2f" % [loop_delay, slide_out])
	_expect(review_delay > 0.0 and review_delay < loop_delay,
		"复盘延迟 0 < d < 循环间隔", "%.2f" % review_delay)
	_expect(min_review < slide_out, "最小停留不再承担滑出（可短于滑出）",
		"%.2f < %.2f" % [min_review, slide_out])


# ------------------------------------------------------------------ 驱动

## 走到交付步。counsel=true 时在交付步按下「告知用药」
func _to_deliver(counsel: bool) -> void:
	_director.call("jump_to", STEP_IDLE)
	await process_frame
	_director.call("request", &"call")
	await process_frame
	_director.call("request", &"patient_arrived")
	await process_frame
	_director.call("request", &"rx_placed")     # 清单落窗台（正式流程里是自动的）
	await process_frame
	_director.call("request", &"receive_rx")    # 取清单
	_director.call("request", &"paper_down")    # 放下清单
	await process_frame
	# 取药：第三轮清单不打勾，直接调真实药盒的业务动作
	for b in _station.call("drug_boxes"):
		if is_instance_valid(b):
			(b as Node).call("execute")
	await process_frame
	_director.call("request", &"checkout")      # 扫描出库并打包
	# M27：三段动画演完才迁移到交付
	await _wait_step(7)
	await process_frame
	if counsel:
		_director.call("request", &"counsel")
		await process_frame


func _wait_step(target: int) -> void:
	var n := 0
	while _step() != target and n < 4000:
		await process_frame
		n += 1


func _wait_review_open() -> void:
	var n := 0
	while _phase() != PHASE_REVIEW and n < 8000:
		await process_frame
		n += 1


## 按「模拟时间」等待：headless 下 delta 与真实时间脱钩
func _wait_seconds(sec: float, max_frames: int = 20000) -> void:
	var t0 := _elapsed
	var n := 0
	while _elapsed - t0 < sec and n < max_frames:
		await process_frame
		n += 1


## main.tscn 的根节点就是 Main（不是 Main 的子节点），dev 场景则是 Main/... 两层。
## 两种都试一次，免得验收脚本绑死某一种场景组织方式。
func _child(a: String, b: String) -> Node:
	var n := _scene.get_node_or_null(a)
	return n if n != null else _scene.get_node_or_null(b)


func _step() -> int:
	return int(_director.get("current_step"))

func _phase() -> int:
	return int(_director.get("phase"))


func _step_name() -> String:
	return String(_director.call("step_name"))


func _expect(ok: bool, label: String, detail: String = "") -> void:
	var suffix := "" if detail == "" else "（%s）" % detail
	if ok:
		print("  ✓ %s%s" % [label, suffix])
	else:
		_fail += 1
		print("  ✗ %s%s" % [label, suffix])
