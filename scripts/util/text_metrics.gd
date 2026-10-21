class_name TextMetrics
extends RefCounted
## 3D 文字的屏幕可读性度量（M29）
##
## 存在的理由：M29 的判据是「字高 ≥ 18 px」「偏航 ±10° 内清晰度不下降」，
## 而这两条都不能靠肉眼看截图来判 —— 1094×600 的窗口截图与 1080p 投影不是一回事，
## 「看起来还行」在答辩现场会变成「后排看不清」。
##
## 所以这里把两件事变成可复现的数：
##   1. 解析法：世界字高 → 屏幕像素数（只依赖相机参数，headless 也能算）
##   2. 图像法：从截图里量出实际的字高与梯度能量（需要渲染，dev_m29 用）
##
## ⚠️ 一个容易算错的地方（M29 诊断时实测到的）：
##   垂直 FOV 75°、1080p 时，屏幕中心每度只有 **12.28 px**，不是 1080/75 = 14.4 px。
##   14.4 是「线性视角」的近似，只在 FOV 很小时成立；75° 广角下中心像素密度
##   要按 540 / tan(fov/2) 算。按 14.4 算会把字高**高估 17%**，
##   于是一个只有 10.5 px 的字会被算成 12.3 px —— 刚好跨过「能读」的心理门槛。

## 屏幕中心处「每米对应多少像素」。
## d：相机到目标的距离（米）；fov_deg：垂直 FOV；viewport_h：渲染高度（像素）
static func px_per_meter(d: float, fov_deg: float, viewport_h: int) -> float:
	if d <= 0.0:
		return 0.0
	return float(viewport_h) / (2.0 * d * tan(deg_to_rad(fov_deg) * 0.5))


## 屏幕中心处「每度对应多少像素」。用于把角度换算成像素，
## 与 px_per_meter 是同一条公式的两种写法。
static func px_per_degree(fov_deg: float, viewport_h: int) -> float:
	return (float(viewport_h) * 0.5) / tan(deg_to_rad(fov_deg) * 0.5) * (PI / 180.0)


## 字的世界高度（米）。Label3D 的物理尺寸只由这两个数的乘积决定，
## 与 font_size 单独是多少无关 —— 所以「把 font_size 调大」如果不改 pixel_size，
## 字会真的变大，而不是变清晰。M29 的 H1/H3 两组实验就是在拆这两个变量。
static func glyph_world_height(label: Label3D) -> float:
	return float(label.font_size) * label.pixel_size


## 解析法：某个 Label3D 在给定相机/视口下的字高像素数。
## 距离取标签自身位置到相机的直线距离（不做透视校正 —— 字高在 1.3 m 处
## 的透视差异远小于 1%，而校正会让判据难以复述）。
static func projected_glyph_px(label: Label3D, cam: Camera3D, viewport_h: int) -> float:
	var d := cam.global_position.distance_to(label.global_position)
	return glyph_world_height(label) * px_per_meter(d, cam.fov, viewport_h)


## 标签在屏幕上的投影矩形（像素）。图像法量字高时用它限定扫描范围，
## 否则会把色条、盒体边缘、背景一起算进「文字行」。
##
## 用 AABB 的 8 个角投影而不是中心点 + 尺寸：标签可以带旋转（药盒标签转 180°），
## 只按中心点算会把宽高弄反。
static func screen_rect(label: Label3D, cam: Camera3D) -> Rect2:
	var box := label.get_aabb()
	var xf := label.global_transform
	var lo := Vector2(INF, INF)
	var hi := Vector2(-INF, -INF)
	var behind := 0
	for i in 8:
		var wp: Vector3 = xf * box.get_endpoint(i)
		if cam.is_position_behind(wp):
			behind += 1
			continue
		var sp := cam.unproject_position(wp)
		lo = Vector2(minf(lo.x, sp.x), minf(lo.y, sp.y))
		hi = Vector2(maxf(hi.x, sp.x), maxf(hi.y, sp.y))
	if behind == 8 or lo.x > hi.x:
		return Rect2()
	return Rect2(lo, hi - lo)


