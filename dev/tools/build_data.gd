extends SceneTree
## M7 + M13 数据生成器（T7.3 / T13.2 / T13.3 / T13.4）
##
## 为什么用脚本生成 .tres：
##   `Array[Drug]` / `Array[MedicationCounsel]` 这类「脚本类资源 + 类型化数组」
##   的序列化格式手写极易出错（写错不报错，只是在加载时得到空数组）。
##   用 ResourceSaver 生成一次，之后这些 .tres 就是普通资源，
##   在检查器里改文案即可，不需要再跑本脚本。
##
## ⚠️ 重跑会覆盖 resources/data/ 下同名文件的编辑结果（含 counsel 与规则表）。
##    数据定稿后只在检查器里改，或改本文件的 COUNSELS / RULES 表再跑一次。
##
## 生成顺序不能乱：counsel → drug（引用 counsel）→ rx（引用 drug）→ rules。
## 反过来做，`Drug.counsel` 会写成空引用，而 ResourceSaver 不会报错 ——
## 只会得到一个「能加载、但交代面板是空的」资源，属于最难查的一类。
##
## 用法：
##   godot --headless --path . --import          # 首次：先让 class_name 进类缓存
##   godot --headless --path . --script res://dev/tools/build_data.gd

const OUT_DIR := "res://resources/data"
const COUNSEL_DIR := "res://resources/data/counsel"
const RX_PATH := "res://resources/data/rx_demo.tres"
const RULES_PATH := "res://resources/data/review_rules.tres"
const NAME_POOL_PATH := "res://resources/data/name_pool.tres"

## 姓名池（M23）。姓 × 名 = 192 种组合；单字姓、两字名为主。
##
## 名字选的是「看起来像真实患者」的常见名，不选有梗的、不选生僻字 ——
## 生僻字在裸机导出时可能落到字体回退链之外，显示成方框。
const SURNAMES := [
	"王", "李", "张", "刘", "陈", "杨", "赵", "黄", "周", "吴", "徐", "孙",
]
const GIVEN_NAMES := [
	"志远", "建国", "秀英", "桂芳", "伟", "敏", "静", "磊",
	"洋", "婷", "强", "霞", "军", "丽", "涛", "娟",
]

## 年龄带（A7 定案：按模型给带，不是完全独立随机）。
##
## 7 个模型对应 low_poly_people 的 7 个角色；下标 0 取老年带，其余 18–65。
## M30 量出角色后，这里只改 `label`，顺序必须与 `patient_models.tres` 一致。
## 顺序与 `resources/data/patient_models.tres` **一一对应**（M30 起 label 写角色名）。
## 第 0 条必须是老年：`Director.roll_identity()` 用 `model_index` 取年龄带，
## 两个表的顺序错位会让 25 岁的人长着一张 70 岁的脸。
const MODEL_BANDS := [
	{"label": "elder_Female_A", "age_min": 60, "age_max": 80},
	{"label": "casual_Female_G", "age_min": 18, "age_max": 65},
	{"label": "casual_Female_K", "age_min": 18, "age_max": 65},
	{"label": "casual_Male_G", "age_min": 18, "age_max": 65},
	{"label": "casual_Male_K", "age_min": 18, "age_max": 65},
	{"label": "Doctor_Male_B", "age_min": 18, "age_max": 65},
	{"label": "police_Female_A", "age_min": 18, "age_max": 65},
]

## 3 组真实常见药名 + 规格。
## 需求 3.4：只写名称与规格。这里**不设**适应症、用法、禁忌字段 ——
## 数据里没有的东西，界面不可能漏出来。用法在 COUNSELS 表里，另立资源。
const DRUGS: Array[Dictionary] = [
	{"file": "drug_amoxicillin.tres", "name": "阿莫西林胶囊", "spec": "0.25g × 24 粒", "slot": 1,
		"decoy_name": "阿莫西林胶囊", "decoy_spec": "0.5g × 12 粒",
		"decoy2_name": "阿莫西林颗粒", "decoy2_spec": "0.125g × 24 袋",
		"counsel": "counsel_amoxicillin.tres"},
	{"file": "drug_ibuprofen.tres", "name": "布洛芬缓释胶囊", "spec": "0.3g × 20 粒", "slot": 2,
		"decoy_name": "布洛芬缓释胶囊", "decoy_spec": "0.4g × 12 粒",
		"decoy2_name": "布洛芬混悬液", "decoy2_spec": "儿童 · 100ml",
		"counsel": "counsel_ibuprofen.tres"},
	{"file": "drug_omeprazole.tres", "name": "奥美拉唑肠溶胶囊", "spec": "20mg × 14 粒", "slot": 3,
		"decoy_name": "奥美拉唑肠溶胶囊", "decoy_spec": "10mg × 28 粒",
		"decoy2_name": "奥美拉唑镁肠溶片", "decoy2_spec": "20mg × 7 片",
		"counsel": "counsel_omeprazole.tres"},
]

