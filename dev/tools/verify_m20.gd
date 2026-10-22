extends SceneTree
## M20 验收检查：音效
##
## 验收项（DESIGN_V2 §M20）：
##   ① 4 个音效在对应步骤各触发一次
##   ② 复盘阶段零触发
##   ③ 无 BGM、无人声（无循环播放器、无额外 AudioStreamPlayer）
##   ④ 静音开关生效且不影响流程
##   ⑤ 导出包内含音频资源
##
## 另加三组落地时补的（方案没写，但没有它们等于没验）：
##   ⑥ 素材参数回读：时长 / 峰值 / 采样率 / 位深 / 声道 / 循环模式
##   ⑦ 总线拓扑：SFX 挂 Master、四个播放器都在 SFX 上
##   ⑧ 白名单：所有 stream 都来自 audio/sfx/，没有夹带别的音频
##
## ⚠️ 同 verify_m5–m19：不写业务类的类型注解，用 Node + call()/get()。
##
## 用法：
##   godot --headless --path . --script res://dev/tools/verify_m20.gd

const DEV_SCENE := "res://dev/dev_m20.tscn"
const EXE_PATH := "res://build/windows/MedScene.exe"

const STEP_CALL := 1
const STEP_PICK := 5      # M22 重排后：取药（扫描出库是本步的出口动作）
const STEP_DELIVER := 7

const PHASE_REVIEW := 1

const LOOP_DELAY := 3.0
const REVIEW_DELAY := 0.4
## Station 的两个时长 + 各自的 +0.05 / +0.1 余量
const PLACE_WAIT := 0.45 + 0.15
const DELIVER_WAIT := 0.70 + 0.10 + 0.15

## 每个 cue 的时长上限（ms）与峰值上限（dBFS），来自 DESIGN_V2 §M20 的表
const LIMITS := {
	"call": {"max_ms": 500.0, "peak_dbfs": -18.0},
	"beep": {"max_ms": 250.0, "peak_dbfs": -16.0},
	"place": {"max_ms": 200.0, "peak_dbfs": -20.0},
	"deliver": {"max_ms": 600.0, "peak_dbfs": -18.0},
}

var _fail := 0
var _scene: Node3D
var _audio: Node
var _bus: Node
var _director: Node

var _started := false


func _initialize() -> void:
	var packed: PackedScene = load(DEV_SCENE)
	if packed == null:
		push_error("[M20] 无法加载 %s" % DEV_SCENE)
		_fail += 1
		quit(1)
		return
	_scene = packed.instantiate() as Node3D
	root.add_child(_scene)
	_audio = root.get_node_or_null("AudioCue")
	_bus = root.get_node_or_null("EventBus")
	_director = root.get_node_or_null("Director")
	if _audio == null or _bus == null or _director == null:
		push_error("[M20] 单例缺失：audio=%s bus=%s director=%s" % [
			str(_audio), str(_bus), str(_director)])
		_fail += 1
		quit(1)


func _process(_delta: float) -> bool:
	if _started:
		return false
	_started = true
	_run()
	return false


func _run() -> void:
	await physics_frame
	await process_frame

	print("=== M20 验收检查 ===")
	_check_assets()
	_check_bus()
	_check_no_bgm()
	await _check_triggers()
	await _check_review_silence()
	# ⚠️ 必须 await：`_check_mute()` 内部有 `await process_frame`，
	# 不 await 的话它会在第一个 await 处挂起，后面的断言一句都不会执行 ——
	# 而脚本照样报「通过」。这个坑踩过一次（首版静音段只跑了 1 项）。
	await _check_mute()
	_check_package()
	print("=== 结论：%s（失败 %d 项）===" % ["通过" if _fail == 0 else "未通过", _fail])
	quit(0 if _fail == 0 else 1)


# ------------------------------------------------------------------ 素材

