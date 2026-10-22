extends Node3D
## M12 验收场景：性能采样、降级档与彩排
##
## 这个场景就是正式流程本身（main.tscn）。M12 不改内容，只做三件事：
##   1. 量 —— 在四个典型状态下采帧时间、draw call、三角面、显存
##   2. 降 —— F1/F2/F3 切三档画质（Quality 单例），验证降级真的换回了毫秒
##   3. 排 —— 连跑三轮完整流程，记录每步耗时与异常
##
## 操作：
##   F1 / F2 / F3  全开 / 关景深 / 低配
##   G             自动演示一轮
##   R             复位
##   P             截图
##
## 命令行：
##   --bench      四个状态各采 5 s（自动关 VSync），打印表格后退出
##   --rehearse   连跑 3 轮完整流程，打印每轮耗时与状态快照后退出
##   --shot       截 3 张（全开 / 关景深 / 低配）用于档位对比

const SHOT_DIR := "res://dev/shots"

## 采样参数。预热 1 s 不计入统计：切换视角后的第一帧包含资源重传，
## 混进去会把 min 拉到一个毫无意义的值
const WARMUP := 1.0
const SAMPLE := 5.0

## 四个状态对应演示里最重的四个画面，而不是「随便看几个角度」：
## 待机窗口 = 患者 + 远景虚化；药柜 = 柜体密集几何；
## **核对步 = 清单举起的全屏视口**（V3 新增，320×440 SubViewport 占满画面）；
## 扫描区 = 台面道具 + 药盒 + 纸袋。四个加起来覆盖了全部内容形态。
##
## 第三轮改了两项：原来的「取药步 · 清单展开」是 V2 的 Tab 面板（已转 dev-only），
## 现在最重的是**纸被举到眼前**那一帧；「扫描区」原来靠 `jump_to(6)` 直接把三盒摆好，
## 而 V3 的 6 号步是并发格（告知），扫描归位改由 `checkout_started` 触发 ——
## 继续用旧编号会测到一帧空桌面。
const STATES: Array[Dictionary] = [
	{"name": "待机 · 窗口（含患者）", "setup": "idle_window", "yaw": 0.0, "pitch": -4.0},
	{"name": "转身 · 药柜（九盒）", "setup": "cabinet", "yaw": 180.0, "pitch": -4.0},
	{"name": "核对 · 清单举起", "setup": "verify", "yaw": 0.0, "pitch": -2.0},
	{"name": "扫描区 · 三盒归位", "setup": "scan", "yaw": -40.0, "pitch": -22.0},
]

@onready var _main: Node3D = $Main
@onready var _rig: Node = $Main/CameraRig
@onready var _it: Node = $Main/Interactor
@onready var _station: Node = $Main/Station
@onready var _stage: Node = $Main/PatientStage
@onready var _hud: Node = $Main/HUD

var _dbg: Label
var _busy := false

## 采样状态
var _sampling := false
var _state := 0
var _t := 0.0
var _frames := 0
var _min_fps := 99999.0
var _sum_ms := 0.0
var _max_ms := 0.0
var _rows: Array[Dictionary] = []


func _ready() -> void:
	_dbg = _make_debug_hud()
	var args := OS.get_cmdline_user_args()
	if "--bench" in args:
		await _bench_all()
		get_tree().quit()
	elif "--tiers" in args:
		await _tier_bench()
		get_tree().quit()
	elif "--rehearse" in args:
		await _rehearse(3)
		get_tree().quit()
	elif "--shot" in args:
		await _shot_all()
		get_tree().quit()


func _process(delta: float) -> void:
	_update_dbg()
	if _sampling:
		_sample_tick(delta)


func _unhandled_input(event: InputEvent) -> void:
	if not (event is InputEventKey) or not event.pressed or event.echo:
		return
	match (event as InputEventKey).keycode:
		KEY_G:
			if not _busy:
				_auto_round()
		KEY_R:
			Director.reset()
		KEY_P:
			await _capture_one("manual")


# ------------------------------------------------------------ T12.1 性能采样