## 标签文字的紧凑投影框（像素）：只含字形本身，不含行距、内边距与背景。
##
## 为什么不用 `screen_rect`（AABB 投影）：AABB 把行距与字体上下留白都算进去，
## 两行标签的框会向下多出 4–6 mm，落进盒体外的暗背景里 ——
## 那几行「全暗」的像素会被 `dark_row_bands` 当成文字行，
## 于是量出的「字高」其实是「字 + 背景」的整块高度（实测 29.7 px vs 真实 18 px）。
##
## 这里按字体度量反推：宽度 = 最长行宽，高度 = 行数 × 字高（em）。
## 汉字是方块字，em 框就是字的视觉边界，误差在 1 px 以内。
## line ≥ 0 时只取该行的框。多行标签必须逐行量：
## 两行的行距只有 4 mm（≈2 px），`dark_row_bands` 会把两行粘成一段，
## 量出的「字高」是整块高度（实测 22.5 px，而单行是 10.3 px）。
static func text_rect(label: Label3D, cam: Camera3D, viewport_h: int,
		line: int = -1) -> Rect2:
	var lines := label.text.split("\n").size()
	var w := text_width_m(label)
	var h := glyph_world_height(label) * float(lines)
	var anchor_pos := label.global_position
	if line >= 0 and lines > 1:
		var adv := (label.font.get_height(label.font_size) + label.line_spacing) \
			* label.pixel_size
		var dy := (float(lines - 1) * 0.5 - float(line)) * adv
		anchor_pos += label.global_transform.basis.y.normalized() * dy
		h = glyph_world_height(label)
	var d := cam.global_position.distance_to(anchor_pos)
	var ppm := px_per_meter(d, cam.fov, viewport_h)
	var center := cam.unproject_position(anchor_pos)
	var size := Vector2(maxf(w * ppm, 2.0), maxf(h * ppm, 2.0))
	return Rect2(center - size * 0.5, size)


## 把矩形夹到图像内，并留出 1 px 边距（梯度计算要读邻居）
static func clamp_rect(rect: Rect2, img_size: Vector2i) -> Rect2i:
	var x0 := clampi(int(floor(rect.position.x)), 0, img_size.x - 1)
	var y0 := clampi(int(floor(rect.position.y)), 0, img_size.y - 1)
	var x1 := clampi(int(ceil(rect.end.x)), x0 + 1, img_size.x - 1)
	var y1 := clampi(int(ceil(rect.end.y)), y0 + 1, img_size.y - 1)
	return Rect2i(x0, y0, x1 - x0, y1 - y0)


# ------------------------------------------------------------------ 图像法

## 亮度（Rec.709 权重）。文字判定只看明暗，不看色相 —— 药盒标签是深灰字 + 浅灰盒，
## 三个色条是饱和色，用亮度能一次分开。
static func luminance(c: Color) -> float:
	return 0.2126 * c.r + 0.7152 * c.g + 0.0722 * c.b


## 从截图里找出「文字行」：逐行统计暗像素个数，超过 min_count 的行算文字行，
## 相邻文字行合并成一段。返回每段的 (起始 y, 高度)。
##
## 为什么要按段返回而不是直接返回总高度：药盒标签是两行（药名 + 规格），
## 两行之间的行距会被算进总高度，量出来的不是字高而是「两行块的块高」。
## 段高才是单行字高。
static func dark_row_bands(img: Image, rect: Rect2i, threshold: float = 0.45,
		min_count: int = 3) -> Array[Vector2i]:
	var bands: Array[Vector2i] = []
	if rect.size.x <= 0 or rect.size.y <= 0:
		return bands
	var run_start := -1
	for y in range(rect.position.y, rect.position.y + rect.size.y):
		var dark := 0
		for x in range(rect.position.x, rect.position.x + rect.size.x):
			if luminance(img.get_pixel(x, y)) < threshold:
				dark += 1
				if dark >= min_count:
					break
		var is_text := dark >= min_count
		if is_text and run_start < 0:
			run_start = y
		elif not is_text and run_start >= 0:
			bands.append(Vector2i(run_start, y - run_start))
			run_start = -1
	if run_start >= 0:
		bands.append(Vector2i(run_start, rect.position.y + rect.size.y - run_start))
	return bands