func _check_assets() -> void:
	print("[素材] wav 的参数回读")
	var missing := _audio.call("missing_streams") as Array
	_expect(missing.is_empty(), "全部音效加载成功", str(missing))
	# M26 加了喇叭的两条（counsel / intercept），所以不再钉死 4 ——
	# 判据改成「四条基础音都在 + 表里没有多余项」，
	# 将来 M31 扩到 12 条时这条不用再改
	var ids: Array = _audio.call("cue_ids")
	var base_missing := 0
	for c in ["call", "beep", "place", "deliver"]:
		if not ids.has(StringName(c)):
			base_missing += 1
	_expect(base_missing == 0, "四条基础音效都在 cue 表里", "缺 %d" % base_missing)
	_expect(ids.size() >= 4, "cue 表至少 4 项（M26 起 6 项）", str(ids.size()))

	for cue in ["call", "beep", "place", "deliver"]:
		var s: AudioStreamWAV = _audio.call("stream_of", StringName(cue)) as AudioStreamWAV
		_expect(s != null, "%s 可加载为 AudioStreamWAV" % cue)
		if s == null:
			continue
		var lim: Dictionary = LIMITS[cue]
		var dur_ms := s.get_length() * 1000.0
		_expect(s.mix_rate == 44100, "%s 采样率 44100" % cue, str(s.mix_rate))
		_expect(not s.stereo, "%s 单声道" % cue)
		# 16-bit PCM。默认导入是 QOA 有损压缩（format=3），
		# 提示音只有几十 KB，压缩换不来体积收益却引入失真 —— 导入设置已改回 PCM
		_expect(s.format == AudioStreamWAV.FORMAT_16_BITS, "%s 16-bit PCM" % cue,
			"format=%d" % s.format)
		_expect(s.loop_mode == AudioStreamWAV.LOOP_DISABLED, "%s 不循环" % cue,
			"loop=%d" % s.loop_mode)
		_expect(dur_ms <= float(lim["max_ms"]) + 1.0, "%s 时长 ≤ %d ms" % [cue, lim["max_ms"]],
			"%.1f ms" % dur_ms)
		var peak_db := _peak_dbfs(s)
		_expect(peak_db <= -16.0 + 0.05, "%s 峰值 ≤ −16 dBFS" % cue, "%.1f dBFS" % peak_db)
		# 与设计值一致（±0.5 dB）：素材被重新生成或替换时，音量必须仍按表标定
		_expect(absf(peak_db - float(lim["peak_dbfs"])) <= 0.5,
			"%s 峰值等于设计值 %.0f dBFS" % [cue, lim["peak_dbfs"]],
			"%.1f dBFS" % peak_db)
		# 无低频成分：50/80/100 Hz 三个点的能量都要比峰值低 30 dB 以上
		var low_rel := _low_band_rel_db(s)
		_expect(low_rel <= -30.0, "%s 无低频成分" % cue, "%.1f dB" % low_rel)


## 峰值（dBFS）。16-bit PCM 的满刻度是 32768
func _peak_dbfs(s: AudioStreamWAV) -> float:
	var peak := 0
	var data: PackedByteArray = s.data
	for i in range(0, data.size() - 1, 2):
		peak = maxi(peak, absi(data.decode_s16(i)))
	if peak == 0:
		return -200.0
	return 20.0 * log(float(peak) / 32768.0) / log(10.0)


## 低频能量相对峰值的 dB。用 Goertzel 取 50/80/100 Hz 三个点 ——
## 不做整段 FFT：只需要知道「100 Hz 以下有没有东西」，O(3N) 足够且够快
func _low_band_rel_db(s: AudioStreamWAV) -> float:
	var data: PackedByteArray = s.data
	var n := data.size() / 2
	var sr := float(s.mix_rate)
	var peak := 0.0
	var samples := PackedFloat32Array()
	samples.resize(n)
	for i in n:
		var v := float(data.decode_s16(i * 2)) / 32768.0
		samples[i] = v
		peak = maxf(peak, absf(v))
	if peak <= 0.0:
		return -200.0
	var worst := 0.0
	for f in [50.0, 80.0, 100.0]:
		worst = maxf(worst, _goertzel(samples, f, sr))
	if worst <= 0.0:
		return -200.0
	return 20.0 * log(worst / peak) / log(10.0)


