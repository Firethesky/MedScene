extends SceneTree
## M33 集成验收：V3 十五条 + 六轮连续彩排
##
## 这个脚本回答的问题与 M21 不同：
##   M21  —— V2 十条里**与流程无关**的部分（360° 旋转、无走动、静态标识、时长预算），
##           外加三轮「告知 / 跳过」彩排。它是第二轮的口径。
##   M33  —— V3 十五条里**只有串起来才成立**的部分：六轮连续彩排，
##           覆盖三条错误分支（拦截 / 取错药 / 缺药）与两条正常分支，
##           每轮逐项核对复盘三色、显示器同步、跨轮无残留。
##
## 为什么不把 M21 改写成 V3 口径：
##   M21 的 62 项断言里有 40 多项是 V2 遗留证据（旋转、标识、时长），
##   改口径会让「第二轮通过过什么」失去可追溯性。两份脚本并存，
##   各自钉自己的需求版本 —— 代价是全量回归多约 60 s，可接受。
##
## 分工边界（不重复各模块已验的部件级断言）：
##   拦截的**一次点击**、形似药的**射线命中**、复盘的**六条规则求值**
##   分别由 verify_m26 / m25 / m32 钉住。这里只验「这些机制串起来之后
##   一轮能不能走完、复盘说的和实际发生的是不是一回事」。
##
## ⚠️ 同 verify_m5–m21：不写业务类的类型注解，用 Node + call()/get()。
##
## 用法：
##   godot --headless --path . --script res://dev/tools/verify_m33.gd

const DEV_SCENE := "res://dev/dev_m21.tscn"
const EXE_PATH := "res://build/windows/MedScene.exe"

## Director.Step（--script 模式下不引用枚举）
const STEP_IDLE := 0
const STEP_CALL := 1
const STEP_ARRIVE := 2
const STEP_TAKE_RX := 3
const STEP_VERIFY_ID := 4
const STEP_PICK := 5
const STEP_NOTIFY := 6
const STEP_DELIVER := 7

## ReviewRule.Verdict
const GREEN := 0
const YELLOW := 1
const RED := 2

## 时序常量（与 Director / Station 一致，verify_m8/m11/m26/m27 各有一条断言盯着）
const SLIDE_IN := 1.8
const LOOP_DELAY := 3.0
const REVIEW_DELAY := 0.4
const INTERCEPT_DELAY := 1.8
const DELIVER_TIME := 0.70
const PACK_TOTAL := 1.10
const RX_FLY := 0.5

## 六项复盘条目的固定顺序（与 review_rules.tres 的 rules 数组一致）
const ROW_IDS: Array[String] = [
	"identity_match", "id_checked", "drug_name_checked",
	"wrong_drug", "missing_drug", "counsel",
]

var _fail := 0
var _scene: Node3D
var _hud: Node
var _counsel: Node
var _review: Node
var _station: Node
var _rig: Node
var _audio: Node
var _bus: Node
var _director: Node
var _paper: Node
var _monitor: Node
var _stage: Node
var _router: Node

var _started := false


func _initialize() -> void:
	var packed: PackedScene = load(DEV_SCENE)
	if packed == null:
		push_error("[M33] 无法加载 %s" % DEV_SCENE)
		_fail += 1
		quit(1)
		return
	_scene = packed.instantiate() as Node3D
	root.add_child(_scene)
	_hud = _scene.get_node_or_null("Main/HUD")
	_station = _scene.get_node_or_null("Main/Station")
	_rig = _scene.get_node_or_null("Main/CameraRig")
	_audio = root.get_node_or_null("AudioCue")
	_bus = root.get_node_or_null("EventBus")
	_director = root.get_node_or_null("Director")
	_router = root.get_node_or_null("InputRouter")
	if _hud == null or _station == null or _rig == null or _audio == null \
			or _bus == null or _director == null or _router == null:
		push_error("[M33] 关键节点缺失")
		_fail += 1
		quit(1)
		return
	_paper = _station.get_node_or_null("RxPaper")
	_stage = _scene.find_child("PatientStage", true, false)