## 单行字高（像素）。
##
## 先丢掉「明显不是字行」的段：盒体下沿、阴影、色条边缘会在扫描框里留下
## 3–5 px 的细段（实测 yaw 0° 时有 (468,17)(488,18)(513,4) 三段，
## 最短段 4 px 被当成字高，得出「4 px」这种荒谬结论）。
## 判据取「不低于最高段 60%」的段，再取其中最高的一段 —— 真正的字行高度稳定，
## 而两行文字被抗锯齿粘连时会合成一个偏高的段，取最高会高估。
## 折中：粘连只发生在行距 < 2 px 时，而本项目行距 ≥ 4 mm（≈2 px），不会粘连。
static func glyph_band_px(bands: Array[Vector2i]) -> int:
	if bands.is_empty():
		return 0
	var tallest := 0
	for b: Vector2i in bands:
		tallest = maxi(tallest, b.y)
	var floor_h := int(float(tallest) * 0.6)
	var best := 0
	for b: Vector2i in bands:
		if b.y >= floor_h:
			best = maxi(best, b.y)
	return best


## 梯度能量：矩形内相邻像素亮度差的平均值。字越锐利，边缘越陡，值越大。
## 用相对值（同一场景、同一机位、只改一个变量）判「清晰度有没有下降」，
## 不做绝对阈值 —— 绝对阈值会被曝光、材质、背景纹理带偏。
static func sharpness(img: Image, rect: Rect2i) -> float:
	if rect.size.x < 3 or rect.size.y < 3:
		return 0.0
	var sum := 0.0
	var n := 0
	for y in range(rect.position.y, rect.position.y + rect.size.y):
		for x in range(rect.position.x, rect.position.x + rect.size.x):
			var c := luminance(img.get_pixel(x, y))
			var rx := luminance(img.get_pixel(x + 1, y))
			var dy := luminance(img.get_pixel(x, y + 1))
			sum += absf(rx - c) + absf(dy - c)
			n += 2
	return sum / float(maxi(n, 1))


## 文本在屏幕上的宽度（米）。取最长的一行 —— 折行后的药名两行不等长，
## 盒宽约束由最长行决定。
##
## 用字体自身的 `get_string_size` 而不是「字数 × 字号」：汉字是等宽的，
## 但规格行里的 `0.25g × 24 粒` 混了 ASCII 与空格，按字数算会高估 40%。
static func text_width_m(label: Label3D, text: String = "") -> float:
	var t := text if not text.is_empty() else label.text
	var f := label.font
	if f == null:
		return 0.0
	var longest := 0.0
	for line: String in t.split("\n"):
		var sz := f.get_string_size(line, HORIZONTAL_ALIGNMENT_LEFT, -1, label.font_size)
		longest = maxf(longest, sz.x * label.pixel_size)
	return longest


## 把一次测量的全部结论打成一列，供 dev_m29 与 measure_text 共用。
## 返回 Dictionary 而不是直接 print：调用方决定写到 HUD 还是文件。
static func describe(label: Label3D, cam: Camera3D, viewport_h: int) -> Dictionary:
	return {
		"text": label.text.replace("\n", " / "),
		"font_size": label.font_size,
		"pixel_size": label.pixel_size,
		"world_h_mm": glyph_world_height(label) * 1000.0,
		"distance_m": cam.global_position.distance_to(label.global_position),
		"px": projected_glyph_px(label, cam, viewport_h),
		"msdf": bool(label.font.get("multichannel_signed_distance_field")),
		"gap_mm": 0.0,
	}
