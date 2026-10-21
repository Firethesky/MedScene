extends SceneTree
## M13 验收检查：科普内容与规则数据
##
## 验收项（DESIGN_V2 §M13）：
##   1. 每个处方药品都有 counsel，每条 point 非空且含该药的用法类关键词
##   2. 规则表恰为 1 条可评估 + 2 条「本演示未涉及」
##   3. 改 .tres 文案 → 数据通道同步变，不改代码
##   4. 每条交代能指到 docs/CONTENT.md 的编号
##
## 「改文案」这条不能用「人工去检查器点一下」来验 —— 那就没法进 CI。
## 这里用「按脚本重建一份 counsel + 改 points」的方式在内存里模拟一次编辑，
## 再走同一条 `Prescription.to_counsel_items()` 路径，断言新文案出现、旧文案消失、
## 条数不变。与 M7 验「改药名」是同一手法。
##
## ⚠️ 同 verify_m5/m6/m7：不写业务类的类型注解，用 Resource + get()/call()。
##    （新 class_name 要先进 `.godot/global_script_class_cache.cfg` 才可用，
##     验收脚本不应该依赖「先跑一次 --import」。）
##
## 用法：
##   godot --headless --path . --script res://dev/tools/verify_m13.gd

const RX_PATH := "res://resources/data/rx_demo.tres"
const RULES_PATH := "res://resources/data/review_rules.tres"
const CONTENT_DOC := "res://docs/CONTENT.md"
const DRUG_SCRIPT := "res://resources/data/drug.gd"
const RX_SCRIPT := "res://resources/data/prescription.gd"
const COUNSEL_SCRIPT := "res://resources/data/medication_counsel.gd"

const COUNSEL_DIR := "res://resources/data/counsel"
const COUNSEL_FILES: Array[String] = [
	"counsel_omeprazole.tres",
	"counsel_ibuprofen.tres",
	"counsel_amoxicillin.tres",
]
const DRUG_PATHS: Array[String] = [
	"res://resources/data/drug_amoxicillin.tres",
	"res://resources/data/drug_ibuprofen.tres",
	"res://resources/data/drug_omeprazole.tres",
]

## 每种药必须出现的交代点（需求 §3.1 的三条 + 剂型要点）。
## 用「药品名片段 → 必含词」的表，而不是「每条 point 都要含关键词」——
## 后者是错的：一条交代里塞不下两个关键词，硬塞会写成病句。
const REQUIRED_KEYWORDS := {
	"奥美拉唑": [["餐前"], ["整粒", "不可咀嚼"]],
	"布洛芬": [["餐后", "避免空腹"], ["不可掰开"]],
	"阿莫西林": [["过敏史", "禁用"]],
}

## 第一轮红线（verify_m6 / verify_m7 同一份词表）。交代文案也不许出现这些词：
## 面板要讲用法，但不能讲剂量、频次、适应症 —— 那是本项目明确不做的药理学内容。
const BANNED_WORDS: Array[String] = ["适应症", "用法用量", "禁忌", "不良反应", "剂量", "频次"]

## 单条交代的长度区间（字）。面板是居中卡片（DESIGN_V2 §M19），
## 超过 40 字会换行成三行，6 条文案把卡片撑满；低于 8 字说不清一件事。
const POINT_MIN := 8
const POINT_MAX := 40

var _fail := 0
var _doc := ""


func _initialize() -> void:
	print("=== M13 验收检查 ===")
	_doc = FileAccess.get_file_as_string(CONTENT_DOC)
	_check_counsel_resources()
	_check_drug_reference()
	_check_copy()
	_check_traceability()
	_check_rule_set()
	_check_evaluation()
	_check_data_driven()
	print("=== 结论：%s（失败 %d 项）===" % ["通过" if _fail == 0 else "未通过", _fail])
	quit(0 if _fail == 0 else 1)


# ---------------------------------------------------------------- 资源结构

func _check_counsel_resources() -> void:
	print("[资源] T13.2 MedicationCounsel 三份")
	var codes: Array[String] = []
	var total_points := 0
	for f in COUNSEL_FILES:
		var p := "%s/%s" % [COUNSEL_DIR, f]
		var c: Resource = load(p)
		_expect(c != null, "可加载 %s" % f)
		if c == null:
			continue
		var code := String(c.get("code"))
		var src := String(c.get("source"))
		var pts: Array = c.get("points")
		_expect(not code.is_empty(), "  code 非空（%s）" % code)
		_expect(not src.is_empty(), "  source 非空（%s）" % src)
		_expect(pts.size() >= 2, "  points ≥2 条（%d）" % pts.size())
		codes.append(code)
		total_points += pts.size()

		var empty_idx: Array[int] = []
		for i in pts.size():
			if String(pts[i]).strip_edges().is_empty():
				empty_idx.append(i)
		_expect(empty_idx.is_empty(), "  每条 point 非空", str(empty_idx))
		_expect(bool(c.call("is_valid")), "  is_valid()")

	_expect(codes.size() == 3 and _all_unique(codes), "三份 code 互不重复", str(codes))
	_expect(total_points == 6, "交代点合计 6 条（3 药 × 2 条）", str(total_points))


