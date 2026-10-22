extends Node3D
## M20 验收场景：音效
##
## 场景就是正式流程本身（main.tscn）。音频没有「画面」可看，
## 所以这个场景的价值在**人工试听**：逐个触发四个音效，确认音色与音量
## 在讲解环境下不抢戏。自动断言在 `dev/tools/verify_m20.gd`。
##
## 操作：
##   1–8  直接落到某一步（进入叫号步会响 call）
##   K    手动触发 call（叫号）
##   L    手动触发 beep（扫描成功）
##   M    手动触发 place（落位）
##   N    手动触发 deliver（交付完成）
##   TAB  **按顺序试听下一条**（M31 起 13 条，面板上显示当前是哪条）
##   F4   静音开关
##   P    截图（只为记录 HUD 上的静音提示）

const SHOT_DIR := "res://dev/shots"

@onready var _main: Node3D = $Main

var _dbg: Label
## M31：试听游标。13 条一条一条过，比「给每条绑一个键」更好按 ——
## 键位已经用掉 1–8 与 K/L/M/N，再塞 7 个键会记不住
var _cue_index := 0


func _ready() -> void:
	_dbg = _make_debug_hud()
	if "--shot" in OS.get_cmdline_user_args():
		await _shot_all()
		get_tree().quit()


func _process(_delta: float) -> void:
	_update_dbg()


func _unhandled_input(event: InputEvent) -> void:
	if not (event is InputEventKey) or not event.pressed or event.echo:
		return
	var k := event as InputEventKey
	match k.keycode:
		KEY_1, KEY_2, KEY_3, KEY_4, KEY_5, KEY_6, KEY_7, KEY_8:
			Director.jump_to(k.keycode - KEY_1, "dev_m20")
		KEY_K:
			AudioCue.play(&"call")
		KEY_L:
			AudioCue.play(&"beep")
		KEY_M:
			AudioCue.play(&"place")
		KEY_N:
			AudioCue.play(&"deliver")
		KEY_TAB:
			_next_cue()
		KEY_P:
			await _capture_one("manual")


## 试听下一条。面板上同时显示序号与 id —— 只听声音分不清是哪条时，
## 至少知道刚才放的是哪个文件
func _next_cue() -> void:
	var ids: Array = AudioCue.cue_ids()
	if ids.is_empty():
		return
	_cue_index = (_cue_index + 1) % ids.size()
	AudioCue.play(ids[_cue_index])


# ------------------------------------------------------------------ 调试面板

func _make_debug_hud() -> Label:
	var layer := CanvasLayer.new()
	layer.name = "DebugHUD"
	layer.layer = 30
	add_child(layer)

	var panel := ColorRect.new()
	panel.color = Color(0.0, 0.0, 0.0, 0.45)
	panel.position = Vector2(20, 92)
	panel.size = Vector2(470, 210)
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.add_child(panel)

	var lbl := Label.new()
	lbl.position = Vector2(34, 104)
	lbl.size = Vector2(450, 190)
	lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.add_child(lbl)
	return lbl


func _update_dbg() -> void:
	if _dbg == null:
		return
	var ids: Array = AudioCue.cue_ids()
	var cur := String(ids[_cue_index]) if not ids.is_empty() else "—"
	_dbg.text = "音效自检（M20 → M31：%d 条）\n\n" % ids.size() \
		+ "步骤：%s\n" % Director.step_name() \
		+ "call %d  beep %d  place %d  deliver %d\n" % [
			AudioCue.play_count(&"call"), AudioCue.play_count(&"beep"),
			AudioCue.play_count(&"place"), AudioCue.play_count(&"deliver")] \
		+ "step %d  pick %d  pack %d  paper %d\n" % [
			AudioCue.play_count(&"step"), AudioCue.play_count(&"pick"),
			AudioCue.play_count(&"pack"),
			AudioCue.play_count(&"paper_place") + AudioCue.play_count(&"paper_fly")
			+ AudioCue.play_count(&"paper_lift")] \
		+ "总计 %d 次    静音：%s\n" % [
			AudioCue.total_plays(), "是" if AudioCue.is_muted() else "否"] \
		+ "试听：%d/%d  %s\n\n" % [_cue_index + 1, ids.size(), cur] \
		+ "1–8 切步  K/L/M/N 四条基础  TAB 试听  F4 静音"


# ---------------------------------------------------------------------- 截图

func _shot_all() -> void:
	# 静音提示的 toast 是唯一能看见的东西，截两张：静音开 / 静音关
	AudioCue.set_muted(true)
	await _warmup(10)
	await _capture_one("mute_on")

	AudioCue.set_muted(false)
	await _warmup(10)
	await _capture_one("mute_off")


func _warmup(frames: int = 8) -> void:
	for f in frames:
		await get_tree().process_frame


func _capture_one(tag: String) -> void:
	var abs_dir := ProjectSettings.globalize_path(SHOT_DIR)
	if not DirAccess.dir_exists_absolute(abs_dir):
		DirAccess.make_dir_recursive_absolute(abs_dir)
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	var path := "%s/m20_%s.png" % [SHOT_DIR, tag]
	var err := img.save_png(path)
	print("[M20] 截图 %s err=%d" % [path, err])
