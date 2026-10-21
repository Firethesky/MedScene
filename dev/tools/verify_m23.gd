extends SceneTree
## M23 验收检查：轮次身份与错误判定
##
## 验收项（DESIGN_V3 §M23）：
##   ① 同种子 → 同身份（连续 3 轮完全一致）
##   ② 1000 次掷点的不符率 ∈ [0.45, 0.55]
##   ③ 纸面名 ≠ 系统名 **当且仅当** `name_match == false`
##   ④ 姓名与模型独立；年龄落在该模型的年龄带内（A7）
##   ⑤ R 之后重新叫号 → 重掷
##   ⑥ 复位清空身份与事实
##   ⑦ 改姓名池 → 生效，不改代码
##
## ⚠️ 同 verify_m5–m22：不写业务类的类型注解，用 Node + call()/get()。
## 全局类名在 `--script` 下不可靠，`NamePool` / `RoundIdentity` 一律按对象访问。
##
## 用法：
##   godot --headless --path . --script res://dev/tools/verify_m23.gd

const SCENE_PATH := "res://scenes/main.tscn"
const POOL_PATH := "res://resources/data/name_pool.tres"

const STEP_IDLE := 0
const STEP_CALL := 1
const STEP_ARRIVE := 2
const STEP_VERIFY_ID := 4

var _fail := 0
var _scene: Node3D
var _director: Node
var _station: Node

var _started := false


func _initialize() -> void:
	var packed: PackedScene = load(SCENE_PATH)
	if packed == null:
		push_error("[M23] 无法加载 %s" % SCENE_PATH)
		_fail += 1
		quit(1)
		return
	_scene = packed.instantiate() as Node3D
	root.add_child(_scene)
	_director = root.get_node_or_null("Director")
	_station = _scene.get_node_or_null("Station")
	if _director == null or _station == null:
		push_error("[M23] 单例或场景缺失：director=%s station=%s"
			% [str(_director), str(_station)])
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
	print("=== M23 轮次身份与错误判定 ===")
	if _fail > 0:
		quit(1)
		return

	_check_pool()
	_check_determinism()
	_check_distribution()
	_check_independence()
	await _check_flow()
	await _check_facts()

	print("\n=== 失败 %d 项 ===" % _fail)
	quit(1 if _fail > 0 else 0)


# ------------------------------------------------------------------ 姓名池

func _check_pool() -> void:
	print("\n[数据] 姓名池")
	var pool: Resource = load(POOL_PATH) as Resource
	_expect(pool != null, "name_pool.tres 可加载")
	if pool == null:
		return
	var surnames: PackedStringArray = pool.get("surnames")
	var givens: PackedStringArray = pool.get("given_names")
	var bands: Array = pool.get("model_bands")
	_expect(surnames.size() >= 10, "姓氏 ≥ 10", str(surnames.size()))
	_expect(givens.size() >= 10, "名字 ≥ 10", str(givens.size()))
	_expect(bands.size() == 7, "年龄带 7 档（对应 7 个模型）", str(bands.size()))

	var bad := 0
	for b: Dictionary in bands:
		var lo := int(b.get("age_min", 0))
		var hi := int(b.get("age_max", 0))
		if lo <= 0 or hi <= lo or hi > 100:
			bad += 1
	_expect(bad == 0, "每档年龄带合法（0 < min < max ≤ 100）", "%d 档非法" % bad)

	# 组合数够不够：少于 100 种的话，两轮撞名的概率高到观众能看出来
	var combos := surnames.size() * givens.size()
	_expect(combos >= 100, "姓名组合 ≥ 100 种", str(combos))


# ------------------------------------------------------------------ 可复现

func _check_determinism() -> void:
	print("\n[复现] 同种子 → 同身份")
	var first: Array[Dictionary] = []
	for r in 3:
		_director.call("set_rng_seed", 20261021)
		var id: Variant = _director.call("roll_identity")
		first.append(_snap(id))
	var same := first[0] == first[1] and first[1] == first[2]
	_expect(same, "连续 3 轮同种子 → 身份完全一致", str(first[0]))

	# 不同种子必须给出不同身份（否则「注入种子」只是摆设）
	_director.call("set_rng_seed", 7)
	var a := _snap(_director.call("roll_identity"))
	_director.call("set_rng_seed", 8)
	var b := _snap(_director.call("roll_identity"))
	_expect(a != b, "不同种子 → 身份不同", "%s vs %s" % [str(a), str(b)])

	# 同一种子跨对象也一致：新建一次随机源不能改结果
	_director.call("set_rng_seed", 99)
	var c1 := _snap(_director.call("roll_identity"))
	_director.call("set_rng_seed", 99)
	var c2 := _snap(_director.call("roll_identity"))
	_expect(c1 == c2, "重设同种子 → 重放同一身份", str(c1))


