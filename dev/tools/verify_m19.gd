extends SceneTree
## M19 验收检查：科普 UI（交代面板 + 复盘页）
##
## 验收项（DESIGN_V2 §M19）：
##   ① 交代面板条数与数据一致、按药分组
##   ② 打开持 UI 锁、环顾被禁、关闭恢复
##   ③ 复盘页漏项 + 2 条灰色 + 合规时显示「本轮全部合规」
##   ④ 灰色条目不进入失误计数
##   ⑤ 复盘页静置 5 s 不自动关闭
##   ⑥ 文案与 CONTENT.md 的交代点逐条一致
##
## 另加三条落地时补的：
##   ⑦ 停留门控（DESIGN_V2 §5.1-A3 的「打开即算 + 停留 1.5 s」落在面板里）
##   ⑧ 面板互斥（复盘开页时交代面板必须已关）
##   ⑨ 复盘页关闭后 F 不被 Interactor 吃掉（FLOW.md §11.4 第三道闸的落地形态）
##
## ⚠️ 同 verify_m5–m18：不写业务类的类型注解，用 Node + call()/get()。
##    --script 模式下脚本先于 autoload 注册编译，写 `Director.Phase` 会直接编译失败。
##
## 用法：
##   godot --headless --path . --script res://dev/tools/verify_m19.gd

## 实际场景：与 dev_m19 同一个（main.tscn 实例），
## 走正式链路 —— 面板挂在 HUD 上，替身验不出「装到哪儿了」
const DEV_SCENE := "res://dev/dev_m19.tscn"

const STEP_IDLE := 0
const STEP_DELIVER := 7

const PHASE_RUNNING := 0
const PHASE_REVIEW := 1

## Director 的两个时长常量。写死在这里是为了让断言能算等待时间；
## 它们变了这里也要改（verify_m14 有专门断言盯着这两个值）。
const LOOP_DELAY := 3.0
const REVIEW_DELAY := 0.4
const DWELL := 1.5

## 复盘页的文案红线（docs/CONTENT.md §4 的措辞口径）：
## 需求 §5.1 说「不判错、不惩罚」，这些词一旦出现就把复盘变成成绩单
const PUNISH_WORDS: Array[String] = ["得分", "扣分", "满分", "评级", "你漏了", "你忘了"]

var _fail := 0
var _scene: Node3D
var _hud: Node
var _counsel: Node
var _review: Node
var _router: Node
var _bus: Node
var _director: Node
var _rx: Variant

var _started := false


func _initialize() -> void:
	var packed: PackedScene = load(DEV_SCENE)
	if packed == null:
		push_error("[M19] 无法加载 %s" % DEV_SCENE)
		_fail += 1
		quit(1)
		return
	_scene = packed.instantiate() as Node3D
	root.add_child(_scene)
	_hud = _scene.get_node_or_null("Main/HUD")
	_router = root.get_node_or_null("InputRouter")
	_bus = root.get_node_or_null("EventBus")
	_director = root.get_node_or_null("Director")
	if _hud == null or _router == null or _director == null:
		push_error("[M19] 节点缺失：hud=%s router=%s director=%s" % [
			str(_hud), str(_router), str(_director)])
		_fail += 1
		quit(1)


func _process(_delta: float) -> bool:
	if _started:
		return false
	_started = true
	_run()
	return false


func _run() -> void:
	await physics_frame
	await process_frame
	# HUD 的 @onready 在 _ready 里赋值；_initialize 阶段取会拿到 null
	_counsel = _hud.call("get_counsel")
	_review = _hud.call("get_review")
	_rx = _director.get("prescription")

	print("=== M19 验收检查 ===")
	_check_wiring()
	await _check_counsel_render()
	await _check_counsel_lock()
	await _check_counsel_gate()
	await _check_review_missing()
	await _check_review_compliant()
	await _check_review_persistence()
	await _check_mutex()
	print("=== 结论：%s（失败 %d 项）===" % ["通过" if _fail == 0 else "未通过", _fail])
	quit(0 if _fail == 0 else 1)


# ------------------------------------------------------------------ 接线

