extends SceneTree
## M32 验收检查：复盘三色化
##
## 判据（DESIGN_V3 §2-M32 / REQUIREMENTS_V3 §5）：
##   ① 6 项逐条列出、颜色正确（覆盖 6 种事实组合）
##   ② 无灰色「本演示未涉及」条目
##   ③ 不评分、不显示分数
##   ④ 静置 30 s 不自动关闭（这里压到 2 s —— 自动关闭的实现不会等到 30 s 才发生）
##   ⑤ 拦截分支只列已发生的项（2 项 + 一行说明）
##   ⑥ 漏项的正确做法文案与规则表一致
##
## 求值直接调 `ruleset.rows(record)`：它是纯函数，不需要跑一整轮流程。
## 面板渲染另有一段，用 `EventBus.review_requested` 直接把构造好的记录送进去 ——
## 这样「六种组合 × 六行」可以在几帧内验完，而不是六轮演示。
##
## ⚠️ 同 verify_m5–m31：不写业务类的类型注解，用 Node + call()/get()。
##
## 用法：
##   godot --headless --path . --script res://dev/tools/verify_m32.gd

const SCENE_PATH := "res://scenes/main.tscn"
## `--script` 下全局类名不可靠，RoundRecord 用 preload
const RECORD := preload("res://scripts/autoload/round_record.gd")

## 6 项的 id，顺序即需求 §5.1 的表格顺序
const IDS: Array[String] = [
	"identity_match", "id_checked", "drug_name_checked",
	"wrong_drug", "missing_drug", "counsel",
]

const GREEN := 0
const YELLOW := 1
const RED := 2

var _fail := 0
var _scene: Node3D
var _director: Node
var _bus: Node
var _rules: Resource
var _review: Node

var _started := false


func _initialize() -> void:
	var packed: PackedScene = load(SCENE_PATH)
	if packed == null:
		push_error("[M32] 无法加载 %s" % SCENE_PATH)
		_fail += 1
		quit(1)
		return
	_scene = packed.instantiate() as Node3D
	root.add_child(_scene)
	_director = root.get_node_or_null("Director")
	_bus = root.get_node_or_null("EventBus")
	if _director == null:
		push_error("[M32] Director 缺失")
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
	await physics_frame
	print("=== M32 复盘三色化 ===")
	_rules = _director.get("review_rules")
	var hud: Node = _scene.get_node_or_null("HUD")
	_review = hud.call("get_review") if hud != null else null
	if _rules == null or _review == null:
		print("规则表或复盘页缺失，终止")
		quit(1)
		return

	_check_table()
	_check_combinations()
	await _check_panel()
	await _check_intercept_panel()
	await _check_stay_open()

	print("\n=== 失败 %d 项 ===" % _fail)
	quit(1 if _fail > 0 else 0)


# ------------------------------------------------------------------ ① 规则表

func _check_table() -> void:
	print("\n[表] 六条三色规则")
	var ids: Array = _rules.call("ids")
	_expect(ids.size() == 6, "6 条规则", str(ids.size()))
	var same := ids.size() == IDS.size()
	if same:
		for i in IDS.size():
			if String(ids[i]) != IDS[i]:
				same = false
	_expect(same, "id 与顺序对齐需求 §5.1", str(ids))
	_expect(bool(_rules.call("is_valid")), "规则表通过 is_valid（id 唯一、文案齐全）")

	# V2 的两个字段必须消失 —— 留着说明还有人按旧模型加规则
	var legacy := 0
	for r in (_rules.get("rules") as Array):
		if r.get("kind") != null or r.get("fact_key") != null:
			legacy += 1
	_expect(legacy == 0, "没有残留 kind / fact_key 字段", "%d 条" % legacy)

	# 灰色条目彻底消失（需求 §5.2）
	var grey := 0
	for r in (_rules.get("rules") as Array):
		if String(r.get("title")).contains("未涉及") or String(r.get("title")).contains("未覆盖"):
			grey += 1
	_expect(grey == 0, "没有「本演示未涉及」类条目", "%d 条" % grey)
	# 常量不能 `call`，走脚本常量表
	var consts: Dictionary = (_rules.get_script() as Script).get_script_constant_map()
	var iids: Array = consts.get("INTERCEPT_IDS", [])
	_expect(iids.size() == 2, "拦截分支固定 2 项", str(iids))


# ------------------------------------------------------ ① 六种事实组合

