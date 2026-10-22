extends Node3D
## 静态医学标识（M18 · M28 增第三块）
##
## 需求 §6.6 / §8：静态贴附物（高警示药品标识 + 用药交代宣教栏 + 右侧墙警示牌），
## **不得成为新的交互点、不得改变空间布局与锚点**。
## 所以这里只有 MeshInstance3D + Label3D，一个碰撞体都没有，
## 也不挂 `Interactable`（挂了就会被射线命中、按 F 弹 toast，等于多一个交互点）。
##
## 为什么在运行时构造而不是写进 main.tscn：
## 标识是「贴在墙上的东西」，位置随墙面走。写成场景里的固定 transform 之后，
## 改一次墙或柜的尺寸就要手工挪一次，而且挪漏了没人会发现（它不参与任何流程）。
## 这里用一张数据表 + 构造，与 M2 的程序化几何同一个思路。
##
## 内容来源：`docs/CONTENT.md` §形似药与标识（与 M13 的文案口径同一处维护）。

## 标识表。字段：id / pos / rot_y / size / bg / title / body / fg
##
## 位置说明：
##   高警示 → 贴在药柜第 3 排右侧柜门上（z 比门面再靠前 1.2 cm，避免 z-fighting）。
##            方案原写「药柜右侧板」，但侧板朝 +X，玩家在正前方看不到，改成柜门。
##   宣教栏 → 左墙内侧（x=-2.942，墙面在 -2.95），朝 +X。
const SIGNS := [
	{
		"id": "high_alert",
		"pos": Vector3(1.08, 1.72, 1.533),
		"rot_y": 180.0,
		"size": Vector2(0.42, 0.26),
		"bg": Color(0.80, 0.64, 0.16),
		"fg": Color(0.10, 0.09, 0.05),
		"title": "高警示药品",
		"body": "请双人核对",
		# M29：5 字标题 × 0.0936 = 0.468 m 会撑出 0.42 m 面板；
		# 48 × 0.0017 = 0.408 m 刚好留 6 mm 边距。实测 32.6 px（1.76 m 处）。
		"title_size": 48,
		"title_px": 0.0017,
		"body_size": 38,
		"body_px": 0.0014,
		"title_dy": 0.055,
		"body_dy": -0.075,
	},
	{
		"id": "education",
		"pos": Vector3(-2.942, 1.52, -0.60),
		"rot_y": 90.0,
		"size": Vector2(1.46, 0.74),
		"bg": Color(0.05, 0.15, 0.18),
		"fg": Color(0.86, 0.93, 0.95),
		"title": "用药交代",
		"body": "餐前还是餐后 · 整粒还是掰开\n有没有过敏 · 有没有在吃别的药\n\n发药不是把药递出去，是教会患者怎么用",
		# M29：标题 52 × 0.0018 = 0.0936 m，3.08 m 处 21.4 px（判据 ≥ 20 px）。
		# 原来 0.0017 时只有 20.0 px，正好压在判据线上，镜头稍有偏移就掉到线下。
		"title_size": 52,
		"title_px": 0.0018,
		"body_size": 38,
		"body_px": 0.0016,
		"title_dy": 0.245,
		"body_dy": -0.06,
	},
	# M28 新增：右侧墙的静态警示牌（需求 §6.6）。
	#
	# 位置镜像左墙的宣教栏：右墙内表面在 x = +3.0，面板中心取 +2.942（留 5.8 cm 缝，
	# 与左墙同一手法 —— 那块墙面上有踢脚与灯槽，贴死会穿模）。
	# 朝向 −90°：面板正面朝 −X，正对药师视点。
	#
	# 文案只一句（需求 §10-1「一句静态提示」），口径与窗口实际动作一致：
	# 药师在窗口做的第一件事就是核对姓名与药名，这句话同时也是「为什么要有第 5 步」的提示。
	# **纯装饰**：无碰撞、不进交互层、不可被射线命中（`verify_m28` 与 `verify_m18` 各有一条断言）。
	{
		"id": "safety_notice",
		"pos": Vector3(2.942, 1.52, -0.60),
		"rot_y": -90.0,
		"size": Vector2(1.20, 0.54),
		"bg": Color(0.12, 0.10, 0.08),
		"fg": Color(0.95, 0.91, 0.82),
		"title": "用药安全",
		"body": "拿药前请核对姓名与药名",
		# 3.08 m 处：标题 0.114 m → 26.0 px，正文 0.0864 m → 19.7 px。
		# 正文字数 11 × 0.0864 = 0.95 m，面板 1.20 m 留 12.5 cm 边距。
		# 第一版是 1.00 × 0.46 / 54 / 44（17.1 px），截图里 3 m 外仍偏小 ——
		# 这块牌是「站在工位抬眼就能读到」，不是「凑近看」。
		"title_size": 60,
		"title_px": 0.0019,
		"body_size": 48,
		"body_px": 0.0018,
		"title_dy": 0.120,
		"body_dy": -0.090,
	},
]