func _goertzel(x: PackedFloat32Array, freq: float, sr: float) -> float:
	var n := x.size()
	if n == 0:
		return 0.0
	var k := int(round(0.5 + n * freq / sr))
	var w := 2.0 * PI * k / n
	var coeff := 2.0 * cos(w)
	var s1 := 0.0
	var s2 := 0.0
	for i in n:
		var s0 := x[i] + coeff * s1 - s2
		s2 = s1
		s1 = s0
	return sqrt(maxf(0.0, s1 * s1 + s2 * s2 - coeff * s1 * s2)) / n


# ------------------------------------------------------------------ 总线

func _check_bus() -> void:
	print("[总线] SFX 挂 Master，播放器都在 SFX 上")
	var idx := AudioServer.get_bus_index("SFX")
	_expect(idx >= 0, "存在 SFX 总线", str(idx))
	if idx >= 0:
		_expect(String(AudioServer.get_bus_send(idx)) == "Master", "SFX 送到 Master",
			String(AudioServer.get_bus_send(idx)))

	var players: Array = _audio.call("all_players")
	var cue_n: int = (_audio.call("cue_ids") as Array).size()
	_expect(players.size() == cue_n, "每个 cue 一个播放器", "%d / %d" % [players.size(), cue_n])
	var wrong: Array[String] = []
	for p in players:
		var ap: AudioStreamPlayer = p as AudioStreamPlayer
		if ap.bus != "SFX":
			wrong.append("%s→%s" % [ap.name, ap.bus])
	_expect(wrong.is_empty(), "所有播放器都在 SFX 总线上", ", ".join(wrong))


# ------------------------------------------------------- 无 BGM / 无人声

func _check_no_bgm() -> void:
	print("[范围] 无 BGM、无人声")
	var all: Array[AudioStreamPlayer] = []
	var p3d := 0
	var cue_n: int = (_audio.call("cue_ids") as Array).size()
	_collect_players(root, all, func() -> void: p3d += 1)
	# 多一个播放器就可能是 BGM。AudioCue 自己按 cue 表建，一条不多
	_expect(all.size() == cue_n, "全场景播放器数 = cue 表条数（没有多余音源）",
		"%d / %d" % [all.size(), cue_n])
	_expect(p3d == 0, "没有 AudioStreamPlayer3D", str(p3d))

	var looped: Array[String] = []
	var foreign: Array[String] = []
	for ap in all:
		if ap.stream == null:
			continue
		if ap.stream is AudioStreamWAV:
			if (ap.stream as AudioStreamWAV).loop_mode != AudioStreamWAV.LOOP_DISABLED:
				looped.append(String(ap.name))
		var path := ap.stream.resource_path
		if not path.begins_with("res://audio/sfx/"):
			foreign.append("%s:%s" % [ap.name, path])
	_expect(looped.is_empty(), "没有循环播放的音效", ", ".join(looped))
	_expect(foreign.is_empty(), "所有音源都在 audio/sfx/ 白名单内", ", ".join(foreign))


func _collect_players(n: Node, out: Array[AudioStreamPlayer], count3d: Callable) -> void:
	if n is AudioStreamPlayer:
		out.append(n as AudioStreamPlayer)
	elif n is AudioStreamPlayer3D:
		count3d.call()
	for c in n.get_children():
		_collect_players(c, out, count3d)


# ------------------------------------------------------------------ 触发