func _check_wiring() -> void:
	print("[接线] 面板挂载与规则表")
	_expect(_counsel != null, "HUD 下存在 CounselPanel")
	_expect(_review != null, "HUD 下存在 ReviewPanel")
	if _counsel == null or _review == null:
		return
	_expect(not bool(_counsel.get("visible")), "交代面板初始不可见")
	_expect(not bool(_review.get("visible")), "复盘面板初始不可见")

	# 规则表由 Director 持有（与 DEFAULT_RX_PATH 同一处），面板不自己 load
	var ruleset: Variant = _director.get("review_rules")
	_expect(ruleset != null, "Director 持有复盘规则表")
	if ruleset == null:
		return
	_expect(bool(ruleset.call("is_valid")), "规则表有效")
	# M32：规则表从「1 可评估 + 2 灰」换成 6 条三色（需求 §5.1/§5.2）
	var ids: Array = ruleset.call("ids")
	_expect(ids.size() == 6, "6 条三色规则", str(ids.size()))
	_expect(ids.has("identity_match") and ids.has("id_checked")
		and ids.has("drug_name_checked") and ids.has("wrong_drug")
		and ids.has("missing_drug") and ids.has("counsel"), "六项 id 齐全", str(ids))

	_expect(_rx != null, "处方已加载")
	if _rx != null:
		var items: Array = _rx.call("to_counsel_items")
		_expect(items.size() == 3, "交代数据 3 组", str(items.size()))
		_expect(bool(_rx.call("counsels_complete")), "三味药交代齐全")


# ------------------------------------------------------------ 交代面板 · 渲染

func _check_counsel_render() -> void:
	print("[交代] 条数、分组、文案")
	_director.call("jump_to", STEP_DELIVER, "verify_m19")
	await physics_frame
	# 直接跳到交付步不会经过叫号，身份为空 —— 面板的患者行就只剩处方号。
	# 掷一次，让这条断言验的是「面板显示本轮身份」而不是「兜底文案」。
	_director.call("roll_identity")

	var ok: bool = _director.call("request", &"counsel")
	_expect(ok, "DELIVER 接受 counsel 动作")
	await process_frame
	_expect(bool(_counsel.get("visible")), "交代面板已打开")
	if not bool(_counsel.get("visible")):
		return

	_expect(int(_counsel.call("group_count")) == 3, "按药分为 3 组",
		str(_counsel.call("group_count")))
	_expect(int(_counsel.call("point_count")) == 6, "合计 6 条交代点",
		str(_counsel.call("point_count")))

	# 逐组比对：组顺序 = 处方药品顺序，组内 points 逐字一致
	var items: Array = _rx.call("to_counsel_items")
	for i in items.size():
		var item: Dictionary = items[i]
		var g: Dictionary = _counsel.call("group_at", i)
		_expect(String(g.get("name", "")) == String(item.get("name", "")),
			"第 %d 组药名与数据一致" % (i + 1), String(g.get("name", "")))
		_expect(String(g.get("spec", "")) == String(item.get("spec", "")),
			"第 %d 组规格与数据一致" % (i + 1), String(g.get("spec", "")))
		var gp: Array = g.get("points", [])
		var ep: Array = item.get("points", [])
		_expect(gp.size() == ep.size() and str(gp) == str(ep),
			"第 %d 组交代点逐条一致" % (i + 1), str(gp.size()))

	# 患者行要能回答「发给谁」（M23 起身份来自 RoundIdentity，不再是处方上的固定值）
	var ident: Variant = _director.get("identity")
	_expect(ident != null, "本轮身份已掷出")
	var patient: Label = _counsel.get_node_or_null("Center/Card/Body/Patient") as Label
	var want := String(ident.get("name")) if ident != null else ""
	_expect(patient != null and not want.is_empty() and patient.text.contains(want),
		"患者行含姓名", patient.text if patient != null else "null")

	# 文案红线之外的兜底：面板里不许出现剂量频次（CONTENT.md §6 最后一行）
	var texts := _collect_texts(_counsel)
	var dose := _find_words(texts, ["每日", "每次", "tid", "bid", "mg/kg"])
	_expect(dose.is_empty(), "交代文案不含剂量频次", ", ".join(dose) if not dose.is_empty() else "")

	# 编号可追溯：每条都能在 docs/CONTENT.md 里查到
	var md := FileAccess.get_file_as_string("res://docs/CONTENT.md")
	_expect(not md.is_empty(), "docs/CONTENT.md 可读")
	var missing: Array[String] = []
	for item in items:
		var code := String(item.get("code", ""))
		var pts: Array = item.get("points", [])
		for i in pts.size():
			var pid := "%s/P%d" % [code, i + 1]
			if not md.contains(pid):
				missing.append(pid)
	_expect(missing.is_empty(), "6 个交代编号均可在文档查到",
		", ".join(missing) if not missing.is_empty() else "")

	var bad := _find_words(texts, PUNISH_WORDS)
	_expect(bad.is_empty(), "交代面板无评分类措辞", ", ".join(bad) if not bad.is_empty() else "")

	# 反向对照：证明 `verify_m6` 的豁免不是空话 ——
	# 出处里确实有「【用法用量】」这类说明书栏目名，不排除这棵子树红线就会误报。
	# 这条断言和 verify_m6 的 REDLINE_EXEMPT 是一对，改任一边另一边会红。
	_expect(not _find_words(texts, ["用法用量"]).is_empty(),
		"出处含说明书栏目名（故需豁免红线）")