func _bench_all() -> void:
	# 关 VSync：不关的话所有档位都会被锁在 60 fps，测出来全是 16.67 ms
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	print("=== M12 性能采样（%s）===" % _gpu_name())
	print("分辨率 %dx%d / 渲染器 %s" % [
		DisplayServer.window_get_size().x, DisplayServer.window_get_size().y,
		ProjectSettings.get_setting("rendering/renderer/rendering_method", "?")])

	for i in STATES.size():
		await _prepare_state(i)
		await _sample_once(STATES[i]["name"])

	_print_bench_table()
	_write_bench_markdown()


## 让场景进入第 i 个典型状态，并把视角摆到该看的位置
func _prepare_state(i: int) -> void:
	var st: Dictionary = STATES[i]
	Director.reset()
	await _frames_wait(3)

	match String(st["setup"]):
		"idle_window":
			# 患者必须在场：待机窗口状态如果没人，测的就不是最重的那一帧
			_stage.call("debug_spawn", 0)
			for f in 400:
				if bool(_stage.call("is_arrived")):
					break
				await get_tree().process_frame
		"cabinet":
			pass
		"verify":
			# 纸的出现与移动都由 `step_changed` 驱动：
			# ARRIVE 让它落到窗台，VERIFY_ID 让它飞到桌面。少跳一步就取不到纸
			Director.jump_to(2, "bench")
			await get_tree().create_timer(0.7).timeout
			Director.jump_to(4, "bench")
			await get_tree().create_timer(0.7).timeout
			var paper: Node = _station.get_node_or_null("RxPaper")
			if paper != null:
				paper.call("lift")
			# 举起是一段 0.35 s 的飞行动画，等它停稳再采样
			await get_tree().create_timer(0.7).timeout
		"scan":
			Director.jump_to(5, "bench")
			await _frames_wait(4)
			# V3 的扫描归位由 `checkout_started` 触发，而且只搬「已取」的盒子 ——
			# 不先取三盒，扫描区就是一张空桌面
			for b in _station.call("drug_boxes"):
				b.call("execute")
				await get_tree().process_frame
			await get_tree().create_timer(0.5).timeout
			Director.request(&"checkout")
			# place 0.40 + scan 0.50：取到「三盒在扫描区排开」那一帧
			await get_tree().create_timer(1.05).timeout

	_rig.call("set_view_deg", float(st["yaw"]), float(st["pitch"]))
	await _frames_wait(6)

	# 打一行「实际摆到了哪个状态」：采样数字再好看，摆错画面也是白测。
	# 第三轮改状态时就是靠这行发现「jump_to(6) 在 V3 里是并发格」
	var paper: Node = _station.get_node_or_null("RxPaper")
	print("[BENCH] 准备 %s：步=%s 纸=%s 药盒=%d" % [
		st["name"], Director.step_name(),
		String(paper.call("state_name")) if paper != null else "?",
		(_station.call("drug_boxes") as Array).size()])


func _sample_once(label: String) -> void:
	_reset_sample()
	_sampling = true
	var t0 := _t
	# 预热与采样都按模拟时间推进：headless 与真实窗口的 delta 不同，
	# 但同一台机器上两者一致，横向比较仍然成立
	while _t - t0 < WARMUP + SAMPLE:
		await get_tree().process_frame
	_sampling = false

	var draw := int(Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME))
	var prim := int(Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME))
	var objs := int(Performance.get_monitor(Performance.RENDER_TOTAL_OBJECTS_IN_FRAME))
	var vram := float(Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED)) / 1048576.0
	var avg_ms := _sum_ms / maxf(float(_frames), 1.0)

	_rows.append({
		"name": label, "avg_ms": avg_ms, "max_ms": _max_ms, "min_fps": _min_fps,
		"draw": draw, "prim": prim, "objs": objs, "vram": vram,
	})
	print("[BENCH] %-22s %6.2f ms (%3.0f fps)  最差 %6.2f ms  draw %4d  prim %7d  显存 %5.1f MB"
		% [label, avg_ms, 1000.0 / maxf(avg_ms, 0.001), _max_ms, draw, prim, vram])


func _reset_sample() -> void:
	_t = 0.0
	_frames = 0
	_min_fps = 99999.0
	_sum_ms = 0.0
	_max_ms = 0.0