func _check_triggers() -> void:
	print("[触发] 四个音效各响一次")
	_audio.call("reset_counts")
	_director.call("reset")
	await process_frame

	# 1 叫号：由步骤迁移驱动
	_director.call("jump_to", STEP_CALL, "verify_m20")
	await process_frame
	_expect(int(_audio.call("play_count", &"call")) == 1, "进入叫号步 → call",
		str(_audio.call("play_count", &"call")))

	# 2 接单扫描成功：显示器切到 prescription
	_bus.emit_signal("screen_content_changed", &"prescription")
	await process_frame
	_expect(int(_audio.call("play_count", &"beep")) == 1, "处方内容切换 → beep",
		str(_audio.call("play_count", &"beep")))

	# 3 复位不响：idle 不是「扫描成功」
	_bus.emit_signal("screen_content_changed", &"idle")
	await process_frame
	_expect(int(_audio.call("play_count", &"beep")) == 1, "idle 切换不响",
		str(_audio.call("play_count", &"beep")))

	# 4 出库扫描成功
	_bus.emit_signal("screen_content_changed", &"checkout")
	await process_frame
	_expect(int(_audio.call("play_count", &"beep")) == 2, "出库内容切换 → beep",
		str(_audio.call("play_count", &"beep")))

	# 5 落位：进入 CHECKOUT_SCAN 后 Station 排药，place_time 结束才发信号
	_director.call("jump_to", STEP_PICK, "verify_m20")
	await process_frame
	_director.call("request", &"checkout")
	await _wait(PLACE_WAIT)
	_expect(int(_audio.call("play_count", &"place")) == 1, "药品落位 → place",
		str(_audio.call("play_count", &"place")))

	# 6 交付：走真实 request(deliver)，让 step_leaving 触发 Station._deliver
	_director.call("jump_to", STEP_DELIVER, "verify_m20")
	await process_frame
	_director.call("request", &"deliver")
	await _wait(DELIVER_WAIT)
	_expect(int(_audio.call("play_count", &"deliver")) == 1, "交付完成 → deliver",
		str(_audio.call("play_count", &"deliver")))

	# 7 四个都至少响过一次
	var never: Array[String] = []
	for cue in ["call", "beep", "place", "deliver"]:
		if int(_audio.call("play_count", StringName(cue))) == 0:
			never.append(cue)
	_expect(never.is_empty(), "四个音效都触发过", ", ".join(never))


# ------------------------------------------------------------ 复盘零触发

func _check_review_silence() -> void:
	print("[复盘] 零触发")
	# 上一段已经交付，等 loop_delay + REVIEW_DELAY 让复盘开页
	await _wait(LOOP_DELAY + REVIEW_DELAY + 0.4)
	_expect(int(_director.get("phase")) == PHASE_REVIEW, "已进入复盘阶段",
		str(_director.get("phase")))
	if int(_director.get("phase")) != PHASE_REVIEW:
		return

	var before := int(_audio.call("total_plays"))

	# 直接发信号：模拟「有人在复盘期间误触发」。Phase 闸挡住的是 request()，
	# 挡不住直接 emit —— 所以 AudioCue 自己必须有判断
	_bus.emit_signal("step_changed", STEP_CALL, {})
	_bus.emit_signal("screen_content_changed", &"prescription")
	_bus.emit_signal("drug_placed")
	_bus.emit_signal("drug_delivered")
	await process_frame
	_expect(int(_audio.call("total_plays")) == before, "复盘期间四条路径全部不响",
		"%d → %d" % [before, int(_audio.call("total_plays"))])

	# play() 本身也要拒（防止将来有人绕过信号直接调）
	var played: bool = _audio.call("play", &"call")
	_expect(not played, "复盘期间 play() 返回 false")

	# 收尾：关掉复盘，回到可操作状态
	_director.call("request", &"dismiss_review")
	await process_frame
	_expect(int(_director.get("phase")) != PHASE_REVIEW, "复盘已关闭")
	_director.call("reset")
	await process_frame


# ------------------------------------------------------------------ 静音