func _process(_delta: float) -> bool:
	if _started:
		return false
	_started = true
	_run()
	return false


func _run() -> void:
	await physics_frame
	await process_frame
	_counsel = _hud.call("get_counsel")
	_review = _hud.call("get_review")
	_monitor = _find_monitor()
	# 纸由 Station 在 `_ready()` 里建，`_initialize()` 那一刻还不存在 ——
	# 这里必须等过一帧再取（第一版取到 null，`state_name()` 恒为 "?"）
	_paper = _station.get_node_or_null("RxPaper")

	print("=== M33 集成验收（V3 十五条 + 六轮彩排）===")
	await _check_preconditions()

	print()
	print("=== 六轮连续彩排（正常 ×2 / 拦截 / 取错药 / 缺药 / 收尾）===")
	await _check_six_rounds()

	_check_after_rounds()
	_check_package()

	print()
	print("=== 结论：%s（失败 %d 项）===" % ["通过" if _fail == 0 else "未通过", _fail])
	quit(0 if _fail == 0 else 1)


func _find_monitor() -> Node:
	# 显示器与叫号面板都是 SubViewport。判别用 `state_for_step()`：
	# 它是显示器专有（叫号面板只有 `state_id()`）—— M28 落地时踩过一次
	# 「按 state_id 找，先命中叫号面板」的坑
	for n in _scene.find_children("*", "SubViewport", true, false):
		if n.has_method("state_for_step"):
			return n
	return null


# ---------------------------------------------------------------- 前置条件

## 十五条里那些「静态事实」的抽样。它们不随流程变化，所以放在彩排前一次验完，
## 不占彩排的时间预算（六轮已经接近 120 s 的脚本超时线）。
func _check_preconditions() -> void:
	print("[前置] 流程表 / 显示器 / 模型表")

	# ① 8 步 + 第 7 步是并发格：7/8 同时亮的结构来源
	var names: Dictionary = _director.get("STEP_NAMES")
	_expect(names.size() == 8, "步骤表 8 项", str(names.size()))
	var conc: Array = _director.call("concurrent_steps")
	_expect(conc.is_empty(), "待机时没有并发格", str(conc))
	_director.call("jump_to", STEP_DELIVER, "verify_m33")
	await process_frame
	var conc2: Array = _director.call("concurrent_steps")
	_expect(conc2.has(STEP_NOTIFY), "第 8 步为 current 时第 7 步是并发格", str(conc2))
	_director.call("reset")
	await process_frame

	# ⑩ 显示器 8 态表：每个步骤都有专属 id，且 8 个 id 互不相同
	_expect(_monitor != null, "存在显示器 SubViewport")
	if _monitor != null:
		var ids: Array = _monitor.call("state_ids")
		_expect(ids.size() == 8, "显示器状态表 8 行", str(ids.size()))
		var uniq: Dictionary = {}
		for i in ids:
			uniq[String(i)] = true
		_expect(uniq.size() == 8, "8 个状态 id 互不相同", str(uniq.size()))

	# ⑬ 患者模型表：第 0 条必须是老年（下标与 NamePool.model_bands 对齐）
	var models: Resource = load("res://resources/data/patient_models.tres")
	_expect(models != null, "患者模型表可加载")
	if models != null:
		var list: Array = models.get("models")
		_expect(list.size() == 7, "7 个患者模型", str(list.size()))
		if list.size() > 0:
			# 元素是 Resource（PatientModel），不是 Dictionary —— 先取成 Variant 再读字段
			var first: Variant = list[0]
			var fid := String(first.get("id"))
			_expect(fid.contains("elder"),
				"第 0 条是老年模型（与年龄带下标对齐）", fid)

	# ④ R 键复位：复位清空身份，下一次叫号重新掷
	_director.call("reset")
	await process_frame
	_expect(_director.get("identity") == null, "复位后身份清空（下一轮重新掷）")
	_director.call("set_rng_seed", 20261022)
	_director.call("request", &"call")
	await process_frame
	_expect(_director.get("identity") != null, "叫号时掷出身份")
	_director.call("reset")
	await process_frame