func _sample_tick(delta: float) -> void:
	_t += delta
	# 预热窗口内只累计时间，不统计帧
	if _t <= WARMUP:
		return
	_frames += 1
	var ms := delta * 1000.0
	_sum_ms += ms
	_max_ms = maxf(_max_ms, ms)
	_min_fps = minf(_min_fps, 1000.0 / maxf(delta, 0.00001))


func _print_bench_table() -> void:
	print("\n| 状态 | 平均帧时间 | 平均 fps | 最差帧 | draw call | 三角面 | 显存 |")
	print("|---|---|---|---|---|---|---|")
	for r: Dictionary in _rows:
		print("| %s | %.2f ms | %.0f | %.2f ms | %d | %d | %.1f MB |" % [
			r["name"], r["avg_ms"], 1000.0 / maxf(float(r["avg_ms"]), 0.001),
			r["max_ms"], r["draw"], r["prim"], r["vram"]])


## 把结果写成 markdown 片段，供 docs/PERF.md 直接引用（避免手抄出错）
func _write_bench_markdown() -> void:
	var path := "res://dev/shots/m12_bench.md"
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return
	f.store_line("<!-- 由 dev_m12.gd --bench 生成，勿手改 -->")
	f.store_line("")
	f.store_line("| 状态 | 平均帧时间 | 平均 fps | 最差帧 | draw call | 三角面 | 显存 |")
	f.store_line("|---|---|---|---|---|---|---|")
	for r: Dictionary in _rows:
		f.store_line("| %s | %.2f ms | %.0f | %.2f ms | %d | %d | %.1f MB |" % [
			r["name"], r["avg_ms"], 1000.0 / maxf(float(r["avg_ms"]), 0.001),
			r["max_ms"], r["draw"], r["prim"], r["vram"]])
	f.close()
	print("[M12] 结果已写入 %s" % path)


func _gpu_name() -> String:
	return String(RenderingServer.get_video_adapter_name())


# ------------------------------------------------------ T12.2 三档降级实测

## 同一个画面（待机·窗口，最重的一帧）切三档，量每档换回多少毫秒。
##
## 这一项的意义不是「证明降级有效」——它当然有效。意义是**知道每档值多少钱**：
## 现场只掉 3 ms 就切到低配，等于白丢观感。有了这张表才知道该切哪一档。
func _tier_bench() -> void:
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	print("=== M12 降级档实测（%s）===" % _gpu_name())
	await _prepare_state(0)

	_rows.clear()
	for t in [Quality.Tier.FULL, Quality.Tier.NO_DOF, Quality.Tier.LOW]:
		Quality.apply(t)
		await _frames_wait(10)
		await _sample_once(Quality.tier_name(t))
	Quality.apply(Quality.Tier.FULL)

	_print_bench_table()
	var full := float(_rows[0]["avg_ms"]) if _rows.size() > 0 else 0.0
	for i in range(1, _rows.size()):
		var ms := float(_rows[i]["avg_ms"])
		print("[档位] %s 比全开省 %.2f ms（%.0f%%）" % [
			_rows[i]["name"], full - ms, (full - ms) / maxf(full, 0.001) * 100.0])


# ---------------------------------------------------------- T12.5 三轮彩排

## 连跑 3 轮完整流程，全程走真实 F 链路（与演示时完全一致）。
##
## 三轮的意义不是「多跑几次」，是**验证复位彻底**：单人项目现场翻车
## 90% 出在第二轮 —— 上一轮的药盒还在扫描区、清单还勾着、患者没走。
## 每一轮结束都拍一份状态快照，三轮必须完全一致。
func _rehearse(rounds: int) -> void:
	print("=== M12 彩排：连跑 %d 轮 ===" % rounds)
	var snaps: Array[Dictionary] = []
	var total_t := 0.0

	for r in rounds:
		var t0 := Time.get_ticks_msec()
		var ok := await _one_round(r + 1)
		var dt := float(Time.get_ticks_msec() - t0) / 1000.0
		total_t += dt
		snaps.append(_snapshot())
		print("[彩排] 第 %d 轮 %s，耗时 %.1f s，快照 %s" % [
			r + 1, "通过" if ok else "失败", dt, str(snaps[r])])

	var same := true
	for i in range(1, snaps.size()):
		if snaps[i] != snaps[0]:
			same = false
			print("[彩排] ✗ 第 %d 轮快照与第 1 轮不一致：%s vs %s" % [
				i + 1, str(snaps[i]), str(snaps[0])])
	print("[彩排] 三轮快照一致：%s" % ("是" if same else "否"))
	print("[彩排] 总耗时 %.1f s，平均每轮 %.1f s" % [total_t, total_t / float(rounds)])