# ------------------------------------------------------ 交代面板 · UI 锁与门控

func _check_counsel_lock() -> void:
	print("[交代] UI 锁")
	_expect(bool(_router.call("is_ui_locked")), "打开时持有 UI 锁")
	# CURSOR = 0 / LOOK = 1。持锁时相机不该能转
	_expect(int(_router.get("mode")) == 0, "环顾被禁（光标模式）",
		str(_router.get("mode")))
	# 锁在计数上，不是布尔：与清单/药品信息嵌套也不会互解
	_expect(int(_router.get("_ui_locks")) >= 1, "锁计数 ≥ 1",
		str(_router.get("_ui_locks")))


func _check_counsel_gate() -> void:
	print("[交代] 停留门控与三路关闭")
	# 门控：刚打开就关，必须被挡住（挡住「按一下就走的演示事故」）
	var early: bool = _counsel.call("close")
	_expect(not early, "1.5 s 内关不掉")
	_expect(bool(_counsel.get("visible")), "被挡住时面板仍开着")

	await _wait(DWELL + 0.2)
	var late: bool = _counsel.call("close")
	_expect(late, "停留够 1.5 s 后可关闭")
	_expect(not bool(_counsel.get("visible")), "关闭后不可见")
	_expect(not bool(_router.call("is_ui_locked")), "关闭后释放 UI 锁")

	# 第二路：F 键。走面板的 _unhandled_input —— 等价于事件已到达面板之后
	_director.call("request", &"counsel")
	await process_frame
	_expect(bool(_counsel.get("visible")), "重复告知会再次打开面板")
	await _wait(DWELL + 0.2)
	var f_ev := InputEventAction.new()
	f_ev.action = &"interact"
	f_ev.pressed = true
	_counsel.call("_unhandled_input", f_ev)
	await process_frame
	_expect(not bool(_counsel.get("visible")), "F 键可关闭")
	_expect(not bool(_router.call("is_ui_locked")), "F 关闭后锁已释放")

	# 第三路：ESC。应急语义 —— 不受停留门控约束
	_director.call("request", &"counsel")
	await process_frame
	var esc := InputEventKey.new()
	esc.keycode = KEY_ESCAPE
	esc.pressed = true
	_counsel.call("_unhandled_input", esc)
	await process_frame
	_expect(not bool(_counsel.get("visible")), "ESC 立即关闭（应急，跳过门控）")
	_expect(not bool(_router.call("is_ui_locked")), "ESC 关闭后锁已释放")


# ------------------------------------------------------------ 复盘页 · 漏项