func _snap(id: Variant) -> Dictionary:
	if id == null:
		return {}
	return {
		"model": int(id.get("model_index")),
		"name": String(id.get("name")),
		"paper": String(id.get("paper_name")),
		"age": int(id.get("age")),
		"match": bool(id.get("name_match")),
	}


# ------------------------------------------------------------------ 1/2 概率

func _check_distribution() -> void:
	print("\n[概率] 1/2 身份不符")
	var n := 1000
	var mismatch := 0
	var bad_pair := 0
	var empty := 0
	_director.call("set_rng_seed", 424242)
	for i in n:
		var id: Variant = _director.call("roll_identity")
		var name := String(id.get("name"))
		var paper := String(id.get("paper_name"))
		var match := bool(id.get("name_match"))
		if name.is_empty() or paper.is_empty():
			empty += 1
		if match != (paper == name):
			bad_pair += 1
		if not match:
			mismatch += 1
	var rate := float(mismatch) / float(n)
	_expect(rate >= 0.45 and rate <= 0.55, "1000 次掷点的不符率 ∈ [0.45, 0.55]",
		"%.3f" % rate)
	_expect(bad_pair == 0, "纸面名 ≠ 系统名 **当且仅当** name_match == false",
		"%d 次不一致" % bad_pair)
	_expect(empty == 0, "每次掷点姓名都非空", "%d 次空" % empty)


# ---------------------------------------------------------- 独立性与年龄带

func _check_independence() -> void:
	print("\n[独立] 姓名与模型独立；年龄落在模型带内")
	var pool: Resource = load(POOL_PATH) as Resource
	var bands: Array = pool.get("model_bands") if pool != null else []

	_director.call("set_rng_seed", 31337)
	var age_bad := 0
	var model_bad := 0
	var name_models: Dictionary = {}
	for i in 300:
		var id: Variant = _director.call("roll_identity")
		var m := int(id.get("model_index"))
		var age := int(id.get("age"))
		if m < 0 or m >= bands.size():
			model_bad += 1
			continue
		var band: Dictionary = bands[m]
		if age < int(band.get("age_min", 0)) or age > int(band.get("age_max", 0)):
			age_bad += 1
		var key := String(id.get("name"))
		if not name_models.has(key):
			name_models[key] = {}
		(name_models[key] as Dictionary)[m] = true

	_expect(model_bad == 0, "模型下标在 0..6 内", "%d 次越界" % model_bad)
	_expect(age_bad == 0, "年龄落在该模型的年龄带内（300 次）", "%d 次越界" % age_bad)

	# 独立性：同一个姓名要能在多个模型上出现。若姓名与模型绑死，
	# 每个名字只会对应一个模型 —— 观众看两轮就能「认名识人」。
	var multi := 0
	for k: String in name_models.keys():
		if (name_models[k] as Dictionary).size() >= 2:
			multi += 1
	_expect(multi >= 5, "同一姓名在多个模型上出现过（姓名与模型独立）",
		"%d 个名字跨模型" % multi)

	# A7：老年模型必须 ≥ 60，非老年必须 ≤ 65
	_director.call("set_rng_seed", 2026)
	var elder_ok := true
	var adult_ok := true
	for i in 200:
		var id: Variant = _director.call("roll_identity")
		var m := int(id.get("model_index"))
		var age := int(id.get("age"))
		if m == 0 and age < 60:
			elder_ok = false
		if m != 0 and age > 65:
			adult_ok = false
	_expect(elder_ok, "模型 0（老年）年龄 ≥ 60")
	_expect(adult_ok, "其余模型年龄 ≤ 65")


# ------------------------------------------------------------------ 流程接线

