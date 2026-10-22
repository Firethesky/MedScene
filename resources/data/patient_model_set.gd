class_name PatientModelSet
extends Resource
## 7 个患者角色的接入表（M30）
##
## **顺序是契约**：下标与 `NamePool.model_bands` 一一对应 —— 第 0 个是老年女性，
## 对应「60–80 岁」那一档（A7 定案：年龄按模型给带）。
## 因此这张表**不是** rig 节点顺序（rig_CharRoot005 才是老年），
## 改顺序要同时改 `name_pool.tres` 的 `model_bands`，否则年龄会串到别的角色身上。
##
## 为什么不直接用 `Array[Resource]`：`@export var models: Array[PatientModel]`
## 在编辑器里能直接新建/展开每条记录，而裸 Resource 数组只能拖资源文件。

## 7 条记录。不含 `little_boy_B`（身高 0.99 m，与 1.00 m 台面、1.20 m 视点不匹配）
@export var models: Array[PatientModel] = []


func count() -> int:
	return models.size()


## 按下标取记录。越界回落到第 0 条而不是返回 null ——
## 掷点用的上界来自 `NamePool`，两边数量不一致时宁可重复一个角色，
## 也不要让整轮流程因为「演员没有模型」而停在 CALL。
func model_at(index: int) -> PatientModel:
	if models.is_empty():
		return null
	return models[posmod(index, models.size())]


func ids() -> Array[String]:
	var out: Array[String] = []
	for m in models:
		out.append(m.id)
	return out


## 按角色名取下标（验收与调试用）。找不到返回 -1
func index_of(id: String) -> int:
	for i in models.size():
		if models[i] != null and models[i].id == id:
			return i
	return -1


## 数据是否够用：非空、每条都有效、身高都在需求区间内（1.55–1.85 m）
func is_valid() -> bool:
	if models.is_empty():
		return false
	for m in models:
		if m == null or not m.is_valid():
			return false
	return true
