extends SceneTree
## M22 验收检查：流程内核 v3
##
## 判据（DESIGN_V3 §2-M22）：
##   ① 8 步闭合、走完回 IDLE
##   ② `VERIFY_ID` 两条出口分别落到 `PICK` / `IDLE`
##   ③ `NOTIFY` 与 `DELIVER` 同一时刻都可用
##   ④ 相符时 `intercept` 不在可用集、按下去被拒
##   ⑤ 拦截后不经过 `PICK`
##   ⑥ `return_drug` 在 `PICK` 内是 `in_place`（步骤不动）
##   ⑦ R 复位后无残留分支状态
##
## 本模块是**内核**验收：全部通过 `Director.request()` 直接驱动，不点 3D 物件。
## 理由：M24/M26/M27 的物件还没落地（纸的三态、喇叭、打包动画），
## 用物件驱动会把内核的验收绑在三个未完成模块上。
## 物件级的联调属于 M33。
##
## ⚠️ 同 verify_m5–m29：不写业务类的类型注解，用 Node + call()/get()。
##
## 用法：
##   godot --headless --path . --script res://dev/tools/verify_m22.gd

const SCENE_PATH := "res://scenes/main.tscn"
const STEP_COUNT := 8

var _fail := 0
var _scene: Node3D
var _director: Node
var _started := false

## 走过的步骤（含并发格）
var _visited: Dictionary = {}
## 收到的分支信号
var _branches: Array[StringName] = []
## 收到的阻断提示
var _blocked: Array[String] = []
## 处方广播次数 / 屏幕态
var _rx_broadcasts := 0
var _screens: Array[StringName] = []


func _initialize() -> void:
	var packed: PackedScene = load(SCENE_PATH)
	if packed == null:
		push_error("[M22] 无法加载 %s" % SCENE_PATH)
		_fail += 1
		quit(1)
		return
	_scene = packed.instantiate() as Node3D
	root.add_child(_scene)
	_director = root.get_node_or_null("Director")
	if _director == null:
		push_error("[M22] 找不到 Director")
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
	print("=== M22 流程内核 v3 ===")
	if _fail > 0:
		quit(1)
		return

	_director.set("loop_delay", 0.05)
	_connect_probes()

	_check_tables()
	await _check_walk()
	await _check_branch()
	await _check_concurrent()
	await _check_in_place()
	await _check_reset()
	await _check_hooks()

	print("\n=== 失败 %d 项 ===" % _fail)
	quit(1 if _fail > 0 else 0)


func _connect_probes() -> void:
	var bus := root.get_node_or_null("EventBus")
	bus.connect("step_changed", func(step: int, payload: Dictionary) -> void:
		_visited[step] = true
		for c: int in payload.get("concurrent", []):
			_visited[c] = true)
	bus.connect("step_branched", func(b: StringName) -> void: _branches.append(b))
	bus.connect("step_blocked", func(msg: String) -> void: _blocked.append(msg))
	bus.connect("prescription_updated", func(_rx: Variant) -> void: _rx_broadcasts += 1)
	bus.connect("screen_content_changed", func(id: StringName) -> void: _screens.append(id))


# ------------------------------------------------------------------ 表结构

func _check_tables() -> void:
	print("\n[表] 8 步与迁移表结构")
	var names: Dictionary = _director.get("STEP_NAMES")
	var flow: Dictionary = _director.get("FLOW")
	var conc: Dictionary = _director.get("CONCURRENT")

	_expect(names.size() == STEP_COUNT, "步骤名 8 条", str(names.size()))
	_expect(flow.size() == STEP_COUNT, "迁移表 8 行", str(flow.size()))

	var missing := 0
	for i in STEP_COUNT:
		if not flow.has(i):
			missing += 1
	_expect(missing == 0, "迁移表覆盖 0..7 全部步骤", "缺 %d" % missing)

	# accept 必须是「动作 → next」的映射，且每个 next 都是合法步骤
	var bad_shape := 0
	var bad_next := 0
	for i: int in flow.keys():
		var accept: Variant = flow[i].get("accept", null)
		if not (accept is Dictionary):
			bad_shape += 1
			continue
		for a: Variant in (accept as Dictionary).keys():
			var nxt: int = int((accept as Dictionary)[a])
			if nxt < 0 or nxt >= STEP_COUNT:
				bad_next += 1
	_expect(bad_shape == 0, "每行的 accept 都是「动作 → next」映射", "%d 行不是" % bad_shape)
	_expect(bad_next == 0, "所有 next 都是合法步骤", "%d 处越界" % bad_next)

	var verify_accept: Dictionary = flow[4].get("accept", {})
	_expect(verify_accept.size() == 2, "VERIFY_ID 有两个出口", str(verify_accept.size()))
	_expect(int(verify_accept.get(&"paper_down", -1)) == 5,
		"放下清单 → 取药（5）", str(verify_accept.get(&"paper_down", -1)))
	_expect(int(verify_accept.get(&"intercept", -1)) == 0,
		"拦截 → 待机（0）", str(verify_accept.get(&"intercept", -1)))

	_expect(conc.size() == 1 and conc.has(7), "并发只声明在第 8 步", str(conc.keys()))
	var c7: Array = conc.get(7, [])
	_expect(c7.size() == 1 and int(c7[0]) == 6, "第 8 步的并发格是第 7 步", str(c7))
	var notify_accept: Dictionary = flow[6].get("accept", {})
	_expect(notify_accept.is_empty(), "NOTIFY 没有独立出口", str(notify_accept.size()))