# ---------------------------------------------------------------- 药品引用

func _check_drug_reference() -> void:
	print("[引用] Drug.counsel 指向独立资源，且 Drug 自身仍无用法文本")
	var missing: Array[String] = []
	var counsel_codes: Array[String] = []
	for p in DRUG_PATHS:
		var d: Resource = load(p)
		if d == null:
			missing.append("%s 加载失败" % p.get_file())
			continue
		var c: Resource = d.get("counsel")
		if c == null:
			missing.append(String(d.get("name")))
		else:
			counsel_codes.append(String(c.get("code")))
	_expect(missing.is_empty(), "三种药的 counsel 均非空", ", ".join(missing))
	_expect(counsel_codes.size() == 3 and _all_unique(counsel_codes),
		"counsel 与药品一一对应", str(counsel_codes))

	var rx: Resource = load(RX_PATH)
	_expect(rx != null and bool(rx.call("counsels_complete")), "处方内交代齐全")

	# 空处方不能被判成「交代齐全」：for 空转的真空真会让「没数据」看起来像「没问题」
	var empty_rx: Resource = load(RX_SCRIPT).new()
	_expect(not bool(empty_rx.call("counsels_complete")), "空处方不算交代齐全")

	# source 必须与药品对应，防止复制 counsel 时只改 points 不改出处（串药）
	var cross: Array[String] = []
	for p in DRUG_PATHS:
		var d: Resource = load(p)
		if d == null:
			continue
		var c: Resource = d.get("counsel")
		if c == null:
			continue
		if not String(c.get("source")).contains(String(d.get("name"))):
			cross.append("%s ← %s" % [d.get("name"), c.get("source")])
	_expect(cross.is_empty(), "出处与药品一一对应（无串药）", ", ".join(cross))

	# M7 的红线：Drug 里不能有「文本型」用法字段。
	# 加一个引用不算破线（引用不是文本，面板读不到内容），加一个 String 就算。
	var leaked: Array[String] = []
	for p in DRUG_PATHS:
		var d: Resource = load(p)
		if d == null:
			continue
		for f in ["indication", "dosage", "contraindication", "counsel_text", "usage"]:
			if d.get(f) != null:
				leaked.append("%s.%s" % [p.get_file(), f])
	_expect(leaked.is_empty(), "Drug 无文本型用法字段（只有引用）", ", ".join(leaked))

	# counsel 必须是外部引用，不能是内联 sub_resource ——
	# 内联之后改文案要动 drug_*.tres，「数据可独立编辑、可 diff」就没了。
	var inline: Array[String] = []
	for p in DRUG_PATHS:
		var txt := FileAccess.get_file_as_string(p)
		if not txt.contains("counsel = ExtResource("):
			inline.append(p.get_file())
	_expect(inline.is_empty(), "counsel 以外部引用挂载（可独立编辑）", ", ".join(inline))


# ------------------------------------------------------------------ 文案口径

func _check_copy() -> void:
	print("[文案] 需求 §3.1 三条交代点逐条到位")
	var all_points: Array[String] = []
	for p in DRUG_PATHS:
		var d: Resource = load(p)
		if d == null:
			continue
		var nm := String(d.get("name"))
		var c: Resource = d.get("counsel")
		if c == null:
			continue
		var pts: Array = c.get("points")
		var joined := ""
		for s in pts:
			joined += String(s) + " "
			all_points.append(String(s))

		for group: Array in _required_groups(nm):
			var hit := false
			for kw: String in group:
				if joined.contains(kw):
					hit = true
			_expect(hit, "%s 含关键词 %s" % [nm, str(group)])

	var too_short: Array[String] = []
	var too_long: Array[String] = []
	for s in all_points:
		if s.length() < POINT_MIN:
			too_short.append(s)
		if s.length() > POINT_MAX:
			too_long.append(s)
	_expect(too_short.is_empty(), "单条 ≥%d 字" % POINT_MIN, ", ".join(too_short))
	_expect(too_long.is_empty(), "单条 ≤%d 字" % POINT_MAX, ", ".join(too_long))

	var bad: Array[String] = []
	for s in all_points:
		for w in BANNED_WORDS:
			if s.contains(w):
				bad.append("%s ← %s" % [s, w])
	_expect(bad.is_empty(), "交代文案不含剂量/频次/适应症类词", ", ".join(bad))