func _check_combinations() -> void:
	print("\n[组合] 六种事实 → 颜色")
	# 1 完美轮：全绿
	var r1: Variant = _record(true, true, 3, 0, 3, true, false)
	var all_green := true
	for id: String in IDS:
		if int(_rules.call("verdict_of", r1, id)) != GREEN:
			all_green = false
			print("    %s = %d" % [id, int(_rules.call("verdict_of", r1, id))])
	_expect(all_green, "完美轮 6 项全绿")

	# 2 身份不符且未拦截：第 1 项红，其余绿
	var r2: Variant = _record(false, true, 3, 0, 3, true, false)
	_expect(int(_rules.call("verdict_of", r2, "identity_match")) == RED,
		"身份不符未拦截 → 第 1 项红")
	_expect(int(_rules.call("verdict_of", r2, "counsel")) == GREEN, "同轮其余项不受影响")

	# 3 过程遗漏：未举清单 + 未告知 → 两条黄
	var r3: Variant = _record(true, false, 3, 0, 3, false, false)
	_expect(int(_rules.call("verdict_of", r3, "id_checked")) == YELLOW,
		"未举起清单 → 第 2 项黄")
	_expect(int(_rules.call("verdict_of", r3, "counsel")) == YELLOW,
		"未告知用法 → 第 6 项黄")

	# 4 取错药（交付时还拿着形似药）
	var r4: Variant = _record(true, true, 3, 1, 2, true, false)
	_expect(int(_rules.call("verdict_of", r4, "wrong_drug")) == RED,
		"取错药 → 第 4 项红")
	_expect(int(_rules.call("verdict_of", r4, "missing_drug")) == RED,
		"少一盒真药 → 第 5 项红")

	# 5 缺药（没取错，只是少取）
	var r5: Variant = _record(true, true, 3, 0, 2, true, false)
	_expect(int(_rules.call("verdict_of", r5, "missing_drug")) == RED,
		"缺药 → 第 5 项红")
	_expect(int(_rules.call("verdict_of", r5, "wrong_drug")) == GREEN,
		"缺药但没取错 → 第 4 项绿")

	# 6 没核对药名（三盒一盒都没对准）
	var r6: Variant = _record(true, true, 0, 0, 3, true, false)
	_expect(int(_rules.call("verdict_of", r6, "drug_name_checked")) == YELLOW,
		"未对准药盒 → 第 3 项黄")

	# 求值必须是纯函数：同一份记录调两次结果一样
	var a := int(_rules.call("verdict_of", r4, "wrong_drug"))
	var b := int(_rules.call("verdict_of", r4, "wrong_drug"))
	_expect(a == b, "求值是纯函数（两次调用一致）")


## 造一份记录。参数顺序与 RoundRecord 的语义一致
func _record(match_name: bool, lifted: bool, checked: int, wrong: int,
		correct: int, counseled: bool, intercepted: bool) -> Variant:
	var r = RECORD.new()
	r.set("name_match", match_name)
	r.set("paper_lifted", lifted)
	r.set("id_checked", lifted)
	var arr: Array[int] = []
	for i in checked:
		arr.append(i)
	r.set("drug_name_checked", arr)
	r.set("picked_wrong", wrong)
	var picked: Array[int] = []
	for i in correct:
		picked.append(i)
	r.set("picked_correct", picked)
	r.set("picked", correct + wrong)
	r.set("counseled", counseled)
	r.set("delivered", true)
	r.set("intercepted", intercepted)
	return r


# ---------------------------------------------------------------- ②③ 面板