func _check_review_missing() -> void:
	print("[复盘] 跳过告知 → 漏项 + 灰色")
	# 此刻仍停在 DELIVER（告知是 in_place，不迁移），且本轮 counseled = true。
	# 先复位，重新走一轮「不告知」。
	_director.call("reset")
	await process_frame
	_expect(int(_director.get("current_step")) == STEP_IDLE, "复位回待机")
	_expect(not bool(_review.get("visible")), "复位后复盘页不可见")
	# 复位必须把本轮记录也换新。少了这一步，上一轮的 `counseled` 会带进来，
	# 于是「复位后跳过告知」仍被判合规 —— 看起来完全正常的一种错。
	var rec: Variant = _director.call("current_record")
	_expect(rec != null and bool(rec.call("is_empty")), "复位后本轮记录已清空")

	_director.call("jump_to", STEP_DELIVER, "verify_m19")
	await physics_frame
	_director.call("request", &"deliver")
	await _wait(LOOP_DELAY + REVIEW_DELAY + 0.4)

	_expect(bool(_director.call("is_review_open")), "复盘已打开")
	_expect(int(_director.get("phase")) == PHASE_REVIEW, "phase = REVIEW",
		str(_director.get("phase")))
	_expect(bool(_review.get("visible")), "复盘面板可见")
	if not bool(_review.get("visible")):
		return

	# M32：六项逐条列出，三色标记
	_expect(int(_review.call("row_count")) == 6, "六项逐条列出",
		str(_review.call("row_count")))
	_expect(int(_review.call("verdict_of", "counsel")) == 1, "未告知用法 → 黄",
		str(_review.call("verdict_of", "counsel")))
	_expect(int(_review.call("verdict_of", "missing_drug")) == 2,
		"一盒没取就交付 → 缺药红", str(_review.call("verdict_of", "missing_drug")))
	_expect(int(_review.call("verdict_of", "identity_match")) == 0,
		"身份相符 → 绿", str(_review.call("verdict_of", "identity_match")))

	# 黄条要带「正确做法」，而且必须是三药汇总 —— 否则这一页读完什么都没带走
	var counsel_row: Dictionary = {}
	for i in int(_review.call("row_count")):
		var row: Dictionary = _review.call("row_at", i)
		if String(row.get("id", "")) == "counsel":
			counsel_row = row
	_expect(String(counsel_row.get("title", "")) == "是否告知用法", "黄条标题不指向人",
		String(counsel_row.get("title", "")))
	var correct := String(counsel_row.get("correct", ""))
	_expect(correct.contains("奥美拉唑") and correct.contains("布洛芬")
		and correct.contains("阿莫西林"), "正确做法为三药汇总",
		correct.replace("\n", " / "))

	# 没有灰色条目（需求 §5.2）
	var grey := 0
	for i in int(_review.call("row_count")):
		if int((_review.call("row_at", i) as Dictionary).get("verdict", -1)) < 0:
			grey += 1
	_expect(grey == 0, "没有灰色条目", "%d 行" % grey)
	_expect(String(_review.call("headline_text")).is_empty(), "正常轮不显示拦截说明")

	# 复盘期间的闸：无可用动作，屏幕上不该还飘着「按 F · xxx」
	_expect((_director.call("allowed_actions") as Array).is_empty(), "复盘期间无可用动作")

	# 文案红线：复盘页同样不许出现评分/惩罚类措辞
	var bad := _find_words(_collect_texts(_review), PUNISH_WORDS)
	_expect(bad.is_empty(), "复盘页无评分类措辞", ", ".join(bad) if not bad.is_empty() else "")


# ------------------------------------------------------------ 复盘页 · 合规

func _check_review_compliant() -> void:
	print("[复盘] 完成告知 → 本轮全部合规")
	var closed: bool = _director.call("request", &"dismiss_review")
	_expect(closed, "F 关闭复盘（走 Director 裁决）")
	await process_frame
	_expect(not bool(_review.get("visible")), "复盘面板已收")
	_expect(not bool(_router.call("is_ui_locked")), "复盘关闭后释放 UI 锁")

	# 第二轮：交付步先告知，再交付
	_director.call("jump_to", STEP_DELIVER, "verify_m19")
	await physics_frame
	_director.call("request", &"counsel")
	await process_frame
	_expect(bool(_counsel.get("visible")), "交代面板再次打开")
	await _wait(DWELL + 0.2)
	_counsel.call("close")
	await process_frame

	_director.call("request", &"deliver")
	await _wait(LOOP_DELAY + REVIEW_DELAY + 0.4)
	_expect(bool(_review.get("visible")), "第二轮复盘已打开")
	if not bool(_review.get("visible")):
		return

	# M32：没有「本轮全部合规」横幅 —— 全绿时也是 6 行，逐条列出
	_expect(int(_review.call("row_count")) == 6, "第二轮同样列 6 行",
		str(_review.call("row_count")))
	_expect(int(_review.call("verdict_of", "counsel")) == 0, "告知过 → 第 6 项绿",
		str(_review.call("verdict_of", "counsel")))
	_expect(String(_review.call("headline_text")).is_empty(), "不显示「本轮全部合规」横幅",
		String(_review.call("headline_text")))