# ---------------------------------------------------------------- 六轮彩排

## 六轮的计划。`rows` 是本轮复盘**逐项**的期望三色，顺序见 `ROW_IDS`。
##
## 为什么用「逐项向量」而不是「红黄绿各几条」：
## 计数相同不等于结论相同 —— 「第 1 项红、第 4 项绿」和「第 1 项绿、第 4 项红」
## 的红绿总数一样，但一个是「该拦截没拦截」，另一个是「交付时手里有错药」。
## 计数只能证伪，逐项才能证明。
func _plans() -> Array[Dictionary]:
	return [
		# 1 正常 · 告知：举起纸核对 → 三盒都看过 → 取全 → 告知 → 交付
		{"tag": "正常·告知", "mismatch": false, "lift": true, "names": 3,
			"take": 3, "wrong": 0, "return_wrong": false, "counsel": true,
			"rows": [GREEN, GREEN, GREEN, GREEN, GREEN, GREEN]},
		# 2 正常 · 跳过告知：唯一差别是第 6 项黄
		{"tag": "正常·跳过告知", "mismatch": false, "lift": true, "names": 3,
			"take": 3, "wrong": 0, "return_wrong": false, "counsel": false,
			"rows": [GREEN, GREEN, GREEN, GREEN, GREEN, YELLOW]},
		# 3 拦截：举着纸发现不符 → 一次拦截。只列 2 项（需求 §3.2 / §5.2）
		{"tag": "拦截", "mismatch": true, "lift": true, "names": 0,
			"take": 0, "wrong": 0, "return_wrong": false, "counsel": false,
			"rows": [GREEN, GREEN]},
		# 4 取错药 · 不放回：交付时手里有错药 → 第 4 项红
		{"tag": "取错药", "mismatch": false, "lift": true, "names": 3,
			"take": 3, "wrong": 1, "return_wrong": false, "counsel": true,
			"rows": [GREEN, GREEN, GREEN, RED, GREEN, GREEN]},
		# 5 缺药：只取两盒，只核对这两盒 → 第 3 项黄、第 5 项红
		{"tag": "缺药", "mismatch": false, "lift": true, "names": 2,
			"take": 2, "wrong": 0, "return_wrong": false, "counsel": true,
			"rows": [GREEN, GREEN, YELLOW, GREEN, RED, GREEN]},
		# 6 收尾 · 正常：验证前三轮的错误没有跨轮残留
		{"tag": "收尾·正常", "mismatch": false, "lift": true, "names": 3,
			"take": 3, "wrong": 0, "return_wrong": false, "counsel": true,
			"rows": [GREEN, GREEN, GREEN, GREEN, GREEN, GREEN]},
	]


