extends Node3D
## M26 演练场景：喇叭的两件事
##
## 场景就是正式流程本身（main.tscn）。喇叭在窗台上，两个步骤两个动作：
## 核对不符时劝离、交付前告知用法。本场景把这两步各走一遍，
## 方便手动看「提示文案 / 字幕 / 音效 / 面板」四件事是否对上。
##
## 操作：
##   1  相符轮次 → 核对姓名（喇叭应不可用）
##   2  不符轮次 → 核对姓名（喇叭应可用）
##   3  点喇叭拦截
##   4  跳到交付并点喇叭告知
##   R  复位     P  截图
##
## 命令行：
##   godot --path . res://dev/dev_m26.tscn -- --shot
##     拍「相符时喇叭无提示 / 不符时提示 / 拦截字幕 / 告知面板」四张，然后退出
##
## 判据（DESIGN_V3 §2-M26）：相符时喇叭不出现、不符时一次点击完成拦截、
## 交付时点它只记事实不推进、两种音效可区分。

const SHOT_DIR := "res://dev/shots"

@onready var _station: Node = $Main/Station
@onready var _rig: Node = $Main/CameraRig

var _director: Node
var _shot_mode := false


func _ready() -> void:
	_director = get_node_or_null("/root/Director")
	await get_tree().process_frame
	if "--shot" in OS.get_cmdline_user_args():
		_shot_mode = true
		await _shot_all()
		get_tree().quit()
		return
	print("""
[M26] 喇叭演练
  1 相符轮次 · 2 不符轮次 · 3 拦截 · 4 交付告知
  R 复位 · P 截图
""")


func _unhandled_input(event: InputEvent) -> void:
	if _shot_mode or not (event is InputEventKey):
		return
	var k := event as InputEventKey
	if not k.pressed or k.echo:
		return
	match k.keycode:
		KEY_1:
			await _to_verify(false)
			_face_speaker()
		KEY_2:
			await _to_verify(true)
			_face_speaker()
		KEY_3:
			_press_speaker()
		KEY_4:
			await _to_deliver()
			_face_speaker()
			_press_speaker()
		KEY_R:
			_director.call("reset")
		KEY_P:
			await _capture("manual")
		_:
			pass


# ------------------------------------------------------------------ 流程

func _to_verify(mismatch: bool) -> void:
	_director.call("reset")
	await _wait(0.05)
	_director.call("request", &"call")
	_director.call("debug_set_name_mismatch", mismatch)
	_director.call("request", &"patient_arrived")
	await _wait(0.75)
	_director.call("request", &"receive_rx")
	await _wait(0.6)
	# 清单面板在 TAKE_RX 那一刻被自动展开（调试版才有），到这里再关 ——
	# 在 reset 之后关没用：流程一走进去它又开了
	_close_checklist()


func _to_deliver() -> void:
	await _to_verify(false)
	_director.call("request", &"paper_down")
	await _wait(0.7)
	_director.call("request", &"checkout")
	# M27：扫描打包三段动画
	var t0 := Time.get_ticks_msec()
	while int(_director.get("current_step")) != 7 and Time.get_ticks_msec() - t0 < 4000:
		await get_tree().process_frame


## 取药步会自动展开 Tab 清单面板（调试版才有）。截图里它挡住右侧半张台面，
## 而 M26 要看的是窗台上的喇叭与字幕 —— 手动关掉
func _close_checklist() -> void:
	var hud: Node = $Main/HUD
	if hud == null or not hud.has_method("get_checklist"):
		return
	var cl: Node = hud.call("get_checklist")
	if cl != null and bool(cl.get("visible")):
		cl.call("close")


func _press_speaker() -> void:
	var sp: Node = _station.get_node_or_null("SpeakerHit")
	if sp != null:
		sp.call("execute")


## 把视线对准喇叭（yaw/pitch 都从相机算，不写死角度）
func _face_speaker() -> void:
	var sp: Node3D = _station.get_node_or_null("SpeakerHit") as Node3D
	if sp == null:
		return
	var cam: Camera3D = _rig.call("get_camera")
	var d: Vector3 = sp.global_position - cam.global_position
	_rig.call("set_view_deg", rad_to_deg(atan2(-d.x, -d.z)),
		rad_to_deg(atan2(d.y, Vector2(d.x, d.z).length())))


# ------------------------------------------------------------------ 截图

func _shot_all() -> void:
	print("\n[M26] 逐态截图")

	# 相符：喇叭不可用（提示只有物件名）
	await _to_verify(false)
	_face_speaker()
	await _warmup()
	_report("相符轮次")
	await _capture("speaker_matched")

	# 不符：喇叭可用（提示「按 F · 劝离患者」）
	await _to_verify(true)
	_face_speaker()
	await _warmup()
	_report("不符轮次")
	await _capture("speaker_mismatched")

	# 拦截：按下后 0.3 s —— 字幕在、纸在飞
	_press_speaker()
	await _wait(0.3)
	await _capture("intercept")
	_report("拦截中")

	# 交付：告知用法 → 交代面板 + 广播
	await _wait(2.2)
	await _to_deliver()
	_face_speaker()
	await _warmup()
	_press_speaker()
	await _warmup()
	await _capture("counsel")
	_report("交付告知")


func _capture(tag: String) -> void:
	var abs_dir := ProjectSettings.globalize_path(SHOT_DIR)
	if not DirAccess.dir_exists_absolute(abs_dir):
		DirAccess.make_dir_recursive_absolute(abs_dir)
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	var path := "%s/m26_%s.png" % [SHOT_DIR, tag]
	var err := img.save_png(path)
	print("[M26] 截图 %s → %s" % [tag, "ok" if err == OK else str(err)])


func _report(tag: String) -> void:
	var sp: Node = _station.get_node_or_null("SpeakerHit")
	var hud: Node = $Main/HUD
	var audio: Node = get_node_or_null("/root/AudioCue")
	var rec: RefCounted = _director.call("current_record")
	print("\n[M26] %s · 步骤 %s" % [tag, String(_director.call("step_name"))])
	if sp != null:
		print("  喇叭：可用=%s 提示=%s" % [str(sp.call("is_available")),
			String(sp.call("get_prompt"))])
	print("  字幕：%s" % String(hud.call("subtitle_text")))
	print("  音效：劝离=%d 广播=%d" % [int(audio.call("play_count", &"intercept")),
		int(audio.call("play_count", &"counsel"))])
	print("  事实：intercepted=%s counseled=%s" % [
		str(rec.get("intercepted")), str(rec.get("counseled"))])


func _warmup(frames: int = 10) -> void:
	for i in frames:
		await get_tree().process_frame


func _wait(sec: float) -> void:
	await get_tree().create_timer(sec).timeout