# --------------------------------------------------- 复盘页 · 不自动关闭与收尾

func _check_review_persistence() -> void:
	print("[复盘] 静置不自动关、关闭后可继续")
	_expect(bool(_review.get("visible")), "静置前是开着的")
	await _wait(5.0)
	_expect(bool(_review.get("visible")), "静置 5 s 不自动关闭")
	_expect(bool(_director.call("is_review_open")), "静置 5 s 仍在 REVIEW 阶段")

	# F 关闭：走面板的 _unhandled_input，再让 Director 裁决
	var f_ev := InputEventAction.new()
	f_ev.action = &"interact"
	f_ev.pressed = true
	_review.call("_unhandled_input", f_ev)
	await process_frame
	_expect(not bool(_review.get("visible")), "F 键关闭复盘")
	_expect(int(_director.get("phase")) == PHASE_RUNNING, "phase 回 RUNNING",
		str(_director.get("phase")))
	_expect(_director.call("last_record") == null, "关页后记录已清")

	# 第三道闸的落地：关页那一 F 没有被 Interactor 吃掉，
	# 所以这里必须还是 IDLE —— 若被吃掉，会立刻变成 CALL_PATIENT
	_expect(int(_director.get("current_step")) == STEP_IDLE, "关页后仍停在待机",
		str(_director.get("current_step")))
	var call_ok: bool = _director.call("request", &"call")
	_expect(call_ok, "关页后可以正常叫号")
	_director.call("reset")
	await process_frame


# ------------------------------------------------------------------ 互斥

func _check_mutex() -> void:
	print("[互斥] 交代与复盘不同时出现")
	_director.call("jump_to", STEP_DELIVER, "verify_m19")
	await physics_frame
	_director.call("request", &"counsel")
	await process_frame
	_expect(bool(_counsel.get("visible")), "交代面板打开")
	_expect(not bool(_review.get("visible")), "此时复盘面板关着")

	# **不关交代**直接交付：round_reset 必须把它清掉，
	# 否则 3.4 s 后复盘全屏背板会盖在一个还持着 UI 锁的交代卡片上
	_director.call("request", &"deliver")
	await _wait(LOOP_DELAY + REVIEW_DELAY + 0.4)

	_expect(not bool(_counsel.get("visible")), "复盘开页时交代已关（round_reset 清场）")
	_expect(bool(_review.get("visible")), "复盘页已开")
	_expect(not (bool(_counsel.get("visible")) and bool(_review.get("visible"))),
		"两个面板不同时可见")
	# 锁不能漏：交代被强制关闭时必须 pop，否则复盘关掉后永远锁着
	_expect(bool(_router.call("is_ui_locked")), "复盘页自身持锁（且未叠加）")
	_expect(int(_router.get("_ui_locks")) == 1, "UI 锁计数为 1（无泄漏）",
		str(_router.get("_ui_locks")))


# -------------------------------------------------------------------- helpers

func _wait(sec: float) -> void:
	await create_timer(sec).timeout


func _collect_texts(n: Node) -> Array[String]:
	var out: Array[String] = []
	if n is Label:
		var t := (n as Label).text
		if not t.is_empty():
			out.append(t)
	for c in n.get_children():
		out.append_array(_collect_texts(c))
	return out


func _find_words(texts: Array[String], words: Array[String]) -> Array[String]:
	var out: Array[String] = []
	for t in texts:
		for w in words:
			if t.contains(w):
				out.append("%s ← %s" % [t, w])
	return out


func _expect(ok: bool, label: String, detail: String = "") -> void:
	var suffix := "" if detail == "" else "（%s）" % detail
	if ok:
		print("  ✓ %s%s" % [label, suffix])
	else:
		_fail += 1
		print("  ✗ %s%s" % [label, suffix])
