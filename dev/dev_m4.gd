extends Node3D
## M4 验收场景：第一人称视角与输入层
##
## 验收项（DESIGN M4）：
##   1. 相机无法位移
##   2. 俯仰限位 ±60°，偏航限位 ±180°（可完整转身对正药柜）
##   3. 视角转动无抖动、无回弹
##   4. 按住右键环顾、松开即恢复光标，切换过程无视角跳变
##
## 本场景不再自带相机 —— 用的是 main.tscn 里的 CameraRig 子场景，
## 验收的就是真正会跑在演示里的那套逻辑。
##
## 操作：
##   1–6   预设视角（含两个俯仰极限）
##   按住右键  环顾（光标锁定），松开恢复
##   ESC   应急复位：清空 UI 锁、强制回到光标模式
##   P     截图
##
## 命令行：
##   --shot  依次截 6 个视角后退出

const SHOT_DIR := "res://dev/shots"
const WARMUP_FRAMES := 8

const PRESETS: Array[Dictionary] = [
	{"name": "① 正视窗口", "yaw": 0.0, "pitch": -4.0},
	{"name": "② 左转 90°", "yaw": 90.0, "pitch": -4.0},
	{"name": "③ 转身 180°（药柜）", "yaw": 180.0, "pitch": 2.0},
	{"name": "④ 右转 90°", "yaw": -90.0, "pitch": -4.0},
	{"name": "⑤ 俯仰上限 +60°", "yaw": 0.0, "pitch": 60.0},
	{"name": "⑥ 俯仰下限 −60°", "yaw": 0.0, "pitch": -60.0},
]

@onready var _rig: Node3D = $Main/CameraRig
@onready var _hud: Label = $HUD/Root/Panel/Label

var _preset := 0


func _ready() -> void:
	_make_shot_dir()
	_apply_preset(0)
	if "--shot" in OS.get_cmdline_user_args():
		await _capture_all()
		get_tree().quit()


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo:
		var k := event as InputEventKey
		var idx := k.keycode - KEY_1
		if idx >= 0 and idx < PRESETS.size():
			_apply_preset(idx)
			return
		if k.keycode == KEY_P:
			_capture_one("manual")


func _process(_delta: float) -> void:
	_update_hud()


func _apply_preset(idx: int) -> void:
	_preset = idx
	var p: Dictionary = PRESETS[idx]
	_rig.call("set_view_deg", p["yaw"], p["pitch"])


func _update_hud() -> void:
	var st: Dictionary = _rig.call("get_view_state")
	var p: Dictionary = PRESETS[_preset]
	var mode_name := "环顾中（光标锁定）" if InputRouter.is_looking() else "光标可见"
	_hud.text = "M4 视角自检 · %s\n\n" % p["name"] \
		+ "偏航 %6.1f°  （限位 ±180°）\n" % st["yaw_deg"] \
		+ "俯仰 %6.1f°  （限位 ±60°）\n" % st["pitch_deg"] \
		+ "鼠标模式：%s\n\n" % mode_name \
		+ "按住右键环顾  松开恢复光标\nESC 应急复位  1–6 预设视角  P 截图"


# ---------------------------------------------------------------------- 截图

func _make_shot_dir() -> void:
	var abs_dir := ProjectSettings.globalize_path(SHOT_DIR)
	if not DirAccess.dir_exists_absolute(abs_dir):
		DirAccess.make_dir_recursive_absolute(abs_dir)


func _capture_all() -> void:
	for i in PRESETS.size():
		_apply_preset(i)
		for f in WARMUP_FRAMES:
			await get_tree().process_frame
		await _capture_one("preset_%d" % (i + 1))


func _capture_one(tag: String) -> void:
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	var path := "%s/m4_%s.png" % [SHOT_DIR, tag]
	var err := img.save_png(path)
	print("[M4] 截图 %s err=%d" % [path, err])
