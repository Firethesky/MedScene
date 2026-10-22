extends SubViewport
## 显示器屏幕内容（M6 建立 · M28 重写为 8 态表）
##
## 需求 §7.1 给的是「每一步屏幕上该显示什么」的**表**，不是一个三态开关。
## 所以这里的主结构是一张 8 行表 `STATES`，渲染只有一条路径：`_render(step)`。
## V2 的三种内容标识（idle / prescription / checkout）在同一张表里各占一行，
## 但它们只覆盖了 8 步中的 3 步 —— 第 3、5、7 步在 V2 里根本没有内容，
## 表现是「叫号后屏幕仍停在等待患者」（需求 §7.1 点名的缺陷）。
##
## 触发源是 `EventBus.step_changed`，不是 `screen_content_changed`：
## 后者只剩「扫描成功」的语义（`audio_cue` 用它响 beep），内容归步骤管。
## 两条通道分开之后，「屏幕内容与步骤不同步」在结构上不可能发生。
##
## 数据一律**现读** `Director.identity` / `Director.prescription`（与 M17 的叫号面板同一条约定）：
## 身份在进入 CALL 时掷、在 `round_reset` 时清空，缓存一份副本必然出现
## 「复位后屏幕上还挂着上一位患者」。
##
## 分辨率约束（M28 前置计算，见 DESIGN_V3 §2-M28）：
## 屏幕面片 0.50 × 0.27 m，距视点约 1.17 m，1080p / 垂直 FOV 75° 下
## 屏幕只占 **约 163 px 高**（12.28 px/°，不是 1080/75 = 14.4）。
## 视口 768 × 416 → 缩放比 0.391，因此正文 `font_size` 必须 ≥ 36 才能保证屏上 ≥ 14 px。
## 这一条是算出来的，不是调出来的：V2 的 M17 就因为把 1.03 m 估成 0.5 m 返工过一次。

## 8 态表（REQUIREMENTS_V3 §7.1 逐条落地）。
##
## 字段：
##   id       内部标识，验收与 dev 场景按它取
##   step     Director.Step 的整数值
##   title    主标题（屏幕最大的一行）
##   patient  patient 行的取值方式：none / name / name_age
##   body     正文区：none / items（三味药名 + 规格）/ counsel（三条交代标题）
##   status   页脚状态行
const STATES := [
	{
		"id": "idle", "step": 0,
		"title": "等待患者",
		"patient": "none",
		"body": "none",
		"status": "请叫号 · 对准叫号面板按 F",
	},
	{
		"id": "calling", "step": 1,
		"title": "正在呼叫",
		"patient": "name",
		"body": "none",
		"status": "请患者到窗口",
	},
	{
		"id": "arrived", "step": 2,
		"title": "患者已就位",
		"patient": "name_age",
		"body": "none",
		"status": "请取窗台上的清单",
	},
	{
		"id": "rx", "step": 3,
		"title": "处方明细",
		"patient": "name",
		"body": "items",
		"status": "已接单 · 请取药",
	},
	{
		"id": "verify", "step": 4,
		"title": "处方明细",
		"patient": "name",
		"body": "items",
		"status": "请核对患者身份",
	},
	{
		"id": "picking", "step": 5,
		"title": "处方明细",
		"patient": "name",
		"body": "items",
		"status": "取药中",
	},
	{
		"id": "counsel", "step": 6,
		"title": "用药交代",
		"patient": "name",
		"body": "counsel",
		"status": "请向患者交代用法",
	},
	{
		"id": "done", "step": 7,
		"title": "发药完成",
		"patient": "name",
		# 第 7、8 步并发（Director.CONCURRENT）：屏幕一屏容纳两态 ——
		# 正文是第 7 步的三条交代标题，页脚是第 8 步的「请取药」。
		# 写成纯第 8 步会让第 7 步的内容永远没有落点（它从来不是 current）。
		"body": "counsel",
		"status": "请取药",
	},
]

## 用药交代的三条标题（需求 §7.1 第 7 步「用药交代摘要（三条标题）」）。
##
## 与左墙宣教栏同一组口径（docs/CONTENT.md §标识）：问的是三个问题，不是三条结论。
## 不写具体药名与剂量 —— 那是交代面板（M19）的事，屏幕只是「讲到哪三件事」的提纲。
const COUNSEL_TITLES: Array[String] = ["餐前还是餐后", "整粒还是掰开", "有没有过敏"]

## 字号（视口像素）。屏上像素 = 本值 × 0.391（见文件头）。
const FS_HEADER := 16
const FS_TITLE := 44
const FS_PATIENT := 38
const FS_BODY := 36
const FS_STATUS := 36

## 正文行的最小字号。验收用 `min_body_font()` 换算屏上像素
const BODY_FONTS: Array[int] = [FS_BODY]

const COLOR_DIM := Color(0.60, 0.66, 0.74)
const COLOR_ACCENT := Color(0.31, 0.70, 0.77)
const COLOR_OK := Color(0.46, 0.80, 0.58)
const COLOR_SPEC := Color(0.70, 0.76, 0.82)

@onready var _title: Label = $Root/Pad/VBox/Title
@onready var _patient: Label = $Root/Pad/VBox/Patient
@onready var _items: VBoxContainer = $Root/Pad/VBox/Items
@onready var _counsel: VBoxContainer = $Root/Pad/VBox/Counsel
@onready var _status: Label = $Root/Pad/VBox/Status

var _state := "idle"


func _ready() -> void:
	EventBus.step_changed.connect(_on_step_changed)
	EventBus.round_identity_ready.connect(_on_identity_ready)
	EventBus.prescription_updated.connect(_on_prescription_updated)
	EventBus.round_reset.connect(_render_current)
	_render_current()


