extends SceneTree
## M29 度量工具：从截图里量字高与清晰度，或把一块区域放大后另存
##
## 为什么不放在场景里：判定「字糊不糊」必须能对**已经拍好的图**重复做，
## 而不是每次重新渲染 —— 渲染一帧受窗口尺寸、驱动、抗锯齿设置影响，
## 同一个参数在两次运行里可能给出不同结论。
##
## 用法（headless 即可，不需要渲染）：
##   量一块区域：
##     godot --headless --path . --script res://dev/tools/measure_text.gd -- \
##       --png res://dev/shots/m29_legacy.png --rect 860,420,180,140
##   放大另存（看字形的锯齿 / 粘连）：
##     ... --png ... --rect 860,420,180,140 --scale 4 --out res://dev/shots/crop.png
##   两张图对比清晰度（同一机位、只改一个变量的对照实验）：
##     ... --png a.png --rect ... --vs b.png
##
## 输出：文字行的段数与每段高度（像素）、归一到 1080p 的字高、梯度能量。
## 「字高」取最短的那一段 —— 两行文字之间的行距不算字高。

const TextMetricsLib := preload("res://scripts/util/text_metrics.gd")


func _initialize() -> void:
	var args := _parse(OS.get_cmdline_user_args())
	if not args.has("png"):
		print("用法：--png <路径> --rect x,y,w,h [--scale N --out 路径] [--vs 另一张]")
		quit(1)
		return

	var path := String(args["png"])
	var img := Image.load_from_file(ProjectSettings.globalize_path(path))
	if img == null:
		# 导出/编辑器环境下 res:// 可以直接 load
		var tex := load(path) as Texture2D
		if tex != null:
			img = tex.get_image()
	if img == null:
		print("无法读取 %s" % path)
		quit(1)
		return

	var rect := _rect(String(args.get("rect", "")), img.get_size())
	var bands := TextMetricsLib.dark_row_bands(img, rect)
	var scale := 1080.0 / float(img.get_height())
	var sharp := TextMetricsLib.sharpness(img, rect)

	print("图像 %s  %dx%d" % [path, img.get_width(), img.get_height()])
	print("扫描框 %s（夹到图像内）" % str(rect))
	print("文字行段：%s" % str(bands))
	print("单行字高：%d px（%.1f px @1080p）" % [
		TextMetricsLib.glyph_band_px(bands), float(TextMetricsLib.glyph_band_px(bands)) * scale])
	print("梯度能量：%.4f" % sharp)

	if args.has("vs"):
		var other := Image.load_from_file(ProjectSettings.globalize_path(String(args["vs"])))
		if other != null:
			var s2 := TextMetricsLib.sharpness(other, rect)
			print("对照 %s 梯度 %.4f  比值 %.3f" % [
				String(args["vs"]), s2, sharp / maxf(s2, 0.000001)])

	if args.has("out"):
		var crop := img.get_region(rect)
		var k := int(args.get("scale", "1"))
		if k > 1:
			crop.resize(crop.get_width() * k, crop.get_height() * k,
				Image.INTERPOLATE_NEAREST)
		var err := crop.save_png(String(args["out"]))
		print("已写出 %s（%d×，err=%d）" % [String(args["out"]), k, err])
	quit(0)


func _parse(argv: PackedStringArray) -> Dictionary:
	var out := {}
	var i := 0
	while i < argv.size():
		var a := argv[i]
		if a.begins_with("--"):
			var key := a.substr(2)
			var val := argv[i + 1] if i + 1 < argv.size() and not argv[i + 1].begins_with("--") else ""
			out[key] = val
			i += 1 if val == "" else 2
		else:
			i += 1
	return out


func _rect(spec: String, img_size: Vector2i) -> Rect2i:
	if spec.is_empty():
		return Rect2i(0, 0, img_size.x, img_size.y)
	var parts := spec.split(",")
	if parts.size() != 4:
		return Rect2i(0, 0, img_size.x, img_size.y)
	return TextMetricsLib.clamp_rect(Rect2(float(parts[0]), float(parts[1]),
		float(parts[2]), float(parts[3])), img_size)