## 一轮 = 8 步 + 回到待机。返回是否所有步骤都按预期到达。
##
## 每一步都**必须**执行到，不能写成 `ok = ok and await _act(...)` ——
## `and` 会短路，一旦某一步失败，后面的动作全部被跳过，彩排就变成了「只跑前两步」。
## 第一版就是这么写的，三轮全停在取药步。
func _one_round(n: int) -> bool:
	Director.reset()
	await _frames_wait(2)
	var bad := 0
	var cl: Node = _hud.call("get_checklist")

	await _act("CallPanelHit")
	if not await _wait_step(2, 900):
		bad += 1
	await _press_paper()   # 取清单
	await _press_paper()   # 举起清单（不推进）
	await _press_paper()   # 放下清单 → 取药
	if int(Director.current_step) != 3:
		bad += 1
	await _act("ScannerHit")
	if int(Director.current_step) != 4:
		bad += 1

	# 取药三步不改变步骤（勾满才推进），所以判据是清单勾选数
	for b in _station.call("drug_boxes"):
		if is_instance_valid(b):
			await _aim_and_press((b as Node3D).global_position)
	if int(cl.call("checked_count")) != 3:
		bad += 1
	if not await _wait_step(5, 300):
		bad += 1

	await _act("ScanAreaHit")
	if int(Director.current_step) != 6:
		bad += 1
	await _act("ScannerHit")
	if int(Director.current_step) != 7:
		bad += 1
	await _act("DeliveryHit")
	if not await _wait_step(0, 900):
		bad += 1

	if bad > 0:
		print("[彩排] 第 %d 轮有 %d 处不符合预期（停在「%s」，清单 %d/%d）" % [
			n, bad, Director.step_name(), int(cl.call("checked_count")), int(cl.call("item_count"))])
	return bad == 0


## 一轮结束时的状态快照。用字典而不是字符串，方便直接比对。
func _snapshot() -> Dictionary:
	var boxes_in_cabinet := 0
	var slot_positions: Array[float] = []
	for b in _station.call("drug_boxes"):
		if not is_instance_valid(b):
			continue
		var slot: int = int((b.get("drug") as Resource).get("cabinet_slot"))
		var anchor := _anchor("CabinetSlot_%d" % slot)
		var d := (b as Node3D).global_position.distance_to(anchor)
		slot_positions.append(snappedf(d, 0.01))
		if d < 0.08:
			boxes_in_cabinet += 1
	return {
		"step": int(Director.current_step),
		"boxes": int((_station.call("drug_boxes") as Array).size()),
		"in_cabinet": boxes_in_cabinet,
		"slot_offsets": slot_positions,
		"checked": int(_hud.call("get_checklist").call("checked_count")),
		"items": int(_hud.call("get_checklist").call("item_count")),
		"patient": int(_stage.call("actor_count")),
		"rings": int(_station.call("pulse_count")),
	}


# ------------------------------------------------------------- 自动演示

func _auto_round() -> void:
	_busy = true
	await _one_round(0)
	_busy = false


## 纸质清单的按键（M24）：取清单 → 举起 → 放下，三个子态各按一次。
## 必须走 `Input.parse_input_event`（真实视口分发）：
## 举起态下纸在自己的 `_input()` 里消费 F，直接调 InputRouter 绕过了那一步
func _press_paper() -> void:
	var n: Node3D = _station.get_node_or_null("RxPaperHit") as Node3D
	if n == null:
		return
	var cam: Camera3D = _rig.call("get_camera")
	var d: Vector3 = n.global_position - cam.global_position
	_rig.call("set_view_deg", rad_to_deg(atan2(-d.x, -d.z)),
		rad_to_deg(atan2(d.y, Vector2(d.x, d.z).length())))
	await get_tree().physics_frame
	for i in 10:
		await get_tree().process_frame
	_it.call("refresh")
	_it.call("reset_guard")
	var e := InputEventKey.new()
	e.keycode = KEY_F
	e.physical_keycode = KEY_F
	e.device = -1
	e.pressed = true
	Input.parse_input_event(e)
	await get_tree().physics_frame
	await get_tree().process_frame


