class_name RxPaperScreen
extends Control
## 纸质清单的视口内容（M24 · T24.2）
##
## 这张 Control 不直接显示在屏幕上，而是挂在 `rx_paper.tscn` 的 SubViewport 里，
## 由 `RxPaper` 把视口纹理贴到一块 0.16 × 0.22 m 的面片上。
##
## **为什么不做 2D 覆盖层**（DESIGN_V3 §2-M24 关键决定一）：
## 2D 面板做不到「纸从窗台飞到桌面、再举到眼前」这三段位移 ——
## 观众只会看到一张卡片闪现，空间关系消失。视口贴图让纸有实体位置，
## 同时文字分辨率与观察距离解耦（贴图是 320×440，近看不会糊）。
##
## 分辨率与字号的关系是算出来的，不是调出来的：
##   纸面 0.16 × 0.22 m，举起时距相机 0.35 m，垂直 FOV 75°、1080p
##   → 屏幕中心 703.8 px/rad；0.22 / 0.35 × 703.8 ≈ 442 px
##   → 视口 440 px 与屏上 442 px 基本 1:1，**视口里的字号就是屏幕上的像素数**。
## 所以正文取 20 px 起（判据 ≥ 18 px），药名 26 px、姓名 28 px。
##
## 文案红线（需求 §3.4）：只印姓名、药名、规格。本文件里**没有**任何
## 用法 / 剂量 / 适应症字段 —— 数据层不给，这里也就无从显示。

## 字号。与 `verify_m24` 的判据一一对应（视口 px ≈ 屏上 px）
const FONT_PATIENT := 28
const FONT_DRUG := 26
const FONT_SPEC := 20

@onready var _rx_no: Label = $Margin/Body/Header/RxNo
@onready var _patient: Label = $Margin/Body/Patient
@onready var _items: VBoxContainer = $Margin/Body/Items

## 已建出的正文标签，顺序 = 患者行 → (药名, 规格) × n。
## 验收要逐行读字号，所以必须留引用而不是重建时丢在树里。
var _lines: Array[Label] = []
var _items_data: Array[Dictionary] = []


func _ready() -> void:
	clear()


## 渲染一张处方单。
##
## paper：`RoundIdentity.to_paper()` 的契约 `{id, name, age}`。
## 注意用的是 **paper.name（纸面名）**，不是系统名 —— 第 5 步的拦截分支
## 就靠「纸上这个名字与屏幕上的名字不一致」成立。
##
## items：`Prescription.to_items()` 的契约 `[{name, spec}, ...]`。
func set_content(paper: Dictionary, items: Array[Dictionary]) -> void:
	clear()
	var pname := String(paper.get("name", ""))
	var age := int(paper.get("age", 0))
	var id := String(paper.get("id", ""))
	_rx_no.text = id if not id.is_empty() else "—"
	_patient.text = pname if age <= 0 else "%s · %d 岁" % [pname, age]
	_items_data = items
	for it in items:
		_add_drug(String(it.get("name", "")), String(it.get("spec", "")))


func _add_drug(drug_name: String, spec: String) -> void:
	var block := VBoxContainer.new()
	block.name = "Drug_%d" % (_items.get_child_count() + 1)
	block.mouse_filter = Control.MOUSE_FILTER_IGNORE
	block.add_theme_constant_override("separation", 2)
	_items.add_child(block)

	var nm := Label.new()
	nm.name = "Name"
	nm.text = drug_name
	nm.mouse_filter = Control.MOUSE_FILTER_IGNORE
	nm.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	nm.add_theme_font_size_override("font_size", FONT_DRUG)
	nm.add_theme_color_override("font_color", Color(0.10, 0.12, 0.13))
	block.add_child(nm)

	var sp := Label.new()
	sp.name = "Spec"
	sp.text = spec
	sp.mouse_filter = Control.MOUSE_FILTER_IGNORE
	sp.add_theme_font_size_override("font_size", FONT_SPEC)
	sp.add_theme_color_override("font_color", Color(0.36, 0.38, 0.40))
	block.add_child(sp)

	_lines.append(nm)
	_lines.append(sp)


func clear() -> void:
	_items_data.clear()
	for c in _items.get_children():
		c.queue_free()
	_lines.clear()
	_patient.text = "—"
	_rx_no.text = "—"


# ------------------------------------------------------------------ 读接口

## 正文行数（患者行 + 每味药两行）。验收 ⑧ 按行取字号。
##
## 刻意**不含**页眉的「处方笺 / 处方号」：那两行是装饰性抬头，
## 判据关心的是「患者与药品信息读不读得清」。
func line_count() -> int:
	var n := 0
	if _patient.text != "—":
		n += 1
	return n + _lines.size()


## 每行字号（视口 px）。顺序与 `line_count()` 一致
func line_font_sizes() -> Array[int]:
	var out: Array[int] = []
	if _patient.text != "—":
		out.append(_patient.get_theme_font_size("font_size"))
	for l in _lines:
		out.append(l.get_theme_font_size("font_size"))
	return out


## 每行文本，供红线扫描（不得出现用法 / 剂量 / 禁忌类字样）
func line_texts() -> Array[String]:
	var out: Array[String] = []
	if _patient.text != "—":
		out.append(_patient.text)
	for l in _lines:
		out.append(l.text)
	return out


## 整张纸的全部可见文字（含抬头与页脚）。红线扫描用它，避免漏掉装饰行
func all_text() -> String:
	var parts: Array[String] = [_rx_no.text, _patient.text]
	for l in _lines:
		parts.append(l.text)
	parts.append(($Margin/Body/Footer as Label).text)
	parts.append(($Margin/Body/Header/Title as Label).text)
	return " ".join(parts)


func patient_text() -> String:
	return _patient.text


func drug_count() -> int:
	return _items_data.size()


func is_empty() -> bool:
	return _items_data.is_empty() and _patient.text == "—"