func _check_six_rounds() -> void:
	var snaps: Array[Dictionary] = []
	var plans := _plans()

	for r in plans.size():
		var snap := await _one_round(plans[r])
		snaps.append(snap)
		var p := plans[r]
		var tag := String(p["tag"])
		print("  — 第 %d 轮 %s：%s → 复盘 %d 行（红 %d / 黄 %d / 绿 %d）" % [
			r + 1, tag, "拦截" if bool(p["mismatch"]) else "正常",
			int(snap["rows"]), int(snap["red"]), int(snap["yellow"]),
			int(snap["green"])])

		_expect(bool(snap["called"]), "第 %d 轮（%s）叫号被接受" % [r + 1, tag])
		_expect(bool(snap["arrived"]), "第 %d 轮（%s）患者到场" % [r + 1, tag])
		_expect(bool(snap["review_visible"]), "第 %d 轮（%s）复盘已弹出" % [r + 1, tag])
		_expect(int(snap["step"]) == STEP_IDLE, "第 %d 轮（%s）已回待机" % [r + 1, tag],
			str(int(snap["step"])))
		_expect(not bool(snap["patient"]), "第 %d 轮（%s）患者已离场" % [r + 1, tag])

		if bool(p["mismatch"]):
			_expect(bool(snap["intercept_round"]), "第 %d 轮识别为拦截轮" % (r + 1))
			_expect(int(snap["rows"]) == 2, "第 %d 轮只列 2 项（未发生的检查项不列）" % (r + 1),
				str(int(snap["rows"])))
			_expect(String(snap["headline"]).contains("身份"),
				"第 %d 轮标题说明提前结束的原因" % (r + 1), String(snap["headline"]))
		else:
			_expect(not bool(snap["intercept_round"]), "第 %d 轮不是拦截轮" % (r + 1))
			_expect(int(snap["rows"]) == 6, "第 %d 轮六项逐条列全" % (r + 1),
				str(int(snap["rows"])))

		# 逐项三色：这是本脚本最核心的断言
		_assert_rows(r + 1, tag, snap, p["rows"] as Array)

		# 三色合计 = 行数（不存在「没上色的条目」）
		_expect(int(snap["red"]) + int(snap["yellow"]) + int(snap["green"]) \
			== int(snap["rows"]), "第 %d 轮三色合计 = 行数" % (r + 1),
			"%d+%d+%d vs %d" % [int(snap["red"]), int(snap["yellow"]),
				int(snap["green"]), int(snap["rows"])])

		# 状态清理：药盒归位、清单清空、纸收起
		_expect(int(snap["boxes"]) == 3 and int(snap["decoys"]) == 6,
			"第 %d 轮药盒与形似药已复位" % (r + 1),
			"%d / %d" % [int(snap["boxes"]), int(snap["decoys"])])
		_expect(int(snap["checked"]) == 0, "第 %d 轮清单已清空" % (r + 1),
			str(int(snap["checked"])))
		_expect(String(snap["paper"]) == "collapsed" or String(snap["paper"]) == "sill",
			"第 %d 轮纸质清单已收起" % (r + 1), String(snap["paper"]))

		# 显示器：每一步都同步（第 1 轮采样最全，其余轮抽样）
		if r == 0:
			var miss: Array[String] = []
			for item: Dictionary in snap["monitor"]:
				var step := int(item["step"])
				var got := String(item["id"])
				var want := String((_monitor.call("state_for_step", step) as Dictionary).get("id", ""))
				if got != want:
					miss.append("%d:%s≠%s" % [step, got, want])
			_expect(miss.is_empty(), "显示器逐步骤同步（采集 %d 个时点）" % (snap["monitor"] as Array).size(),
				", ".join(miss))

		# 患者模型与身份一致（需求 §7.3：模型与姓名独立掷出，但必须来自同一身份）

		# 关页进入下一轮。先等过 MIN_REVIEW_MS（300 ms 防抖）——
		# 复盘刚弹出就按 F 会被拒，那不是 bug，是「连按两下别把刚开的页关掉」
		await _wait(0.35)
		var closed: bool = bool(_director.call("request", &"dismiss_review"))
		_expect(closed, "第 %d 轮复盘可关闭" % (r + 1))
		await process_frame

	# 跨轮一致性：结构字段必须与第 1 轮完全相同
	var keys := ["step", "phase_after", "boxes", "decoys", "checked", "patient",
		"paper", "bag"]
	var drift: Array[String] = []
	for k in keys:
		var v0 := str(snaps[0][k])
		for i in range(1, snaps.size()):
			if str(snaps[i][k]) != v0:
				drift.append("%s: %s≠%s" % [k, v0, str(snaps[i][k])])
	_expect(drift.is_empty(), "六轮结构快照一致（错误分支无跨轮残留）", ", ".join(drift))

	# 音效：六轮里每条 cue 的累计次数必须能被解释（不静默丢音、不重复播）
	var total_calls := 0
	for s in snaps:
		total_calls += int((s["audio"] as Dictionary)["call"])
	_expect(total_calls == 6, "六轮共播 6 次叫号音", str(total_calls))