# ------------------------------------------------------------------ 正常走通

func _check_walk() -> void:
	print("\n[闭合] 8 步走完回到待机")
	_reset_round()
	_visited.clear()

	_step_expect(&"call", 1, "待机 → 叫号")
	_step_expect(&"patient_arrived", 2, "叫号 → 患者就位")

	# 第 3 步的出口是自动的（清单落窗台，M24 前用 0.5 s 停留代替）
	await _wait(0.75)
	_expect(_step() == 3, "患者就位自动 → 取清单", _step_name())

	_step_expect(&"receive_rx", 4, "取清单 → 核对姓名")
	_step_expect(&"paper_down", 5, "核对完成 → 取药")
	# M27：`checkout` 不再「按下即迁移」—— 它演三段动画（飞行 / 扫描 / 打包），
	# 由 `pack_done` 收尾。这里等它落地，判据仍然是「落到交付而不是第 7 步」
	_expect(bool(_director.call("request", &"checkout")), "扫描出库被接受")
	await _wait_until_step(7, 3.0)
	_expect(_step() == 7, "扫描出库（三段动画后）→ 交付（不是第 7 步）", _step_name())

	# 交付走延迟迁移（loop_delay 已压到 0.05）
	var ok := bool(_director.call("request", &"deliver"))
	_expect(ok, "交付被接受")
	_expect(bool(_director.call("is_pending")), "交付后进入循环间隔")
	await _wait(0.2)
	_expect(_step() == 0, "间隔结束回到待机", _step_name())

	var missing: Array[String] = []
	for i in STEP_COUNT:
		if not _visited.has(i):
			missing.append(str(i + 1))
	_expect(missing.is_empty(), "8 步都到达过（含并发格）", "缺 %s" % ", ".join(missing))


# ------------------------------------------------------------------ 分支

func _check_branch() -> void:
	print("\n[分支] 核对姓名的两个出口")
	_reset_round()
	_visited.clear()
	_branches.clear()

	# 相符：intercept 不该出现
	await _to_verify(false)
	var allowed: Array = _director.call("allowed_actions")
	_expect(not allowed.has(&"intercept"), "姓名相符时 intercept 不在可用集", str(allowed))
	_expect(allowed.has(&"paper_down"), "姓名相符时仍可放下清单", str(allowed))
	_expect(not bool(_director.call("request", &"intercept")),
		"相符时强行提交 intercept 被拒")
	_expect(_step() == 4, "被拒后仍停在核对姓名", _step_name())
	_expect(_blocked.size() > 0, "被拒时给出阻断提示", str(_blocked.size()))

	# 不符：intercept 可用，且拦下后不经过取药
	_reset_round()
	_visited.clear()
	_branches.clear()
	await _to_verify(true)
	allowed = _director.call("allowed_actions")
	_expect(allowed.has(&"intercept"), "姓名不符时 intercept 在可用集", str(allowed))
	_expect(bool(_director.call("request", &"intercept")), "拦截被接受")
	await _wait(0.2)
	_expect(_step() == 0, "拦截 → 回到待机", _step_name())
	_expect(not _visited.has(5), "拦截路径不经过取药", str(_visited.keys()))
	_expect(String(_director.call("branch_taken")) == "intercept",
		"分支状态记为 intercept", String(_director.call("branch_taken")))
	_expect(_branches.size() == 1 and _branches[0] == &"intercept",
		"step_branched 恰好发一次", str(_branches))


# ------------------------------------------------------------------ 并发

func _check_concurrent() -> void:
	print("\n[并发] 第 7、8 步同时可用")
	_reset_round()
	await _to_deliver()

	var conc: Array = _director.call("concurrent_steps")
	_expect(conc.size() == 1 and int(conc[0]) == 6, "交付步的并发格是告知用法", str(conc))

	var allowed: Array = _director.call("allowed_actions")
	_expect(allowed.has(&"deliver"), "交付可用", str(allowed))
	_expect(allowed.has(&"counsel"), "告知用法同时可用", str(allowed))
	_expect(String(_director.call("step_name", 6)) == "告知用法", "第 7 步名字正确",
		String(_director.call("step_name", 6)))

	# 取药步不该有并发格
	_reset_round()
	await _to_step(5)
	_expect((_director.call("concurrent_steps") as Array).is_empty(),
		"取药步没有并发格", str(_director.call("concurrent_steps")))


# ------------------------------------------------------------------ in_place