## 用药交代（M13 · T13.1/T13.4）。
##
## 文案口径：说明书级、面向非专业观众、每条 ≤ 40 字。
## `source` 只写到「《药品说明书》【栏目】」，不写厂家与版本年份 ——
## 本项目没有拿到某一版纸质说明书，写死版本号等于编造。
## 逐条出处与措辞理由见 docs/CONTENT.md。
const COUNSELS: Array[Dictionary] = [
	{
		"file": "counsel_omeprazole.tres",
		"code": "C-OM-01",
		"source": "《奥美拉唑肠溶胶囊说明书》【用法用量】【注意事项】",
		"points": [
			"早餐前 30–60 分钟服用",
			"整粒吞服，不可咀嚼或压碎（肠溶胶囊）",
		],
	},
	{
		"file": "counsel_ibuprofen.tres",
		"code": "C-IB-02",
		"source": "《布洛芬缓释胶囊说明书》【用法用量】【注意事项】",
		"points": [
			"餐后服用，避免空腹，减少胃部刺激",
			"缓释胶囊不可掰开或嚼碎，须整粒吞服",
		],
	},
	{
		"file": "counsel_amoxicillin.tres",
		"code": "C-AM-03",
		"source": "《阿莫西林胶囊说明书》【禁忌】【注意事项】",
		"points": [
			"用药前确认青霉素类药物过敏史，过敏者禁用",
			"按处方疗程服完，不要症状好转就自行停药",
		],
	},
]

## 复盘规则（M13 建立 · M32 改为六项三色）。
##
## 六条的顺序就是复盘页的显示顺序（需求 §5.1 的表格顺序）。
## **没有 `kind` / `fact_key` 了**：V3 取消灰色条目，判定在 `ReviewRule.evaluate()`
## 里按 id 分派。这里只写文案 —— 文案与判定分家，改措辞不用碰判定逻辑。
##
## `correct_action` 只在非绿条目展开。绿条目展开「正确做法」等于告诉玩家
## 「你刚做对的事该怎么做」，读起来像啰嗦。
const RULES: Array[Dictionary] = [
	{
		"id": "identity_match",
		"title": "患者身份是否相符",
		"correct_action": "核对纸面姓名与系统姓名。不符时点喇叭劝离患者，不要发药。",
	},
	{
		"id": "id_checked",
		"title": "是否核对了患者姓名",
		"correct_action": "拿起窗台上的清单、举到眼前，逐字比对姓名与年龄。",
	},
	{
		"id": "drug_name_checked",
		"title": "是否核对了药品名",
		"correct_action": "取药前把准星停在每一盒上：同名不同规格、不同剂型是主要风险点。",
	},
	{
		"id": "wrong_drug",
		"title": "取药是否正确",
		"correct_action": "形似药与真药并排摆放。取错可以放回柜台，步骤条不会倒退。",
	},
	{
		"id": "missing_drug",
		"title": "药品是否齐全",
		"correct_action": "处方三味药各取一盒。系统不数数，缺药只能在复盘里看出来。",
	},
	{
		"id": "counsel",
		"title": "是否告知用法",
		"correct_action": "点喇叭告知用法：奥美拉唑餐前整粒、布洛芬餐后不可掰开、阿莫西林先问过敏史。",
	},
]

const PATIENT_ID := "P-20261020-01"
## M17：身份信息。姓名是虚构的，年龄与三种药（成人常用剂量）不冲突
## 姓名与年龄已移交 `RoundIdentity`（M23），处方不再持有身份字段。


func _initialize() -> void:
	var err := OK
	err = maxi(err, _build_counsels())
	err = maxi(err, _build_drugs())
	err = maxi(err, _build_rx())
	err = maxi(err, _build_rules())
	err = maxi(err, _build_name_pool())
	quit(0 if err == OK else 1)


# ------------------------------------------------------------------ counsel