# -------------------------------------------------------------- 出处可追溯

func _check_traceability() -> void:
	print("[出处] 每条交代能在 docs/CONTENT.md 查到编号")
	_expect(not _doc.is_empty(), "CONTENT.md 存在且非空")

	var lost_ids: Array[String] = []
	var lost_text: Array[String] = []
	for f in COUNSEL_FILES:
		var c: Resource = load("%s/%s" % [COUNSEL_DIR, f])
		if c == null:
			continue
		var pts: Array = c.get("points")
		for i in pts.size():
			var pid := String(c.call("point_id", i))
			if not _doc.contains(pid):
				lost_ids.append(pid)
			# 表格里的「界面原文」必须与 .tres 一致，否则改了文案忘改表
			if not _doc.contains(String(pts[i])):
				lost_text.append(pid)
	_expect(lost_ids.is_empty(), "6 个编号逐条可查", ", ".join(lost_ids))
	_expect(lost_text.is_empty(), "对照表的界面原文与 .tres 一致", ", ".join(lost_text))

	var lost_src: Array[String] = []
	for f in COUNSEL_FILES:
		var c: Resource = load("%s/%s" % [COUNSEL_DIR, f])
		if c == null:
			continue
		if not _doc.contains(String(c.get("source"))):
			lost_src.append(String(c.get("code")))
	_expect(lost_src.is_empty(), "三份说明书出处可查", ", ".join(lost_src))


# ------------------------------------------------------------------ 规则表

func _check_rule_set() -> void:
	print("[规则] T13.3 1 条可评估 + 2 条未涉及")
	var set: Resource = load(RULES_PATH)
	_expect(set != null, "可加载 review_rules.tres")
	if set == null:
		return

	var rules: Array = set.get("rules")
	_expect(rules.size() == 3, "规则恰 3 条", str(rules.size()))
	var assessable: Array = set.call("assessable")
	var grey: Array = set.call("not_covered")
	_expect(assessable.size() == 1, "可评估 1 条", str(assessable.size()))
	_expect(grey.size() == 2, "未涉及 2 条", str(grey.size()))

	var ids: Array[String] = set.call("ids")
	_expect(ids.size() == 3 and _all_unique(ids) and not ids.has(""), "id 唯一且非空", str(ids))

	# 事实键的约束是「灰色不计入失误」的结构保证，必须机器可验
	var key_bad: Array[String] = []
	for r: Resource in assessable:
		if String(r.get("fact_key")) != "counseled":
			key_bad.append("%s.fact_key=%s" % [r.get("id"), r.get("fact_key")])
	for r: Resource in grey:
		if not String(r.get("fact_key")).is_empty():
			key_bad.append("%s 不应绑定事实" % r.get("id"))
	_expect(key_bad.is_empty(), "可评估绑 counseled / 灰色不绑事实", ", ".join(key_bad))

	var empty_copy: Array[String] = []
	for r: Resource in rules:
		if String(r.get("title")).is_empty() or String(r.get("correct_action")).is_empty():
			empty_copy.append(String(r.get("id")))
	_expect(empty_copy.is_empty(), "每条规则标题与正确做法非空", ", ".join(empty_copy))

	# 复盘页的信息量落在这一条上：正确做法必须是三药汇总，不能是一句空话
	var summary := String(assessable[0].get("correct_action")) if assessable.size() > 0 else ""
	var missing: Array[String] = []
	for kw in ["餐前", "餐后", "过敏史"]:
		if not summary.contains(kw):
			missing.append(kw)
	_expect(missing.is_empty(), "正确做法为三药要点汇总", ", ".join(missing))


# -------------------------------------------------------------------- 求值