func _act(n: String) -> bool:
	var node: Node3D = _station.get_node_or_null(n) as Node3D
	if node == null:
		return false
	return await _aim_and_press(node.global_position)


func _aim_and_press(pos: Vector3) -> bool:
	var before := int(Director.current_step)
	var cam: Camera3D = _rig.call("get_camera")
	var d: Vector3 = pos - cam.global_position
	_rig.call("set_view_deg", rad_to_deg(atan2(-d.x, -d.z)),
		rad_to_deg(atan2(d.y, Vector2(d.x, d.z).length())))
	await get_tree().physics_frame
	_it.call("refresh")
	_it.call("reset_guard")

	var e := InputEventKey.new()
	e.keycode = KEY_F
	e.physical_keycode = KEY_F
	e.device = -1
	e.pressed = true
	InputRouter.call("_input", e)
	await get_tree().physics_frame
	return int(Director.current_step) != before


func _wait_step(target: int, max_frames: int) -> bool:
	var n := 0
	while int(Director.current_step) != target and n < max_frames:
		await get_tree().process_frame
		n += 1
	return int(Director.current_step) == target


func _frames_wait(n: int) -> void:
	for i in n:
		await get_tree().process_frame


# ------------------------------------------------------------------ 调试面板

func _make_debug_hud() -> Label:
	var layer := CanvasLayer.new()
	layer.name = "DebugHUD"
	layer.layer = 30
	add_child(layer)

	var panel := ColorRect.new()
	panel.color = Color(0.0, 0.0, 0.0, 0.5)
	panel.position = Vector2(20, 92)
	panel.size = Vector2(470, 200)
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.add_child(panel)

	var lbl := Label.new()
	lbl.position = Vector2(34, 104)
	lbl.size = Vector2(450, 182)
	lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.add_child(lbl)
	return lbl


func _update_dbg() -> void:
	if _dbg == null:
		return
	var d := Quality.describe()
	_dbg.text = "M12 性能与降级自检\n\n" \
		+ "档位：%s    fps %.0f    %.2f ms\n" % [
			Quality.tier_name(), Engine.get_frames_per_second(),
			1000.0 / maxf(Engine.get_frames_per_second(), 1.0)] \
		+ "draw %d / 三角面 %d / 显存 %.0f MB\n" % [
			int(Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME)),
			int(Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME)),
			float(Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED)) / 1048576.0] \
		+ "DOF %s  Glow %s  SSAO %s  筒灯投影 %d\n" % [
			"开" if d["dof"] else "关", "开" if d["glow"] else "关",
			"开" if d["ssao"] else "关", int(d["downlight_shadows"])] \
		+ "步骤：%s\n\n" % Director.step_name() \
		+ "F1 全开  F2 关景深  F3 低配  G 演示  R 复位  P 截图"


# ---------------------------------------------------------------------- 截图

func _shot_all() -> void:
	# 三个档位在同一机位对比：只差画质，差在哪一眼能看出来
	_stage.call("debug_spawn", 0)
	for f in 400:
		if bool(_stage.call("is_arrived")):
			break
		await get_tree().process_frame
	_rig.call("set_view_deg", 0.0, -4.0)
	await _frames_wait(8)

	for t in [Quality.Tier.FULL, Quality.Tier.NO_DOF, Quality.Tier.LOW]:
		Quality.apply(t)
		await _frames_wait(8)
		await _capture_one("tier_%d" % (int(t) + 1))
	Quality.apply(Quality.Tier.FULL)


func _capture_one(tag: String) -> void:
	var abs_dir := ProjectSettings.globalize_path(SHOT_DIR)
	if not DirAccess.dir_exists_absolute(abs_dir):
		DirAccess.make_dir_recursive_absolute(abs_dir)
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	var path := "%s/m12_%s.png" % [SHOT_DIR, tag]
	var err := img.save_png(path)
	print("[M12] 截图 %s err=%d" % [path, err])


func _anchor(n: String) -> Vector3:
	var m: Node3D = _main.get_node_or_null("Anchors/" + n) as Node3D
	return m.global_position if m != null else Vector3.ZERO