func _build_counsels() -> int:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(COUNSEL_DIR))
	var err := OK
	for spec: Dictionary in COUNSELS:
		var c := MedicationCounsel.new()
		c.resource_name = String(spec["code"])
		c.code = String(spec["code"])
		c.source = String(spec["source"])
		var pts: Array[String] = []
		for p: String in spec["points"]:
			pts.append(p)
		c.points = pts
		var path := "%s/%s" % [COUNSEL_DIR, spec["file"]]
		var e := ResourceSaver.save(c, path)
		print("[content] 保存 %s err=%d（%d 条）" % [path, e, pts.size()])
		if e != OK:
			err = e
	return err


# --------------------------------------------------------------------- drug

func _build_drugs() -> int:
	var err := OK
	for spec: Dictionary in DRUGS:
		var drug := Drug.new()
		drug.resource_name = String(spec["name"])
		drug.name = String(spec["name"])
		drug.spec = String(spec["spec"])
		# M18 形似药：同通用名、不同剂型或规格，摆在旁边当「本来可以拿错」的证据
		drug.decoy_name = String(spec.get("decoy_name", ""))
		drug.decoy_spec = String(spec.get("decoy_spec", ""))
		# M29：第二盒形似药。每味药一个同名不同规格 + 一个不同剂型，
		# 让「只看药名」和「只看剂型」两种偷懒都挑不对（见 docs/CONTENT.md §11）。
		drug.decoy2_name = String(spec.get("decoy2_name", ""))
		drug.decoy2_spec = String(spec.get("decoy2_spec", ""))
		drug.cabinet_slot = int(spec["slot"])

		# 引用必须先落盘再 load：直接塞内存对象也能存，但 .tres 里会变成
		# 内联子资源（sub_resource），改一处文案要动 drug_*.tres，
		# 「数据可 diff、可独立编辑」就没了。
		var cpath := "%s/%s" % [COUNSEL_DIR, spec["counsel"]]
		var counsel: MedicationCounsel = load(cpath) as MedicationCounsel
		if counsel == null:
			push_error("[content] 无法回读 %s" % cpath)
			err = ERR_FILE_NOT_FOUND
		else:
			drug.counsel = counsel

		var path := "%s/%s" % [OUT_DIR, spec["file"]]
		var e := ResourceSaver.save(drug, path)
		print("[content] 保存 %s err=%d（counsel=%s）" % [
			path, e, counsel.code if counsel != null else "null"])
		if e != OK:
			err = e
	return err


# ----------------------------------------------------------------------- rx

func _build_rx() -> int:
	var rx := Prescription.new()
	rx.resource_name = PATIENT_ID
	rx.patient_id = PATIENT_ID
	# M17：身份信息随处方一起落盘，不写在 UI 里 ——
	# 换一位患者只改数据，面板与验收都不用动
	# 姓名与年龄不再写进处方（M23）：身份由 RoundIdentity 每轮掷出，
	# 处方只保留编号与药品清单。
	for spec: Dictionary in DRUGS:
		var p := "%s/%s" % [OUT_DIR, spec["file"]]
		var d: Drug = load(p) as Drug
		if d == null:
			push_error("[content] 无法回读 %s" % p)
			return ERR_FILE_NOT_FOUND
		rx.drugs.append(d)
	var err := ResourceSaver.save(rx, RX_PATH)
	print("[content] 保存 %s err=%d（%d 种药品，交代齐全=%s）" % [
		RX_PATH, err, rx.drug_count(), str(rx.counsels_complete())])
	return err


# ---------------------------------------------------------------- name pool

func _build_name_pool() -> int:
	var pool := NamePool.new()
	pool.resource_name = "name_pool"
	pool.surnames = PackedStringArray(SURNAMES)
	pool.given_names = PackedStringArray(GIVEN_NAMES)
	pool.model_bands = []
	for b: Dictionary in MODEL_BANDS:
		pool.model_bands.append(b.duplicate())
	var err := ResourceSaver.save(pool, NAME_POOL_PATH)
	print("[content] 保存 %s err=%d（姓 %d × 名 %d，年龄带 %d 档）" % [
		NAME_POOL_PATH, err, pool.surnames.size(), pool.given_names.size(),
		pool.model_bands.size()])
	return err


# -------------------------------------------------------------------- rules

func _build_rules() -> int:
	var set := ReviewRuleSet.new()
	set.resource_name = "review_rules"
	for spec: Dictionary in RULES:
		var r := ReviewRule.new()
		r.resource_name = String(spec["id"])
		r.id = String(spec["id"])
		r.title = String(spec["title"])
		r.correct_action = String(spec["correct_action"])
		set.rules.append(r)
	var err := ResourceSaver.save(set, RULES_PATH)
	print("[content] 保存 %s err=%d（%d 条三色规则）" % [RULES_PATH, err, set.rules.size()])
	return err