func _on_step_changed(_step: int, _payload: Dictionary) -> void:
	# 步骤是唯一的内容来源：`_render_current()` 现读 Director.current_step
	_render_current()


func _on_identity_ready(_identity: Variant) -> void:
	# 身份在 CALL 的 enter hook 里掷，早于 step_changed —— 这里重绘一次，
	# 让「正在呼叫 + 姓名」在同一步内就带上名字（不依赖下一帧）
	_render_current()


func _on_prescription_updated(_rx: Variant) -> void:
	_render_current()


# ------------------------------------------------------------------ 渲染

func _render_current() -> void:
	_render(int(Director.current_step))


## 按步骤渲染。这是本文件唯一的写屏入口 —— 8 个状态共用一个函数，
## 不会出现「某个状态漏了清空上一步的正文」。
func _render(step: int) -> void:
	var row := state_for_step(step)
	_state = String(row["id"])

	_title.text = String(row["title"])
	_patient.text = _patient_text(String(row["patient"]))
	_patient.visible = not _patient.text.is_empty()

	_clear(_items)
	_clear(_counsel)
	match String(row["body"]):
		"items":
			for it: Dictionary in _rx_items():
				_items.add_child(_make_item_row(String(it.get("name", "")),
					String(it.get("spec", ""))))
		"counsel":
			for t: String in COUNSEL_TITLES:
				_counsel.add_child(_make_counsel_row(t))
		_:
			pass
	_items.visible = _items.get_child_count() > 0
	_counsel.visible = _counsel.get_child_count() > 0

	_status.text = String(row["status"])
	_status.add_theme_color_override("font_color", _status_color(String(row["id"])))


func _status_color(id: String) -> Color:
	match id:
		"idle":
			return COLOR_DIM
		"done":
			return COLOR_OK
		_:
			return COLOR_ACCENT


func _patient_text(kind: String) -> String:
	var rid: RoundIdentity = Director.identity
	if kind == "none" or rid == null or not rid.is_valid():
		return ""
	if kind == "name_age":
		return "%s · %d 岁" % [rid.name, rid.age]
	return rid.name


## 处方条目。**只取名称与规格** —— 文案红线（需求 §3.4）对显示器同样有效，
## 它出现在玩家正前方，比清单更容易被追问。
func _rx_items() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var rx: Prescription = Director.prescription
	if rx == null:
		return out
	for it: Dictionary in rx.to_items():
		out.append(it)
	return out


func _make_item_row(drug_name: String, spec: String) -> HBoxContainer:
	var hb := HBoxContainer.new()
	hb.add_theme_constant_override("separation", 10)

	var nm := Label.new()
	nm.text = drug_name
	nm.add_theme_font_size_override("font_size", FS_BODY)
	nm.add_theme_color_override("font_color", Color(0.88, 0.92, 0.95))
	nm.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hb.add_child(nm)

	var sp := Label.new()
	sp.text = spec
	sp.add_theme_font_size_override("font_size", FS_BODY)
	sp.add_theme_color_override("font_color", COLOR_SPEC)
	sp.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	hb.add_child(sp)
	return hb


func _make_counsel_row(text: String) -> HBoxContainer:
	var hb := HBoxContainer.new()
	hb.add_theme_constant_override("separation", 10)

	var dot := Label.new()
	dot.text = "·"
	dot.add_theme_font_size_override("font_size", FS_BODY)
	dot.add_theme_color_override("font_color", COLOR_ACCENT)
	hb.add_child(dot)

	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", FS_BODY)
	l.add_theme_color_override("font_color", Color(0.88, 0.92, 0.95))
	hb.add_child(l)
	return hb


func _clear(box: Node) -> void:
	for c in box.get_children():
		box.remove_child(c)
		c.queue_free()


# ------------------------------------------------------------------ 对外查询

## 当前状态 id
func state_id() -> String:
	return _state


## 8 态表（验收逐条比对需求 §7.1）
func state_table() -> Array:
	return STATES


## 某一步对应的表行。越界时退回第 1 态（不返回空字典：
## 空字典会让调用方在 `.get("title")` 上崩，而不是显示「等待患者」）
func state_for_step(step: int) -> Dictionary:
	for row: Dictionary in STATES:
		if int(row["step"]) == step:
			return row
	return STATES[0]


func state_ids() -> Array[String]:
	var out: Array[String] = []
	for row: Dictionary in STATES:
		out.append(String(row["id"]))
	return out


func title_text() -> String:
	return _title.text


func patient_text() -> String:
	return _patient.text


func status_text() -> String:
	return _status.text


## 正文区的可见行（药名/规格 或 三条交代标题），按渲染顺序
func body_rows() -> Array[String]:
	var out: Array[String] = []
	for box: Node in [_items, _counsel]:
		if not (box as CanvasItem).visible:
			continue
		for c in box.get_children():
			var parts: Array[String] = []
			for l in c.get_children():
				if l is Label:
					parts.append((l as Label).text)
			out.append(" ".join(parts))
	return out


## 屏幕上全部可见文字，供验收做红线扫描与「不显示已取数量」的反向断言
func all_text() -> String:
	var lines: Array[String] = [_title.text, _patient.text, _status.text]
	lines.append_array(body_rows())
	return "\n".join(lines)


## 正文最小字号（视口像素）。屏上像素 = 本值 × 视口到面片的缩放比
func min_body_font() -> int:
	var m := 999
	for f: int in BODY_FONTS:
		m = mini(m, f)
	return m


## 内容最小高度（视口像素）。验收用它证明「没有溢出视口」——
## 溢出在 3D 屏上表现为文字被裁掉，而截图里很容易被当成「字太小」
func content_min_height() -> float:
	var vbox: VBoxContainer = $Root/Pad/VBox
	return vbox.get_combined_minimum_size().y