func _check_evaluation() -> void:
	print("[求值] RoundRecord 事实 → 漏项列表")
	var set: Resource = load(RULES_PATH)
	if set == null:
		return

	var violated: Array = set.call("evaluate", {"counseled": false})
	_expect(violated.size() == 1, "跳过告知 → 1 条漏项", str(violated.size()))
	if violated.size() == 1:
		_expect(String(violated[0].get("id")) == "counsel_missing",
			"漏项 id = counsel_missing", String(violated[0].get("id")))

	var ok: Array = set.call("evaluate", {"counseled": true})
	_expect(ok.is_empty(), "完成告知 → 0 条漏项", str(ok.size()))

	# 缺键按「没做对」处理：宁可多显示一条漏项，也不要把「没记录」当成「做对了」
	var no_fact: Array = set.call("evaluate", {})
	_expect(no_fact.size() == 1, "事实缺键 → 仍报漏项（不默认合规）", str(no_fact.size()))

	# 灰色条目永不进入求值结果：这是「不计入失误」的实现方式
	var grey_leak: Array[String] = []
	for r: Resource in ok:
		if bool(r.call("is_not_covered")):
			grey_leak.append(String(r.get("id")))
	for r: Resource in violated:
		if bool(r.call("is_not_covered")):
			grey_leak.append(String(r.get("id")))
	_expect(grey_leak.is_empty(), "灰色条目不出现在漏项结果中", ", ".join(grey_leak))


# ---------------------------------------------------------------- 数据驱动

func _check_data_driven() -> void:
	print("[驱动] 改 .tres 文案 → 数据通道同步变（不改代码）")
	var rx: Resource = load(RX_PATH)
	_expect(rx != null, "可加载 rx_demo.tres")
	if rx == null:
		return

	var before: Array = rx.call("to_counsel_items")
	_expect(before.size() == 3, "to_counsel_items() 按药分组，3 条", str(before.size()))

	var field_bad: Array[String] = []
	for item: Dictionary in before:
		for f in ["name", "spec", "code", "source", "points"]:
			if not item.has(f):
				field_bad.append("%s 缺 %s" % [item.get("name", "?"), f])
	_expect(field_bad.is_empty(), "每项含 name/spec/code/source/points", ", ".join(field_bad))

	# 在内存里模拟一次「检查器里改了一条交代」
	var new_point := "早餐前 30 分钟整粒吞服（改文案测试）"
	var rx2 := _make_rx_with_edited_counsel(new_point)
	var after: Array = rx2.call("to_counsel_items")
	var joined := ""
	for item: Dictionary in after:
		for s in item.get("points"):
			joined += String(s) + " "
	_expect(joined.contains(new_point), "改文案后新文本出现（%s）" % new_point)
	_expect(not joined.contains("早餐前 30–60 分钟服用"), "旧文案已消失")
	_expect(after.size() == before.size(), "改文案不影响药品条数", str(after.size()))


## 用脚本重建一份处方：复制三种药，只把第一种药的 counsel 换成改过文案的副本。
## 不直接用 duplicate()：load 有缓存，浅拷贝的数组改一份会污染原资源（M7 踩过）。
func _make_rx_with_edited_counsel(new_point: String) -> Resource:
	var rx_script: Script = load(RX_SCRIPT)
	var counsel_script: Script = load(COUNSEL_SCRIPT)
	var rx: Resource = rx_script.new()
	rx.set("patient_id", "P-TEST-0001")

	var arr: Array = rx.get("drugs")
	for p in DRUG_PATHS:
		var src: Resource = load(p)
		var d: Resource = load(DRUG_SCRIPT).new()
		d.set("name", String(src.get("name")))
		d.set("spec", String(src.get("spec")))
		d.set("cabinet_slot", int(src.get("cabinet_slot")))

		var old: Resource = src.get("counsel")
		var c: Resource = counsel_script.new()
		c.set("code", String(old.get("code")))
		c.set("source", String(old.get("source")))
		var pts: Array[String] = []
		# 只改奥美拉唑那一条：断言里要用「旧文案消失」证明改的是同一处，
		# 改错药品会让「旧文案」属于另一条 counsel，断言变成假通过/假失败。
		if String(src.get("name")).begins_with("奥美拉唑"):
			pts.append(new_point)
		else:
			pts.assign(old.get("points"))
		c.set("points", pts)
		d.set("counsel", c)
		arr.append(d)
	return rx


# ------------------------------------------------------------------ helpers

## 按药品名取「必须出现的交代点」分组。用 begins_with 而不是固定长度 substr：
## 「布洛芬缓释胶囊」前 3 字是「布洛芬缓」，substr 会取不到键。
func _required_groups(drug_name: String) -> Array:
	for key: String in REQUIRED_KEYWORDS:
		if drug_name.begins_with(key):
			return REQUIRED_KEYWORDS[key]
	return []


func _all_unique(items: Array) -> bool:
	var seen: Dictionary = {}
	for it in items:
		var key := String(it)
		if seen.has(key):
			return false
		seen[key] = true
	return true


func _expect(ok: bool, label: String, detail: String = "") -> void:
	var suffix := "" if detail == "" else "（%s）" % detail
	if ok:
		print("  ✓ %s%s" % [label, suffix])
	else:
		_fail += 1
		print("  ✗ %s%s" % [label, suffix])
