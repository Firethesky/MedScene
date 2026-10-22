extends SceneTree
## M7 验收检查：数据与内容定义
##
## 验收项（DESIGN M7）：
##   1. 在检查器里改药名，场景内文案随之变化，无需改代码
##   2. 药品数量与药柜精细格位数量一致
##   3. 只录入名称与规格，不出现适应症 / 用法 / 禁忌
##
## 「改药名」这条不能用「人工去检查器点一下」来验 —— 那就没法进 CI。
## 这里用 duplicate + 改字段的方式在内存里模拟一次编辑，再走同一条渲染路径，
## 断言界面文本真的变了，且旧文本消失。
##
## ⚠️ 同 verify_m5/m6：不写业务类的类型注解，用 Node/Resource + call()。
##
## 用法：
##   godot --headless --path . --script res://dev/tools/verify_m7.gd

const MAIN_PATH := "res://scenes/main.tscn"
const RX_PATH := "res://resources/data/rx_demo.tres"
const DRUG_SCRIPT := "res://resources/data/drug.gd"
const RX_SCRIPT := "res://resources/data/prescription.gd"

const DRUG_PATHS: Array[String] = [
	"res://resources/data/drug_amoxicillin.tres",
	"res://resources/data/drug_ibuprofen.tres",
	"res://resources/data/drug_omeprazole.tres",
]

## 需求 3.4 的红线
const BANNED_WORDS: Array[String] = ["适应症", "用法用量", "禁忌", "不良反应", "剂量", "频次"]

var _fail := 0
var _main: Node3D
var _hud: Node
var _cl: Node
var _started := false


func _initialize() -> void:
	var packed: PackedScene = load(MAIN_PATH)
	if packed == null:
		push_error("[M7] 无法加载 %s" % MAIN_PATH)
		_fail += 1
		quit(1)
		return
	_main = packed.instantiate() as Node3D
	root.add_child(_main)


func _process(_delta: float) -> bool:
	if _started:
		return false
	_started = true
	_run()
	return false


func _run() -> void:
	await physics_frame
	await process_frame
	_hud = _main.get_node_or_null("HUD")
	if _hud == null:
		push_error("[M7] main.tscn 中没有 HUD")
		_fail += 1
		quit(1)
		return
	_cl = _hud.call("get_checklist")

	print("=== M7 验收检查 ===")
	_check_drugs()
	_check_slots_match_anchors()
	_check_prescription()
	_check_redline()
	await _check_data_driven()
	_check_monitor()
	print("=== 结论：%s（失败 %d 项）===" % ["通过" if _fail == 0 else "未通过", _fail])
	quit(0 if _fail == 0 else 1)


# ------------------------------------------------------------------ 药品资源

func _check_drugs() -> void:
	print("[药品] T7.1 三个 Drug 资源")
	var slots: Array[int] = []
	for p in DRUG_PATHS:
		var d: Resource = load(p)
		_expect(d != null, "可加载 %s" % p.get_file())
		if d == null:
			continue
		var nm := String(d.get("name"))
		var sp := String(d.get("spec"))
		var slot := int(d.get("cabinet_slot"))
		_expect(not nm.is_empty(), "  名称非空（%s）" % nm)
		_expect(not sp.is_empty(), "  规格非空（%s）" % sp)
		_expect(slot >= 1 and slot <= 3, "  格位 1..3（%d）" % slot)
		slots.append(slot)
	_expect(slots.size() == 3 and slots[0] != slots[1] and slots[1] != slots[2]
		and slots[0] != slots[2], "三个格位互不重复", str(slots))


func _check_slots_match_anchors() -> void:
	print("[格位] 药品数 = 药柜精细格位数")
	var anchors: Node = _main.get_node_or_null("Anchors")
	var names: Array[String] = []
	if anchors != null:
		for c in anchors.get_children():
			var n := String(c.name)
			if n.begins_with("CabinetSlot_"):
				names.append(n)
	_expect(names.size() == 3, "main.tscn 有 3 个 CabinetSlot 锚点", str(names))

	var rx: Resource = load(RX_PATH)
	var drugs: Array = rx.get("drugs") if rx != null else []
	_expect(drugs.size() == names.size(), "处方药品数与格位数一致",
		"%d vs %d" % [drugs.size(), names.size()])

	for d: Resource in drugs:
		var slot := int(d.get("cabinet_slot"))
		var key := "CabinetSlot_%d" % slot
		_expect(key in names, "%s 有对应锚点 %s" % [String(d.get("name")), key])


# ---------------------------------------------------------------------- 处方

func _check_prescription() -> void:
	print("[处方] T7.2 Prescription")
	var rx: Resource = load(RX_PATH)
	_expect(rx != null, "可加载 rx_demo.tres")
	if rx == null:
		return
	var pid := String(rx.get("patient_id"))
	_expect(not pid.is_empty(), "患者编号非空（%s）" % pid)
	var drugs: Array = rx.get("drugs")
	_expect(drugs.size() == 3, "包含 3 种药品", str(drugs.size()))
	var all_drug := true
	for d: Resource in drugs:
		if not d.has_method("to_item"):
			all_drug = false
	_expect(all_drug, "列表元素都是 Drug 类型")
	# 数据 → UI 契约的适配必须保真
	var items: Array = rx.call("to_items")
	_expect(items.size() == drugs.size(), "to_items() 条数一致", str(items.size()))
	if items.size() > 0:
		var first: Dictionary = items[0]
		_expect(first.has("name") and first.has("spec"), "to_items() 字段为 name/spec")


# ------------------------------------------------------------------ 文案红线