## 逐项比对。拦截轮只比前两项（面板只列这两项）。
func _assert_rows(round_no: int, tag: String, snap: Dictionary, want: Array) -> void:
	var got: Array = snap["verdicts"]
	if got.size() != want.size():
		_expect(false, "第 %d 轮（%s）条目数" % [round_no, tag],
			"实测 %d / 期望 %d" % [got.size(), want.size()])
		return
	var bad: Array[String] = []
	for i in want.size():
		if int(got[i]) != int(want[i]):
			bad.append("%s: %s≠%s" % [ROW_IDS[i], _vname(int(got[i])),
				_vname(int(want[i]))])
	_expect(bad.is_empty(), "第 %d 轮（%s）六项三色逐项正确" % [round_no, tag],
		", ".join(bad))


func _vname(v: int) -> String:
	match v:
		RED: return "红"
		YELLOW: return "黄"
		_: return "绿"


# ---------------------------------------------------------------- 单轮

## 一轮的完整链路。**唯一的替身是「射线对准」**：
## 取药与核对药名直接调物件方法，理由与 M21 相同（M10 / M25 已用真实射线验过），
## 这里要验的是「串起来之后整轮稳不稳」，重复验射线只会让彩排慢一倍。
func _one_round(p: Dictionary) -> Dictionary:
	var tag := String(p["tag"])
	var mismatch := bool(p["mismatch"])

	_director.call("reset")
	await process_frame
	await process_frame
	_audio.call("reset_counts")
	var monitor: Array[Dictionary] = []

	# ---- 1 叫号 → 患者滑入（真实自动推进，兜底手动，不让脚本挂死）
	var called := bool(_director.call("request", &"call"))
	# 顺序不能反：身份在进入 CALL 时掷，先设标记会被掷点覆盖（verify_m26 §_to_verify）。
	# **相符轮也要显式设**：掷点是随机的，不设就可能撞上不符，
	# 于是「跳过告知」轮里混进一条身份红条 —— 断言报错的位置离真因很远
	_director.call("debug_set_name_mismatch", mismatch)
	var arrived := await _wait_until(
		func() -> bool: return int(_director.get("current_step")) == STEP_ARRIVE,
		SLIDE_IN + 1.2)
	if not arrived:
		_director.call("request", &"patient_arrived")
		await _wait(0.3)
		arrived = int(_director.get("current_step")) == STEP_ARRIVE
	await _peek(monitor)

	# 模型与身份一致：`PatientStage._pick_model_index()` 只认 `Director.identity`，
	# 这条断言验的是「实际挂上场的演员用的是同一个下标」（结构保证的落地检查）
	var ident: Variant = _director.get("identity")
	if ident != null and _stage != null:
		var actor: Variant = _stage.call("get_current_actor")
		if actor != null:
			_expect(int(actor.get("model_index")) == int(ident.get("model_index")),
				"第 %s 轮患者模型与身份一致" % tag,
				"%d vs %d" % [int(actor.get("model_index")), int(ident.get("model_index"))])

	# 清单落窗台后自动推进到 TAKE_RX（RX_PLACE_DELAY 0.5 s）。
	# **必须等它真的到 TAKE_RX 再提交 receive_rx** —— 停在 ARRIVE 时这个动作不在迁移表里，
	# 会被直接拒掉，后面每一步都跟着失败（第一版就是这么错的）
	var at_take := await _wait_until(
		func() -> bool: return int(_director.get("current_step")) == STEP_TAKE_RX, 2.5)
	if not at_take:
		_director.call("request", &"rx_placed")
		await _wait(0.2)
	await _peek(monitor)

	# ---- 2 取清单 → 举起 → （正常）放下 / （不符）拦截
	var got_rx := bool(_director.call("request", &"receive_rx"))
	_expect(got_rx, "第 %s 轮取清单被接受" % tag)
	await _wait(RX_FLY + 0.2)
	await _peek(monitor)

	var lifted := false
	if bool(p["lift"]) and _paper != null:
		_paper.call("lift")
		await _wait(0.35)
		lifted = bool(_paper.call("is_lifted"))
	_expect(lifted == bool(p["lift"]), "第 %s 轮清单%s" % [
		tag, "已举起" if bool(p["lift"]) else "未举起"])

	if mismatch:
		# 一次动作完成拦截（需求 §11-3）。点物件的那一路由 verify_m26 钉住
		var ok_int := bool(_director.call("request", &"intercept"))
		_expect(ok_int, "第 %s 轮拦截被接受（一次动作）" % tag)
		# 拦截 → 待机 → 复盘：间隔是 INTERCEPT_DELAY，不是 LOOP_DELAY
		await _wait_until(func() -> bool: return bool(_director.call("is_review_open")),
			INTERCEPT_DELAY + REVIEW_DELAY + 1.5)
		await _peek(monitor)
		return _snapshot(tag, called, arrived, monitor)

	# 放下清单 = 提交 paper_down = 第 5 步出口
	if lifted:
		_paper.call("lower_and_submit")
	else:
		_director.call("request", &"paper_down")
	await _wait(0.6)
	await _peek(monitor)

	# ---- 3 核对药名（对准即算）与取药
	var boxes: Array = _station.call("drug_boxes")
	var names := mini(int(p["names"]), boxes.size())
	for i in names:
		if is_instance_valid(boxes[i]):
			(boxes[i] as Node).call("set_highlight", true)
			await process_frame
			(boxes[i] as Node).call("set_highlight", false)

	# 取错药：先取一盒形似药（不推进步骤、不阻断流程）
	if int(p["wrong"]) > 0:
		var d: Node = _station.call("decoy_for", 0)
		if d != null:
			var ok_wrong := bool(d.call("execute"))
			_expect(ok_wrong, "第 %s 轮形似药可被取走" % tag)
			await _wait(0.35)
			if bool(p["return_wrong"]):
				d.call("execute")
				await _wait(0.45)

	var take := mini(int(p["take"]), boxes.size())
	for i in take:
		if is_instance_valid(boxes[i]):
			(boxes[i] as Node).call("execute")
			await process_frame
	await _wait(0.25)
	await _peek(monitor)

	# ---- 4 扫描打包（三段动画，出口是 pack_done）
	_director.call("request", &"checkout")
	await _wait_until(func() -> bool: return int(_director.get("current_step")) == STEP_DELIVER,
		PACK_TOTAL + 2.5)
	await _peek(monitor)

	# ---- 5 交付步：可选告知
	if bool(p["counsel"]):
		_director.call("request", &"counsel")
		await _wait(0.7)
		_counsel.call("close")
		await process_frame

	# ---- 6 交付 → loop_delay → 待机 → 复盘
	_director.call("request", &"deliver")
	await _wait_until(func() -> bool: return bool(_director.call("is_review_open")),
		DELIVER_TIME + LOOP_DELAY + REVIEW_DELAY + 1.5)
	await _peek(monitor)

	return _snapshot(tag, called, arrived, monitor)


