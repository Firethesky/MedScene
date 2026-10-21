class_name NamePool
extends Resource
## 姓名池与年龄带（M23 · T23.1）
##
## 为什么姓名不进 `Prescription`：处方是「这一单要发什么药」，身份是「这一轮是谁」。
## 第三轮每轮独立掷一次身份（需求 §4.1），静态 `.tres` 承载不了随机；
## 把它放在处方上，换处方就等于换人 —— 而实际上处方与患者是两条独立的轴。
##
## 为什么姓名拆成「姓 + 名」两个池而不是一张全名表：
## 全名表 12 条只能出 12 种组合，观众看到第三轮就会认出来；
## 拆成 12 × 16 之后有 192 种，而且「姓王的人多」这种真实分布也更容易表达。

## 姓氏池。单字姓，按常见度大致排序（前几个出现频率更高 —— 但这里用均匀抽样，
## 排序只是为了让「前几个」在人工抽查时更像真实名单）。
@export var surnames: PackedStringArray = PackedStringArray()

## 名字池（不含姓）。两字为主：单字名在 40 px 的屏上会显得空。
@export var given_names: PackedStringArray = PackedStringArray()

## 年龄带，与模型下标一一对应。
##
## A7 定案：**年龄按模型给带**（老年 60–80，其余 18–65），不是完全独立随机 ——
## 老年模型配 25 岁会让观众出戏。这是对需求 §7.3「年龄随机」的收窄，
## 交付时需要口头说明（DESIGN_V3 §6 第 8 条）。
##
## 每个元素：{"label": String, "age_min": int, "age_max": int}
## M30 接入 7 个 gltf 角色后，`label` 换成角色名，顺序与 `patient_models.tres` 一致。
@export var model_bands: Array[Dictionary] = []


## 模型数量（= 年龄带数量）。掷点时用它做上界。
func model_count() -> int:
	return model_bands.size()


## 某个模型的年龄带（越界时回落到最后一档，不抛错 ——
## 数据补一半时宁可显示一个合理年龄，也不要让整轮掷点崩掉）
func band_of(model_index: int) -> Dictionary:
	if model_bands.is_empty():
		return {"label": "", "age_min": 18, "age_max": 65}
	return model_bands[clampi(model_index, 0, model_bands.size() - 1)]


## 数据是否够用：两个池都非空、年龄带非空。
## `verify_m23` 与 `Director.roll_identity()` 都看这一条。
func is_valid() -> bool:
	return surnames.size() > 0 and given_names.size() > 0 and model_bands.size() > 0