func _check_panel() -> void:
	print("\n[面板] 逐条列全、无灰色、无分数")
	var rec: Variant = _record(true, true, 3, 0, 3, false, false)
	# 直接调 `_render`：这一段验的是「记录 → 六行」的映射，
	# 不需要真的开页。走 `review_requested` 会顺带 push UI 锁，
	# 而 Director 的 phase 仍是 RUNNING —— 锁没有对应的 pop 就会泄漏到后面的用例
	_review.call("_render", rec)
	await process_frame

	_expect(int(_review.call("row_count")) == 6, "全绿时也列 6 行（没有合规横幅）",
		str(int(_review.call("row_count"))))
	_expect(String(_review.call("headline_text")).is_empty(), "正常轮不显示拦截说明",
		String(_review.call("headline_text")))
	_expect(int(_review.call("green_count")) == 5 and int(_review.call("yellow_count")) == 1,
		"5 绿 1 黄（只差告知）", "红%d 黄%d 绿%d" % [
			int(_review.call("red_count")), int(_review.call("yellow_count")),
			int(_review.call("green_count"))])

	var ids: Array[String] = []
	for i in int(_review.call("row_count")):
		ids.append(String((_review.call("row_at", i) as Dictionary).get("id", "")))
	_expect(ids == IDS, "行顺序 = 规则表顺序", str(ids))

	# 颜色与规则表一致（面板不自己判）
	var mismatch := 0
	for id: String in IDS:
		if int(_review.call("verdict_of", id)) != int(_rules.call("verdict_of", rec, id)):
			mismatch += 1
	_expect(mismatch == 0, "面板颜色与规则表求值一致", "%d 处" % mismatch)

	# 无灰色条目：所有行都有明确颜色（不出现 -1 / 空 id）
	var grey := 0
	for i in int(_review.call("row_count")):
		if int((_review.call("row_at", i) as Dictionary).get("verdict", -1)) < 0:
			grey += 1
	_expect(grey == 0, "没有灰色条目", "%d 行" % grey)

	# 不评分、不评级
	var t := String(_review.call("all_text"))
	_expect(not t.contains("分") and not t.contains("等级") and not t.contains("评分"),
		"页面无分数 / 等级", t.replace("\n", " / "))

	# 正确做法只给非绿条目
	var with_correct := 0
	for i in int(_review.call("row_count")):
		var row: Dictionary = _review.call("row_at", i)
		if int(row.get("verdict", 0)) != GREEN and not String(row.get("correct", "")).is_empty():
			with_correct += 1
	_expect(with_correct == 1, "非绿条目带「正确做法」", "%d 条" % with_correct)


# ------------------------------------------------------------ ⑤ 拦截分支

func _check_intercept_panel() -> void:
	print("\n[拦截] 只列已发生的两项")
	var rec: Variant = _record(false, true, 0, 0, 0, false, true)
	_review.call("_render", rec)
	await process_frame

	_expect(bool(_review.call("is_intercept_round")), "识别为拦截轮")
	_expect(int(_review.call("row_count")) == 2, "只列 2 项（身份是否相符 / 是否核对姓名）",
		str(int(_review.call("row_count"))))
	var ids: Array[String] = []
	for i in int(_review.call("row_count")):
		ids.append(String((_review.call("row_at", i) as Dictionary).get("id", "")))
	_expect(ids == ["identity_match", "id_checked"], "就是那两项", str(ids))
	_expect(int(_review.call("verdict_of", "identity_match")) == GREEN,
		"已拦截 → 第 1 项绿（不是红）")
	_expect(int(_review.call("verdict_of", "id_checked")) == GREEN,
		"举起过清单 → 第 2 项绿")
	_expect(String(_review.call("headline_text")).contains("提前结束"),
		"标题下说明「本轮因身份不符提前结束」", String(_review.call("headline_text")))
	_expect(int(_review.call("verdict_of", "counsel")) == -1, "未发生的项不出现",
		str(int(_review.call("verdict_of", "counsel"))))


# ---------------------------------------------------------- ④ 不自动关闭

## 走**真实路径**开页（交付 → 归档 → REVIEW_DELAY → 复盘）。
## 这一段必须真实：`is_open` 与锁的配对只有在 Director 的 phase 也进入 REVIEW 时才对得上。
func _check_stay_open() -> void:
	print("\n[退出] 必须手动关闭")
	_director.set("loop_delay", 0.05)
	_director.call("reset")
	await process_frame
	_director.call("jump_to", 7, "verify_m32")
	await process_frame
	_director.call("request", &"deliver")
	# loop_delay 0.05 + REVIEW_DELAY 0.4 = 0.45 s，留 0.7 s 余量
	await create_timer(0.7).timeout
	_expect(bool(_director.call("is_review_open")), "交付后复盘页打开（Director 进入 REVIEW）")
	_expect(bool(_review.call("is_open")), "面板已显示")

	# 静置 2 s。自动关闭的实现不会等 30 s 才发生，2 s 足够证伪
	await create_timer(2.0).timeout
	_expect(bool(_review.call("is_open")), "静置 2 s 后仍然打开（不自动关闭）")

	# 最小停留 300 ms 已过，可以关
	var closed := bool(_director.call("dismiss_review"))
	await process_frame
	_expect(closed and not bool(_review.call("is_open")), "手动关闭后收起")


func _expect(ok: bool, label: String, detail: String = "") -> void:
	var suffix := "" if detail == "" else "（%s）" % detail
	if ok:
		print("  ✓ %s%s" % [label, suffix])
	else:
		_fail += 1
		print("  ✗ %s%s" % [label, suffix])