## 采一次显示器状态：**步号取当前实际步，不取调用方猜的步**。
##
## 第一版把步号写成参数，结果 `_peek(STEP_CALL)` 在患者已经到位之后才执行，
## 记成「步 1 的显示器是 arrived」—— 断言报的是「不同步」，其实是采样点标错。
## 现在同一步被采两次时以后者为准（后一次更接近稳定态）。
func _peek(acc: Array[Dictionary]) -> void:
	if _monitor == null:
		return
	# 让 step_changed 的订阅者（显示器也在其中）先跑完这一帧
	await process_frame
	var step := int(_director.get("current_step"))
	var id := String(_monitor.call("state_id"))
	for item: Dictionary in acc:
		if int(item["step"]) == step:
			item["id"] = id
			return
	acc.append({"step": step, "id": id})


func _snapshot(tag: String, called: bool, arrived: bool, monitor: Array[Dictionary]) -> Dictionary:
	var verdicts: Array[int] = []
	var rows := int(_review.call("row_count"))
	var intercept_round := bool(_review.call("is_intercept_round"))
	var n := 2 if intercept_round else ROW_IDS.size()
	for i in n:
		verdicts.append(int(_review.call("verdict_of", ROW_IDS[i])))

	var patient_alive := false
	if _stage != null and _stage.has_method("get_current_actor"):
		patient_alive = _stage.call("get_current_actor") != null

	var bag: Node = _station.call("bag")

	return {
		"tag": tag,
		"called": called,
		"arrived": arrived,
		"step": int(_director.get("current_step")),
		"phase_after": int(_director.get("phase")),
		"boxes": (_station.call("drug_boxes") as Array).size(),
		"decoys": (_station.call("decoys") as Array).size(),
		"checked": int(_hud.call("get_checklist").call("checked_count")),
		"patient": patient_alive,
		"paper": String(_paper.call("state_name")) if _paper != null else "?",
		"bag": bag != null and is_instance_valid(bag),
		"rows": rows,
		"red": int(_review.call("red_count")),
		"yellow": int(_review.call("yellow_count")),
		"green": int(_review.call("green_count")),
		"review_visible": bool(_review.get("visible")),
		"intercept_round": intercept_round,
		"headline": String(_review.call("headline_text")),
		"verdicts": verdicts,
		"monitor": monitor,
		"audio": {
			"call": int(_audio.call("play_count", &"call")),
			"beep": int(_audio.call("play_count", &"beep")),
			"place": int(_audio.call("play_count", &"place")),
			"deliver": int(_audio.call("play_count", &"deliver")),
			"pack": int(_audio.call("play_count", &"pack")),
			"intercept": int(_audio.call("play_count", &"intercept")),
		},
	}