func _check_mute() -> void:
	print("[静音] F4 开关")
	_expect(not bool(_audio.call("is_muted")), "初始未静音")

	_audio.call("toggle_mute")
	await process_frame
	_expect(bool(_audio.call("is_muted")), "切换后处于静音")
	var idx := AudioServer.get_bus_index("SFX")
	if idx >= 0:
		_expect(AudioServer.is_bus_mute(idx), "SFX 总线确实被静音")

	var before := int(_audio.call("total_plays"))
	var played: bool = _audio.call("play", &"beep")
	_expect(not played, "静音时 play() 返回 false")
	_expect(int(_audio.call("total_plays")) == before, "静音时计数不增长",
		"%d → %d" % [before, int(_audio.call("total_plays"))])

	# 静音不影响流程：这是演示现场最要紧的一条
	var ok: bool = _director.call("request", &"call")
	_expect(ok, "静音不影响流程推进")
	_director.call("reset")
	await process_frame

	_audio.call("toggle_mute")
	await process_frame
	_expect(not bool(_audio.call("is_muted")), "再次切换恢复")
	if idx >= 0:
		_expect(not AudioServer.is_bus_mute(idx), "SFX 总线解除静音")
	var played2: bool = _audio.call("play", &"beep")
	_expect(played2, "恢复后可以正常播放")


# ------------------------------------------------------------------ 交付包

func _check_package() -> void:
	print("[导出] 音频资源进包")
	var f := FileAccess.open(EXE_PATH, FileAccess.READ)
	if f == null:
		_expect(false, "存在 %s（先跑 --export-release）" % EXE_PATH)
		return
	f.close()

	var lost: Array[String] = []
	for cue in ["call", "beep", "place", "deliver"]:
		if not _exe_has("audio/sfx/%s.wav" % cue):
			lost.append(cue + ".wav")
	_expect(lost.is_empty(), "四个音效都在导出包里", "缺 " + str(lost))
	_expect(_exe_has("scripts/autoload/audio_cue.gd"), "AudioCue 在导出包里")
	_expect(_exe_has("default_bus_layout.tres"), "总线布局在导出包里")


## 在 exe 内嵌 PCK 的路径表里找字符串。做法与 verify_m12 相同：
## 官方模板关了 path override，导出的 exe 跑不了 dev 场景，只能查路径表
func _exe_has(needle: String) -> bool:
	var f := FileAccess.open(EXE_PATH, FileAccess.READ)
	if f == null:
		return false
	var n := needle.to_utf8_buffer()
	var chunk := 2 * 1024 * 1024
	var carry := PackedByteArray()
	while true:
		var buf := f.get_buffer(chunk)
		if buf.is_empty():
			break
		var hay := carry + buf
		if _index_of(hay, n) >= 0:
			f.close()
			return true
		var keep := maxi(n.size() - 1, 0)
		carry = hay.slice(maxi(hay.size() - keep, 0))
	f.close()
	return false


## PackedByteArray 没有子序列查找（find 只收单个字节），只能自己扫：
## 先用 find 定位首字节（原生实现，快），再逐字节比对候选位置
func _index_of(hay: PackedByteArray, needle: PackedByteArray) -> int:
	var n := needle.size()
	if n == 0 or hay.size() < n:
		return -1
	var i := hay.find(needle[0], 0)
	while i >= 0 and i + n <= hay.size():
		var ok := true
		for k in n:
			if hay[i + k] != needle[k]:
				ok = false
				break
		if ok:
			return i
		i = hay.find(needle[0], i + 1)
	return -1


# -------------------------------------------------------------------- helpers

func _wait(sec: float) -> void:
	await create_timer(sec).timeout


func _expect(ok: bool, label: String, detail: String = "") -> void:
	var suffix := "" if detail == "" else "（%s）" % detail
	if ok:
		print("  ✓ %s%s" % [label, suffix])
	else:
		_fail += 1
		print("  ✗ %s%s" % [label, suffix])
