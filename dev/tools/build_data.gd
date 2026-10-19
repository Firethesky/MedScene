extends SceneTree
## M7 数据生成器（T7.3）
##
## 为什么用脚本生成 .tres：
##   Array[Drug] 这类「脚本类资源 + 类型化数组」的序列化格式手写极易出错
##   （写错不报错，只是在加载时得到空数组）。用 ResourceSaver 生成一次，
##   之后这些 .tres 就是普通资源，在检查器里改药名即可，不需要再跑本脚本。
##
## ⚠️ 重跑会覆盖 resources/data/ 下同名文件的编辑结果。
##    数据定稿后只在检查器里改，或改本文件的 DRUGS 表再跑一次。
##
## 用法：
##   godot --headless --path . --import          # 首次：先让 class_name 进类缓存
##   godot --headless --path . --script res://dev/tools/build_data.gd

const OUT_DIR := "res://resources/data"
const RX_PATH := "res://resources/data/rx_demo.tres"

## 3 组真实常见药名 + 规格。
## 需求 3.4：只写名称与规格。这里**不设**适应症、用法、禁忌字段 ——
## 数据里没有的东西，界面不可能漏出来。
const DRUGS: Array[Dictionary] = [
	{"file": "drug_amoxicillin.tres", "name": "阿莫西林胶囊", "spec": "0.25g × 24 粒", "slot": 1},
	{"file": "drug_ibuprofen.tres", "name": "布洛芬缓释胶囊", "spec": "0.3g × 20 粒", "slot": 2},
	{"file": "drug_omeprazole.tres", "name": "奥美拉唑肠溶胶囊", "spec": "20mg × 14 粒", "slot": 3},
]

const PATIENT_ID := "P-20261020-01"


func _initialize() -> void:
	var paths: Array[String] = []
	for spec: Dictionary in DRUGS:
		var drug := Drug.new()
		drug.resource_name = String(spec["name"])
		drug.name = String(spec["name"])
		drug.spec = String(spec["spec"])
		drug.cabinet_slot = int(spec["slot"])
		var path := "%s/%s" % [OUT_DIR, spec["file"]]
		var err := ResourceSaver.save(drug, path)
		print("[data] 保存 %s err=%d" % [path, err])
		paths.append(path)

	var rx := Prescription.new()
	rx.resource_name = PATIENT_ID
	rx.patient_id = PATIENT_ID
	for p in paths:
		var d: Drug = load(p) as Drug
		if d == null:
			push_error("[data] 无法回读 %s" % p)
			continue
		rx.drugs.append(d)
	var rx_err := ResourceSaver.save(rx, RX_PATH)
	print("[data] 保存 %s err=%d（%d 种药品）" % [RX_PATH, rx_err, rx.drug_count()])
	quit(0 if rx_err == OK else 1)