func _check_redline() -> void:
	print("[文案] 需求 3.4 只录入名称与规格")
	var bad: Array[String] = []
	var texts: Array[String] = []
	for p in DRUG_PATHS:
		var d: Resource = load(p)
		if d == null:
			continue
		for field in ["name", "spec"]:
			var t := String(d.get(field))
			texts.append(t)
			for w in BANNED_WORDS:
				if t.contains(w):
					bad.append("%s ← %s" % [t, w])
	# 数据层不该存在这些字段本身
	for p in DRUG_PATHS:
		var d: Resource = load(p)
		if d == null:
			continue
		for f in ["indication", "dosage", "contraindication"]:
			if d.get(f) != null:
				bad.append("%s 含字段 %s" % [p.get_file(), f])
	_expect(bad.is_empty(), "名称/规格无禁用词、无隐藏字段",
		", ".join(bad) if not bad.is_empty() else "")
	print("        录入内容：%s" % " / ".join(texts))


# ---------------------------------------------------- 数据驱动：改药名即改文案

func _check_data_driven() -> void:
	print("[驱动] 改药名 → 界面文案随之变化（不改代码）")
	var rx: Resource = load(RX_PATH)
	_hud.call("set_prescription_resource", rx)
	# 面板重建行用的是 queue_free，旧行要到下一帧才真正移除，
	# 不等一帧就收集文本会把新旧两批都读进来
	await process_frame
	var before := _collect_texts(_cl.get_node("Body/Items"))
	_expect("阿莫西林胶囊" in before, "初始渲染出资源里的药名")

	# 在内存里模拟一次「检查器里改药名」
	var renamed := "阿莫西林胶囊（改名测试）"
	var rx2 := _make_rx_with_renamed_drug(renamed)
	_hud.call("set_prescription_resource", rx2)
	await process_frame
	var after := _collect_texts(_cl.get_node("Body/Items"))
	_expect(renamed in after, "改名后界面出现新名称（%s）" % renamed)
	_expect(not ("阿莫西林胶囊" in after), "旧名称已消失")
	_expect(int(_cl.call("item_count")) == 3, "改数据不影响条目数",
		str(_cl.call("item_count")))

	# 还原，避免影响后续断言
	_hud.call("set_prescription_resource", rx)
	await process_frame


func _make_rx_with_renamed_drug(new_name: String) -> Resource:
	# 用脚本实例化而不是 load().duplicate()：load 有缓存，
	# duplicate(false) 的数组仍是浅拷贝，改一份会污染原资源。
	var rx_script: Script = load(RX_SCRIPT)
	var drug_script: Script = load(DRUG_SCRIPT)
	var rx: Resource = rx_script.new()
	rx.set("patient_id", "P-TEST-0001")

	var arr: Array = rx.get("drugs")
	# 复制全部 3 条，只改第一条的药名 —— 这样条目数不变，
	# 才能断言「改的是文案，不是结构」
	for i in DRUG_PATHS.size():
		var src: Resource = load(DRUG_PATHS[i])
		var d: Resource = drug_script.new()
		d.set("name", new_name if i == 0 else String(src.get("name")))
		d.set("spec", String(src.get("spec")))
		d.set("cabinet_slot", int(src.get("cabinet_slot")))
		arr.append(d)
	return rx


# -------------------------------------------------------------------- 显示器

func _check_monitor() -> void:
	print("[显示器] 数据同步到屏幕")
	var mon: Node = _main.find_child("MonitorDisplay", true, false)
	_expect(mon != null, "存在 MonitorDisplay")
	if mon == null:
		return
	var rx: Resource = load(RX_PATH)
	var vp: Node = mon.get_node_or_null("Viewport")
	if vp == null:
		_fail += 1
		print("  ✗ 缺少 Viewport")
		return

	# M28：屏幕的数据源是 `Director.prescription`（单一真相），
	# 不再由 `prescription_updated` 直接喂内容 —— 所以这里换掉处方再跳到第 4 步。
	var director: Node = root.get_node_or_null("Director")
	director.call("set_prescription", rx)
	director.call("jump_to", 3, "verify_m7")

	var title: Label = vp.find_child("Title", true, false) as Label
	_expect(title != null and title.text.contains("处方明细"), "屏幕切到处方明细",
		title.text if title != null else "null")

	var rows: Array = vp.call("body_rows")
	_expect(rows.size() == 3, "屏幕列出三味药", str(rows.size()))
	var joined := "\n".join(rows)
	var hit := 0
	for it: Dictionary in rx.call("to_items"):
		if joined.contains(String(it.get("name", ""))) and joined.contains(String(it.get("spec", ""))):
			hit += 1
	_expect(hit == 3, "药名与规格都同步到屏幕", "%d / 3" % hit)

	# 没叫号就没有身份：屏幕不该凭空显示姓名（M23 的「身份随复位清空」在屏幕侧的体现）
	var patient: Label = vp.find_child("Patient", true, false) as Label
	_expect(patient != null and patient.text.is_empty(), "无身份时不显示姓名",
		patient.text if patient != null else "null")


# -------------------------------------------------------------------- helpers

func _collect_texts(n: Node) -> Array[String]:
	var out: Array[String] = []
	if n is Label:
		out.append((n as Label).text)
	for c in n.get_children():
		out.append_array(_collect_texts(c))
	return out


func _expect(ok: bool, label: String, detail: String = "") -> void:
	var suffix := "" if detail == "" else "（%s）" % detail
	if ok:
		print("  ✓ %s%s" % [label, suffix])
	else:
		_fail += 1
		print("  ✗ %s%s" % [label, suffix])