# ---------------------------------------------------------------- 收口检查

## 六轮跑完后的全局状态。这里查的是「跨轮泄漏」——
## 单轮内看起来都对，但某一轮的东西留到了下一轮，只有跑完再看才看得出来。
func _check_after_rounds() -> void:
	print()
	print("[收口] 六轮之后的全局状态")
	_expect(int(_director.get("current_step")) == STEP_IDLE, "停在待机步",
		str(int(_director.get("current_step"))))
	_expect(not bool(_director.call("is_review_open")), "没有残留的复盘页")
	_expect(not bool(_router.call("is_ui_locked")), "输入锁已全部释放（UI 锁无泄漏）",
		str(bool(_router.call("is_ui_locked"))))
	_expect(_director.get("identity") == null, "身份已随复位清空")
	_expect((_station.call("drug_boxes") as Array).size() == 3, "药柜三盒就位")
	_expect((_station.call("decoys") as Array).size() == 6, "六盒形似药就位")

	# 纸必须回到收起态 —— 它是唯一一个「有状态且跨轮保留」的物件
	if _paper != null:
		_expect(String(_paper.call("state_name")) == "collapsed"
			or String(_paper.call("state_name")) == "sill",
			"纸质清单回到收起态", String(_paper.call("state_name")))

	# 音效计数在最后一轮内应各响一次（reset_counts 每轮清零）
	_expect(int(_audio.call("play_count", &"deliver")) == 1, "最后一轮交付音一次",
		str(int(_audio.call("play_count", &"deliver"))))
	_expect(int(_audio.call("play_count", &"intercept")) == 0,
		"正常轮不播劝离音（同一条 cue 不跨轮残留）",
		str(int(_audio.call("play_count", &"intercept"))))