func _check_flow() -> void:
	print("\n[接线] 叫号掷一次、复位清空")
	_director.call("reset")
	await process_frame
	_expect(_director.get("identity") == null, "复位后身份为空")

	# 找两个种子：一个掷出「相符」、一个掷出「不符」。
	# 拦截分支的两半都必须能稳定复现 —— 这正是可注入种子存在的理由。
	var mismatch_seed := -1
	var match_seed := -1
	for s in range(1, 60):
		_director.call("set_rng_seed", s)
		var id: Variant = _director.call("roll_identity")
		if bool(id.get("name_match")) and match_seed < 0:
			match_seed = s
		if not bool(id.get("name_match")) and mismatch_seed < 0:
			mismatch_seed = s
		if match_seed > 0 and mismatch_seed > 0:
			break
	_expect(mismatch_seed > 0 and match_seed > 0,
		"相符 / 不符两种种子都能找到", "match=%d mismatch=%d" % [match_seed, mismatch_seed])

	_director.call("reset")
	await process_frame
	_director.call("set_rng_seed", 20261021)
	_director.call("jump_to", STEP_CALL, "M23 验收")
	await process_frame
	var id: Variant = _director.get("identity")
	_expect(id != null, "进入叫号 → 已掷出身份")
	if id == null:
		return
	_expect(String(id.get("rx_no")) == String(_director.get("prescription").get("patient_id")),
		"身份带处方编号", String(id.get("rx_no")))

	# 面板读的是同一个身份（M17 的「换处方 = 换人」在这里被推翻）
	var screen: Node = _find_call_screen()
	_expect(screen != null, "找到叫号面板")
	if screen != null:
		_director.call("jump_to", STEP_ARRIVE, "M23 验收")
		await process_frame
		var shown: Dictionary = screen.call("identity")
		_expect(String(shown.get("name", "")) == String(id.get("name")),
			"面板显示系统名", String(shown.get("name", "")))
		_expect(int(shown.get("age", 0)) == int(id.get("age")), "面板显示年龄",
			str(shown.get("age", 0)))

	# 相符/不符两态下的守卫
	# 必须**先经 CALL**：身份是在进入叫号那一刻掷的，直接跳到第 5 步不会掷点
	# （`jump_to` 是调试入口，不补掷 —— 这正是「叫号前不能拦截」的结构保证）。
	_director.call("reset")
	await process_frame
	_director.call("set_rng_seed", match_seed)
	_director.call("jump_to", STEP_CALL, "M23 验收")
	await process_frame
	_director.call("jump_to", STEP_VERIFY_ID, "M23 验收")
	await process_frame
	var allowed: Array = _director.call("allowed_actions")
	_expect(not allowed.has(&"intercept"), "身份相符 → intercept 不在可用集", str(allowed))

	_director.call("reset")
	await process_frame
	_director.call("set_rng_seed", mismatch_seed)
	_director.call("jump_to", STEP_CALL, "M23 验收")
	await process_frame
	_director.call("jump_to", STEP_VERIFY_ID, "M23 验收")
	await process_frame
	_expect(_director.call("is_name_mismatch"), "不符种子 → is_name_mismatch 为真")
	var allowed2: Array = _director.call("allowed_actions")
	_expect(allowed2.has(&"intercept"), "身份不符 → intercept 可用", str(allowed2))

	# R 之后重掷：同一调用路径，换种子即换人
	_director.call("reset")
	await process_frame
	_director.call("set_rng_seed", 555)
	_director.call("jump_to", STEP_CALL, "M23 验收")
	await process_frame
	var after_reset: Variant = _director.get("identity")
	_expect(after_reset != null, "复位后重新叫号 → 重掷出身份")


func _find_call_screen() -> Node:
	var stack: Array[Node] = [_scene]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		if n.has_method("state_id") and n.has_method("identity"):
			return n
		for c in n.get_children():
			stack.append(c)
	return null


# -------------------------------------------------------------------- 事实

func _check_facts() -> void:
	print("\n[事实] RoundRecord v2")
	_director.call("reset")
	await process_frame
	var rec: Variant = _director.get("_record")
	_expect(rec != null, "存在本轮记录")
	if rec == null:
		return
	_expect(not bool(rec.get("id_checked")), "复位后 id_checked = false")
	_expect((rec.get("picked_correct") as Array).is_empty(), "复位后 picked_correct 为空")

	# 走一遍真实动作：叫号 → 取清单 → 放下
	_director.call("set_rng_seed", 20261021)
	_director.call("jump_to", STEP_CALL, "M23 验收")
	await process_frame
	_director.call("request", &"patient_arrived")
	await process_frame
	_director.call("request", &"rx_placed")
	await process_frame
	_director.call("request", &"receive_rx")
	await process_frame
	_director.call("request", &"paper_down")
	await process_frame
	rec = _director.get("_record")
	_expect(bool(rec.get("id_checked")), "放下清单 → id_checked = true")
	_expect(bool(rec.get("name_match")) == bool(_director.get("identity").get("name_match")),
		"name_match 落进记录")

	# 取三盒 → picked_correct 记三个下标
	for b in _station.call("drug_boxes"):
		if is_instance_valid(b):
			(b as Node).call("execute")
			await process_frame
	rec = _director.get("_record")
	_expect((rec.get("picked_correct") as Array).size() == 3,
		"取三盒 → picked_correct 记 3 个下标", str(rec.get("picked_correct")))

	var facts: Dictionary = rec.call("to_facts")
	_expect(facts.has("id_checked") and facts.has("name_match")
		and facts.has("picked_wrong") and facts.has("returned"),
		"to_facts 暴露 v2 字段", str(facts.keys()))
	_expect(int(facts.get("missing", -1)) == 0, "三盒齐 → missing = 0",
		str(facts.get("missing")))

	# 复位清空事实
	_director.call("reset")
	await process_frame
	var rec2: Variant = _director.get("_record")
	_expect(not bool(rec2.get("id_checked")) and (rec2.get("picked_correct") as Array).is_empty(),
		"复位后事实清空")


# -------------------------------------------------------------------- 工具

func _expect(ok: bool, label: String, detail: String = "") -> void:
	var suffix := "" if detail == "" else "（%s）" % detail
	if ok:
		print("  ✓ %s%s" % [label, suffix])
	else:
		_fail += 1
		print("  ✗ %s%s" % [label, suffix])