## 面板厚度与文字离面距离。文字必须浮在面板前面，压上去会 z-fighting
const PANEL_T := 0.006
const TEXT_GAP := 0.004


func _ready() -> void:
	for row: Dictionary in SIGNS:
		_build_sign(row)


func _build_sign(row: Dictionary) -> void:
	var root := Node3D.new()
	root.name = String(row["id"])
	root.position = row["pos"] as Vector3
	root.rotation_degrees.y = float(row["rot_y"])
	add_child(root)

	var size: Vector2 = row["size"]
	var panel := MeshInstance3D.new()
	panel.name = "Panel"
	var mesh := BoxMesh.new()
	mesh.size = Vector3(size.x, size.y, PANEL_T)
	panel.mesh = mesh
	var mat := StandardMaterial3D.new()
	mat.albedo_color = row["bg"] as Color
	mat.roughness = 0.85
	mat.metallic = 0.0
	panel.material_override = mat
	root.add_child(panel)

	root.add_child(_make_label("Title", String(row["title"]),
		int(row["title_size"]), float(row["title_px"]), row["fg"] as Color,
		float(row["title_dy"])))
	root.add_child(_make_label("Body", String(row["body"]),
		int(row["body_size"]), float(row["body_px"]), row["fg"] as Color,
		float(row["body_dy"])))


## 3D 文字。字体必须显式赋 `MedFont`（Label3D 默认字体与 UI 不同源，
## 裸机导出可能缺字，见 DESIGN_V2 §5.2-B3）。
##
## 不 billboard：标识是贴在墙上的，跟着相机转就不是「贴」了。
##
## M29：距离场字形。标识距视点约 3 m，标题 52 × 0.0017 = 8.8 cm 在 1080p 上
## 只有 21 px，位图字形在这个尺度下正视发糊（需求 §7.2 点名的三处之一）。
func _make_label(n: String, text: String, font_size: int, pixel: float,
		color: Color, dy: float) -> Label3D:
	var l := Label3D.new()
	l.name = n
	l.text = text
	l.font = MedFont.system_font(500, true)
	l.font_size = font_size
	l.pixel_size = pixel
	l.modulate = color
	l.outline_size = 0
	l.billboard = BaseMaterial3D.BILLBOARD_DISABLED
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	l.position = Vector3(0.0, dy, PANEL_T * 0.5 + TEXT_GAP)
	return l


# ------------------------------------------------------------------ 对外查询

func sign_count() -> int:
	return SIGNS.size()


## 标识的 id 列表（验收按 id 取，不按顺序 —— 顺序会随内容调整而变）
func sign_ids() -> Array[String]:
	var out: Array[String] = []
	for row: Dictionary in SIGNS:
		out.append(String(row["id"]))
	return out


func sign_node(id: String) -> Node3D:
	return get_node_or_null(id) as Node3D


## 某个标识的全部可见文字（标题 + 正文），供验收与红线扫描
func sign_text(id: String) -> String:
	var n: Node3D = sign_node(id)
	if n == null:
		return ""
	var t: Label3D = n.get_node_or_null("Title") as Label3D
	var b: Label3D = n.get_node_or_null("Body") as Label3D
	return "%s\n%s" % [t.text if t != null else "", b.text if b != null else ""]


## 某个标识的最小字高（米）。按 id 取，不要拿全局最小值去算某一块牌：
## 三块牌的观看距离不同（药柜 1.76 m / 右墙 3.08 m），
## 全局最小值属于最远的那块，套到近处的牌上会得出「12 px」这种假失败。
func sign_glyph_min(id: String) -> float:
	for row: Dictionary in SIGNS:
		if String(row["id"]) == id:
			return minf(float(row["title_size"]) * float(row["title_px"]),
				float(row["body_size"]) * float(row["body_px"]))
	return 0.0


## 最小字高（米）= font_size × pixel_size。验收断言「1080p 下可读」用它，
## 而不是断言某个字号 —— 字号与像素尺寸的乘积才是世界尺寸。
func min_glyph_height() -> float:
	var m := 999.0
	for row: Dictionary in SIGNS:
		m = minf(m, float(row["title_size"]) * float(row["title_px"]))
		m = minf(m, float(row["body_size"]) * float(row["body_px"]))
	return m