func _check_package() -> void:
	print()
	print("[交付] exe 与资源完整性")
	var f := FileAccess.open(EXE_PATH, FileAccess.READ)
	if f == null:
		_expect(false, "存在 %s（先跑 --export-release）" % EXE_PATH)
		return
	var size_mb := float(f.get_length()) / 1048576.0
	f.close()
	_expect(size_mb > 50.0, "单文件 exe 已生成", "%.1f MB" % size_mb)

	# 新鲜度：exe 必须晚于所有源码与场景。verify_m12 只比 main.tscn，
	# 第三轮新增的 .gd（round_record / review_rule / monitor_screen…）它看不到
	var exe_msec := FileAccess.get_modified_time(EXE_PATH)
	var newest := 0
	var newest_path := ""
	for dir in ["res://scripts", "res://ui", "res://resources", "res://scenes"]:
		var stale := _newest_mtime(dir)
		if stale["msec"] > newest:
			newest = int(stale["msec"])
			newest_path = String(stale["path"])
	_expect(newest <= exe_msec, "exe 晚于全部源码（不是旧包）",
		"最新 %s @ %d / exe @ %d" % [newest_path.get_file(), newest, exe_msec])

	var must: Array[String] = [
		"resources/data/review_rules.tres",
		"resources/data/patient_models.tres",
		"resources/data/name_pool.tres",
		"scripts/autoload/round_record.gd",
		"ui/monitor_screen.gd",
		"ui/review_panel.gd",
		"audio/sfx/paper_lift.wav",
		"audio/sfx/step.wav",
		"audio/sfx/pack.wav",
	]
	var lost: Array[String] = []
	for p in must:
		if not _exe_has(p):
			lost.append(p)
	_expect(lost.is_empty(), "第三轮新增资源全部在包里", "缺 " + str(lost))

	var leak: Array[String] = []
	for p in ["dev/dev_m21.tscn", "dev/tools/verify_m33.gd"]:
		if _exe_has(p):
			leak.append(p)
	_expect(leak.is_empty(), "验收场景与脚本未混入交付包", str(leak))


## 递归找目录里最新的修改时间。返回 {msec, path}
func _newest_mtime(dir: String) -> Dictionary:
	var best := {"msec": 0, "path": ""}
	var d := DirAccess.open(dir)
	if d == null:
		return best
	d.list_dir_begin()
	var name := d.get_next()
	while name != "":
		if name.begins_with("."):
			name = d.get_next()
			continue
		var full := dir.path_join(name)
		if d.current_is_dir():
			var sub := _newest_mtime(full)
			if int(sub["msec"]) > int(best["msec"]):
				best = sub
		elif name.ends_with(".gd") or name.ends_with(".tscn") or name.ends_with(".tres"):
			var t := FileAccess.get_modified_time(full)
			if t > int(best["msec"]):
				best = {"msec": t, "path": full}
		name = d.get_next()
	d.list_dir_end()
	return best


func _exe_has(needle: String) -> bool:
	var f := FileAccess.open(EXE_PATH, FileAccess.READ)
	if f == null:
		return false
	var n := needle.to_utf8_buffer()
	var chunk := 2 * 1024 * 1024
	var carry := PackedByteArray()
	while true:
		var buf := f.get_buffer(chunk)
		if buf.is_empty():
			break
		var hay := carry + buf
		if _index_of(hay, n) >= 0:
			f.close()
			return true
		var keep := maxi(n.size() - 1, 0)
		carry = hay.slice(maxi(hay.size() - keep, 0))
	f.close()
	return false


## PackedByteArray.find() 只接受单字节，找子串要自己来。
## 逐字节比较，命中首字节才展开 —— 2 MB 分块下实测占 exe 扫描的绝大部分时间，
## 但比把 110 MB 整个读进内存再比要省得多。
func _index_of(hay: PackedByteArray, needle: PackedByteArray) -> int:
	var n := needle.size()
	if n == 0 or hay.size() < n:
		return -1
	var i := hay.find(needle[0], 0)
	while i >= 0 and i + n <= hay.size():
		var ok := true
		for k in n:
			if hay[i + k] != needle[k]:
				ok = false
				break
		if ok:
			return i
		i = hay.find(needle[0], i + 1)
	return -1


# -------------------------------------------------------------------- helpers

func _wait(sec: float) -> void:
	await create_timer(sec).timeout


func _wait_until(cond: Callable, limit: float) -> bool:
	var t0 := Time.get_ticks_msec()
	while not bool(cond.call()):
		if Time.get_ticks_msec() - t0 > int(limit * 1000.0):
			return false
		await process_frame
	return true


func _expect(ok: bool, label: String, detail: String = "") -> void:
	var suffix := "" if detail == "" else "（%s）" % detail
	if ok:
		print("  ✓ %s%s" % [label, suffix])
	else:
		_fail += 1
		print("  ✗ %s%s" % [label, suffix])