func _check_in_place() -> void:
	print("\n[原地] 放回柜台与告知用法不迁移")
	_reset_round()
	await _to_step(5)
	var allowed: Array = _director.call("allowed_actions")
	_expect(allowed.has(&"return_drug"), "取药步允许放回柜台", str(allowed))
	_expect(bool(_director.call("request", &"return_drug")), "放回柜台被接受")
	_expect(_step() == 5, "放回柜台不推进步骤", _step_name())

	_reset_round()
	await _to_deliver()
	_expect(bool(_director.call("request", &"counsel")), "告知用法被接受")
	_expect(_step() == 7, "告知用法不推进步骤", _step_name())
	var rec: RefCounted = _director.call("current_record")
	_expect(bool(rec.get("counseled")), "告知事实已记录")


# ------------------------------------------------------------------ 复位

func _check_reset() -> void:
	print("\n[复位] R 之后没有残留")
	_reset_round()
	await _to_verify(true)
	_expect(bool(_director.call("request", &"intercept")), "先走一次拦截分支")
	await _wait(0.2)

	_director.call("reset")
	await _wait(0.05)
	_expect(_step() == 0, "复位回到待机", _step_name())
	_expect(String(_director.call("branch_taken")) == "", "复位清空分支状态",
		String(_director.call("branch_taken")))
	_expect(not bool(_director.call("is_name_mismatch")), "复位清空姓名不符标记")
	var rec: RefCounted = _director.call("current_record")
	_expect(int(rec.get("picked")) == 0, "复位清空取药计数", str(rec.get("picked")))
	_expect(not bool(_director.call("is_review_open")), "复位关闭复盘页")


# ------------------------------------------------------------------ 钩子与信号

func _check_hooks() -> void:
	print("\n[钩子] 接单广播与勾满不推进")
	_reset_round()
	_rx_broadcasts = 0
	_screens.clear()
	await _to_step(3)
	_expect(_rx_broadcasts == 1, "进入取清单时广播处方", str(_rx_broadcasts))
	_expect(_screens.has(&"prescription"), "同时发出屏幕态 prescription", str(_screens))

	# 勾满三盒不再推进（第三轮的出口是扫描出库）
	_reset_round()
	await _to_step(5)
	var bus := root.get_node_or_null("EventBus")
	for i in 3:
		bus.emit_signal("checklist_toggled", i, true)
	await physics_frame
	_expect(_step() == 5, "三盒勾满仍停在取药（等扫描出库）", _step_name())
	var rec2: RefCounted = _director.call("current_record")
	_expect(int(rec2.get("picked")) == 3, "取药计数仍记到 3", str(rec2.get("picked")))


# -------------------------------------------------------------------- 工具

## 复位并清空探针
func _reset_round() -> void:
	_director.call("reset")
	_visited.clear()
	_branches.clear()
	_blocked.clear()


## 提交一个动作并断言落到期望步骤
func _step_expect(action: StringName, want: int, label: String) -> void:
	var ok := bool(_director.call("request", action))
	if not ok:
		_expect(false, label, "动作被拒：%s" % action)
		return
	_expect(_step() == want, label, _step_name())


## 走到核对姓名。mismatch = 本轮姓名是否不符
func _to_verify(mismatch: bool) -> void:
	# 顺序不能反：身份是在**进入 CALL** 时掷的，先设 debug 标记会被掷点覆盖。
	# 这是 M23 把 `_name_mismatch` 换成 `RoundIdentity.name_match` 之后的新约束。
	_director.call("request", &"call")
	_director.call("debug_set_name_mismatch", mismatch)
	_director.call("request", &"patient_arrived")
	await _wait(0.75)
	_director.call("request", &"receive_rx")
	_expect(_step() == 4, "已到核对姓名", _step_name())


## 走到某一步（按主干顺序推进；只用于 3 / 5 / 7）
func _to_step(step: int) -> void:
	_director.call("request", &"call")
	if step <= 1:
		return
	_director.call("request", &"patient_arrived")
	if step <= 2:
		return
	await _wait(0.75)
	if step <= 3:
		return
	_director.call("request", &"receive_rx")
	if step <= 4:
		return
	_director.call("request", &"paper_down")
	if step <= 5:
		return
	_director.call("request", &"checkout")
	# M27：等三段动画演完（否则后面按交付会被拒）
	await _wait_until_step(7, 3.0)


func _to_deliver() -> void:
	await _to_step(7)
	_expect(_step() == 7, "已到交付", _step_name())


func _step() -> int:
	return int(_director.get("current_step"))


func _step_name() -> String:
	return String(_director.call("step_name"))


func _wait(sec: float) -> void:
	await create_timer(sec).timeout


## 等步骤落到 target（M27 起 checkout 是异步的三段动画）
func _wait_until_step(target: int, timeout: float) -> void:
	var t0 := Time.get_ticks_msec()
	while _step() != target and Time.get_ticks_msec() - t0 < int(timeout * 1000.0):
		await process_frame


func _expect(ok: bool, label: String, detail: String = "") -> void:
	var suffix := "" if detail == "" else "（%s）" % detail
	if ok:
		print("  ✓ %s%s" % [label, suffix])
	else:
		_fail += 1
		print("  ✗ %s%s" % [label, suffix])
