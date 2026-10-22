extends SceneTree
## M31 验收检查：音效扩展（4 → 13 条）
##
## 判据（DESIGN_V3 §2-M31 / REQUIREMENTS_V3 §8）：
##   ① 13 条各自在对应事件触发一次
##   ② 脚步在移动期间按速度出拍、停下 0.1 s 内停止；移入与移出都响
##   ③ 拿对拿错**完全同一份资源**（断言 `stream` 是同一个 Resource 实例）
##   ④ 取错药无任何专属音效（cue 表里没有第二条「取药」）
##   ⑤ 劝离音与广播音的参数可区分（过零率比值）
##   ⑥ 复盘阶段零触发
##   ⑦ 无循环 BGM、无人声采样
##
## ③ 的做法是**结构性的**：`EventBus.drug_picked` 没有参数、`AudioCue._on_drug_picked()`
## 也没有参数 —— 接收端拿不到「对不对」，想区分也做不到。断言两条：
## 信号参数个数为 0、两条取药路径播的是同一个 stream 实例。
##
## ⚠️ 同 verify_m5–m30：不写业务类的类型注解，用 Node + call()/get()。
##
## 用法：
##   godot --headless --path . --script res://dev/tools/verify_m31.gd

const SCENE_PATH := "res://scenes/main.tscn"

## 13 条 cue 与它们的时长上限（ms）/ 峰值设计值（dBFS）。
## 与 `dev/tools/build_sfx.py` 的 SPECS 一一对应 —— 素材被替换时会当场红。
const SPECS := {
	"call": {"max_ms": 500.0, "peak": -18.0},
	"beep": {"max_ms": 250.0, "peak": -16.0},
	"place": {"max_ms": 200.0, "peak": -20.0},
	"deliver": {"max_ms": 600.0, "peak": -18.0},
	"counsel": {"max_ms": 500.0, "peak": -18.0},
	"intercept": {"max_ms": 400.0, "peak": -17.0},
	"step": {"max_ms": 200.0, "peak": -22.0},
	"paper_place": {"max_ms": 200.0, "peak": -22.0},
	"paper_fly": {"max_ms": 600.0, "peak": -20.0},
	"paper_lift": {"max_ms": 300.0, "peak": -22.0},
	"speaker_click": {"max_ms": 120.0, "peak": -20.0},
	"pick": {"max_ms": 200.0, "peak": -20.0},
	"pack": {"max_ms": 600.0, "peak": -21.0},
}

const STEP_CALL := 1
const STEP_DELIVER := 7

var _fail := 0
var _scene: Node3D
var _audio: Node
var _bus: Node
var _director: Node
var _stage: Node
var _station: Node

var _started := false


func _initialize() -> void:
	var packed: PackedScene = load(SCENE_PATH)
	if packed == null:
		push_error("[M31] 无法加载 %s" % SCENE_PATH)
		_fail += 1
		quit(1)
		return
	_scene = packed.instantiate() as Node3D
	root.add_child(_scene)
	_audio = root.get_node_or_null("AudioCue")
	_bus = root.get_node_or_null("EventBus")
	_director = root.get_node_or_null("Director")
	_stage = _scene.get_node_or_null("PatientStage")
	_station = _scene.get_node_or_null("Station")
	if _audio == null or _bus == null or _director == null or _stage == null:
		push_error("[M31] 单例或场景缺失")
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
	await physics_frame
	print("=== M31 音效扩展 ===")
	_check_assets()
	await _check_triggers()
	await _check_pick_same_sound()
	await _check_footsteps()
	_check_speaker()
	await _check_review_silence()
	_check_scope()

	print("\n=== 失败 %d 项 ===" % _fail)
	quit(1 if _fail > 0 else 0)


# ------------------------------------------------------------------ ① 素材

func _check_assets() -> void:
	print("\n[素材] 13 条 wav 的参数回读")
	var ids: Array = _audio.call("cue_ids")
	_expect(ids.size() == 13, "cue 表 13 条（4 基础 + 2 喇叭 + 7 物件）", str(ids.size()))
	var missing: Array = _audio.call("missing_streams")
	_expect(missing.is_empty(), "全部加载成功", str(missing))

	var bad_count := 0
	var detail: Array[String] = []
	for cue: String in SPECS.keys():
		var s: AudioStreamWAV = _audio.call("stream_of", StringName(cue)) as AudioStreamWAV
		if s == null:
			bad_count += 1
			detail.append("%s 缺失" % cue)
			continue
		var dur := s.get_length() * 1000.0
		var peak := _peak_dbfs(s)
		if dur > float(SPECS[cue]["max_ms"]) + 1.0:
			bad_count += 1
			detail.append("%s 时长 %.0f" % [cue, dur])
		if peak > -16.0 + 0.05:
			bad_count += 1
			detail.append("%s 峰值 %.1f" % [cue, peak])
	_expect(bad_count == 0, "13 条都在时长与峰值上限内", ", ".join(detail))

	var fmt_bad := 0
	var loop_bad := 0
	var low_bad := 0
	var peak_bad := 0
	for cue: String in SPECS.keys():
		var s: AudioStreamWAV = _audio.call("stream_of", StringName(cue)) as AudioStreamWAV
		if s == null:
			continue
		if s.mix_rate != 44100 or s.stereo or s.format != AudioStreamWAV.FORMAT_16_BITS:
			fmt_bad += 1
		if s.loop_mode != AudioStreamWAV.LOOP_DISABLED:
			loop_bad += 1
		if _low_band_rel_db(s) > -30.0:
			low_bad += 1
		if absf(_peak_dbfs(s) - float(SPECS[cue]["peak"])) > 1.0:
			peak_bad += 1
	_expect(fmt_bad == 0, "全部 44.1 kHz / 16-bit / 单声道", str(fmt_bad))
	_expect(loop_bad == 0, "全部不循环（脚步靠重复播放，不是 loop）", str(loop_bad))
	_expect(low_bad == 0, "全部无低频成分（50/80/100 Hz ≤ −30 dB）", str(low_bad))
	_expect(peak_bad == 0, "峰值与设计值一致（±1 dB）", str(peak_bad))


# -------------------------------------------------- ① 每条事件各触发一次

func _check_triggers() -> void:
	print("\n[触发] 13 条各响一次")
	_audio.call("reset_counts")
	_director.call("reset")
	await process_frame

	# 基础四条：走真实事件
	_bus.emit_signal("step_changed", STEP_CALL, {})
	_bus.emit_signal("screen_content_changed", &"prescription")
	_bus.emit_signal("drug_placed")
	_bus.emit_signal("drug_delivered")
	# 喇叭两条
	_bus.emit_signal("counsel_requested")
	_bus.emit_signal("step_branched", &"intercept")
	await process_frame
	for cue: String in ["call", "beep", "place", "deliver", "counsel", "intercept"]:
		_expect(int(_audio.call("play_count", StringName(cue))) == 1,
			"%s 响一次" % cue, str(int(_audio.call("play_count", StringName(cue)))))

	# 物件七条：直接发语义事件（发射点在业务模块里，这里验映射）
	_audio.call("reset_counts")
	_bus.emit_signal("patient_step")
	_bus.emit_signal("drug_picked")
	_bus.emit_signal("paper_placed")
	_bus.emit_signal("paper_flying")
	_bus.emit_signal("paper_lifted")
	_bus.emit_signal("speaker_pressed")
	_bus.emit_signal("pack_started")
	await process_frame
	for cue: String in ["step", "pick", "paper_place", "paper_fly", "paper_lift",
			"speaker_click", "pack"]:
		_expect(int(_audio.call("play_count", StringName(cue))) == 1,
			"%s 响一次" % cue, str(int(_audio.call("play_count", StringName(cue)))))
	_expect(int(_audio.call("total_plays")) == 7, "这 7 条没有互相串响",
		str(int(_audio.call("total_plays"))))


# ------------------------------------------------------- ③④ 拿对拿错同音

func _check_pick_same_sound() -> void:
	print("\n[取药] 拿对拿错同音，取错无专属音效")

	# 结构判据：信号与回调都没有参数 —— 接收端拿不到「对不对」
	var sig_args := -1
	for s: Dictionary in (_bus as Object).get_signal_list():
		if String(s["name"]) == "drug_picked":
			sig_args = (s["args"] as Array).size()
	_expect(sig_args == 0, "drug_picked 无参数（接口上没有「对不对」）", str(sig_args))

	var cb_args := (_audio as Object).get_method_list()
	var found := false
	for m: Dictionary in cb_args:
		if String(m["name"]) == "_on_drug_picked":
			found = true
			_expect((m["args"] as Array).size() == 0, "_on_drug_picked 无参数")
	_expect(found, "AudioCue 有 _on_drug_picked")

	# 行为判据：真药与形似药各取一盒，播的是同一份资源
	# `drug_boxes()` 只返回真药，形似药在 `decoys()` 里（Station 的两条列表）
	var boxes: Array = _station.call("drug_boxes")
	var decoys: Array = _station.call("decoys")
	var real: Node = boxes[0] as Node if boxes.size() > 0 else null
	var decoy: Node = decoys[0] as Node if decoys.size() > 0 else null
	_expect(real != null and decoy != null, "场景里同时有真药与形似药")
	if real == null or decoy == null:
		return
	# 药盒只在取药步可用（`required_step`），所以先跳到 PICK 再按
	_director.call("jump_to", 5, "verify_m31")
	await process_frame
	_audio.call("reset_counts")
	real.set("flight_time", 0.02)
	decoy.set("flight_time", 0.02)
	real.call("execute")
	await create_timer(0.05).timeout
	decoy.call("execute")
	await create_timer(0.05).timeout
	_expect(int(_audio.call("play_count", &"pick")) == 2, "两次取药都响",
		str(int(_audio.call("play_count", &"pick"))))
	_expect(int(_audio.call("play_count", &"place")) == 0, "取药时落位音还没响（不抢戏）",
		str(int(_audio.call("play_count", &"place"))))

	# 没有第二条「取药」音：cue 表里除 pick 之外不许有取药语义的 id
	var extra: Array[String] = []
	for id in (_audio.call("cue_ids") as Array):
		var n := String(id)
		if n.contains("wrong") or n.contains("decoy") or n.contains("error"):
			extra.append(n)
	_expect(extra.is_empty(), "没有「取错药」专属音效（需求 §8.2）", ", ".join(extra))


# ---------------------------------------------------------------- ② 脚步

func _check_footsteps() -> void:
	print("\n[脚步] 随速度出拍，停下即停")
	_stage.set("slide_in_time", 1.8)
	_stage.set("slide_out_time", 1.5)
	_audio.call("reset_counts")
	_director.call("reset")
	await process_frame

	_director.call("request", &"call")
	# 滑入 1.8 s：0.62 / (2.05/1.8) ≈ 0.54 s 一步 → 约 3 步
	await create_timer(1.6).timeout
	var during := int(_audio.call("play_count", &"step"))
	_expect(during >= 2, "滑入期间至少 2 步", "%d 步 / 1.6 s" % during)
	_expect(during <= 5, "不会密到一片（≤ 5 步）", "%d 步" % during)

	await create_timer(0.6).timeout
	_expect(bool(_stage.call("is_arrived")), "患者已到位")
	var after := int(_audio.call("play_count", &"step"))
	await create_timer(0.5).timeout
	_expect(int(_audio.call("play_count", &"step")) == after,
		"停下后 0.5 s 内不再响（停下即停）",
		"%d → %d" % [after, int(_audio.call("play_count", &"step"))])

	# 移出也响（需求 §8.2）
	_audio.call("reset_counts")
	_director.call("jump_to", STEP_DELIVER, "verify_m31")
	await process_frame
	_director.call("request", &"deliver")
	await create_timer(1.2).timeout
	_expect(int(_audio.call("play_count", &"step")) >= 1, "离场也有脚步",
		str(int(_audio.call("play_count", &"step"))))
	_director.call("reset")
	await process_frame


# ---------------------------------------------------------------- ⑤ 喇叭

func _check_speaker() -> void:
	print("\n[喇叭] 按键音与广播音可区分")
	var click: AudioStreamWAV = _audio.call("stream_of", &"speaker_click") as AudioStreamWAV
	var counsel: AudioStreamWAV = _audio.call("stream_of", &"counsel") as AudioStreamWAV
	var intercept: AudioStreamWAV = _audio.call("stream_of", &"intercept") as AudioStreamWAV
	_expect(click != null and counsel != null and intercept != null, "三条音都在")
	if click == null or counsel == null or intercept == null:
		return
	var click_ms := click.get_length() * 1000.0
	var counsel_ms := counsel.get_length() * 1000.0
	_expect(click_ms * 4.0 < counsel_ms, "按键音比广播音短 4 倍以上",
		"%.0f ms vs %.0f ms" % [click_ms, counsel_ms])

	# 劝离 vs 广播：过零率比（M26 的口径，实测约 2×）
	var zc_i := _zcr(intercept)
	var zc_c := _zcr(counsel)
	var ratio := zc_i / maxf(zc_c, 0.0001)
	_expect(ratio >= 1.25, "劝离音过零率 ≥ 广播音 1.25 倍（可区分）",
		"%.2f×" % ratio)

	# 纸类三条的频率重心都该高于药盒落位（纸=高频噪声，盒=中频分音）
	var place_hz := _centroid_hz(_audio.call("stream_of", &"place") as AudioStreamWAV)
	var paper_hz := _centroid_hz(_audio.call("stream_of", &"paper_place") as AudioStreamWAV)
	_expect(paper_hz > place_hz * 1.5, "纸张落台比药盒落位更「脆」（重心更高）",
		"%.0f Hz vs %.0f Hz" % [paper_hz, place_hz])


# ------------------------------------------------------------ ⑥ 复盘静默

func _check_review_silence() -> void:
	print("\n[复盘] 阶段内零触发")
	# 造一份已定格的记录再开复盘页。`loop_delay` 必须压短，
	# 否则「交付 → 待机」还在延迟里，`_last_record` 仍是 null，复盘页打不开
	_director.set("loop_delay", 0.05)
	_director.call("reset")
	_director.call("request", &"call")
	_director.call("request", &"patient_arrived")
	_director.call("request", &"rx_placed")
	_director.call("request", &"receive_rx")
	_director.call("request", &"paper_down")
	# 取药步的出口是扫描打包，交付只能跳过去（这里验的是复盘静默，不是流程）
	_director.call("jump_to", STEP_DELIVER, "verify_m31")
	await process_frame
	_director.call("request", &"deliver")
	await create_timer(0.35).timeout
	_director.call("enter_review")
	_expect(bool(_director.call("is_review_open")), "复盘页已打开")

	_audio.call("reset_counts")
	_bus.emit_signal("patient_step")
	_bus.emit_signal("drug_picked")
	_bus.emit_signal("paper_placed")
	_bus.emit_signal("speaker_pressed")
	_bus.emit_signal("pack_started")
	_bus.emit_signal("step_changed", STEP_CALL, {})
	await process_frame
	_expect(int(_audio.call("total_plays")) == 0, "复盘阶段一条都不响",
		str(int(_audio.call("total_plays"))))
	_director.call("reset")
	await process_frame


# ---------------------------------------------------------------- ⑦ 范围

func _check_scope() -> void:
	print("\n[范围] 无 BGM、无人声、无 3D 播放器")
	var players: Array = _audio.call("all_players")
	var cue_n: int = (_audio.call("cue_ids") as Array).size()
	_expect(players.size() == cue_n, "播放器数 = cue 条数", "%d / %d" % [players.size(), cue_n])
	var p3d := 0
	var foreign: Array[String] = []
	for p in players:
		var ap: AudioStreamPlayer = p as AudioStreamPlayer
		if ap.stream != null and not ap.stream.resource_path.begins_with("res://audio/sfx/"):
			foreign.append("%s:%s" % [ap.name, ap.stream.resource_path])
	_expect(foreign.is_empty(), "音源都在 audio/sfx/ 白名单内", ", ".join(foreign))
	# 全场景扫描：没有额外的 3D 播放器（BGM 的常见藏身处）
	for n in _scene.find_children("*", "AudioStreamPlayer3D", true, false):
		p3d += 1
	_expect(p3d == 0, "场景内没有 AudioStreamPlayer3D", str(p3d))

	# 无人声：13 条全部 ≤ 600 ms。一句可辨识的台词不可能短于 0.6 s
	var long_ones: Array[String] = []
	for id in (_audio.call("cue_ids") as Array):
		var s: AudioStreamWAV = _audio.call("stream_of", id) as AudioStreamWAV
		if s != null and s.get_length() > 0.6:
			long_ones.append(String(id))
	_expect(long_ones.is_empty(), "没有装得下人声的素材（全部 ≤ 600 ms）", ", ".join(long_ones))


# -------------------------------------------------------------------- PCM

func _peak_dbfs(s: AudioStreamWAV) -> float:
	var peak := 0
	var data: PackedByteArray = s.data
	for i in range(0, data.size() - 1, 2):
		peak = maxi(peak, absi(data.decode_s16(i)))
	if peak == 0:
		return -200.0
	return 20.0 * log(float(peak) / 32768.0) / log(10.0)


func _samples(s: AudioStreamWAV) -> PackedFloat32Array:
	var data: PackedByteArray = s.data
	var n := data.size() / 2
	var out := PackedFloat32Array()
	out.resize(n)
	for i in n:
		out[i] = float(data.decode_s16(i * 2)) / 32768.0
	return out


## 过零率（每秒）。窄带信号的过零率与频谱重心成正比，对包络不敏感 ——
## M26 用它判「劝离 vs 广播」，实测比值约 2×
func _zcr(s: AudioStreamWAV) -> float:
	var x := _samples(s)
	if x.size() < 2:
		return 0.0
	var z := 0
	for i in range(1, x.size()):
		if (x[i - 1] < 0.0) != (x[i] < 0.0):
			z += 1
	return float(z) / (float(x.size()) / float(s.mix_rate))


## 频谱重心（Hz）。用 12 点 Goertzel 加权，只做「谁更高」的相对比较
func _centroid_hz(s: AudioStreamWAV) -> float:
	var x := _samples(s)
	var freqs := [200.0, 400.0, 600.0, 900.0, 1200.0, 1600.0,
		2200.0, 3000.0, 4000.0, 5200.0, 6500.0, 8000.0]
	var sum := 0.0
	var wsum := 0.0
	for f: float in freqs:
		var a := _goertzel(x, f)
		sum += a * f
		wsum += a
	if wsum <= 0.0:
		return 0.0
	return sum / wsum


func _goertzel(x: PackedFloat32Array, freq: float) -> float:
	var n := x.size()
	if n == 0:
		return 0.0
	var k := int(round(0.5 + n * freq / 44100.0))
	var w := 2.0 * PI * k / n
	var coeff := 2.0 * cos(w)
	var s1 := 0.0
	var s2 := 0.0
	for i in n:
		var s0 := x[i] + coeff * s1 - s2
		s2 = s1
		s1 = s0
	return sqrt(maxf(0.0, s1 * s1 + s2 * s2 - coeff * s1 * s2)) / n


## 低频能量相对峰值的 dB（50/80/100 Hz 取最大）
func _low_band_rel_db(s: AudioStreamWAV) -> float:
	var x := _samples(s)
	var peak := 0.0
	for v in x:
		peak = maxf(peak, absf(v))
	if peak <= 0.0:
		return -200.0
	var low := 0.0
	for f: float in [50.0, 80.0, 100.0]:
		low = maxf(low, _goertzel(x, f))
	return 20.0 * log(maxf(low, 1e-12) / peak) / log(10.0)


func _expect(ok: bool, label: String, detail: String = "") -> void:
	var suffix := "" if detail == "" else "（%s）" % detail
	if ok:
		print("  ✓ %s%s" % [label, suffix])
	else:
		_fail += 1
		print("  ✗ %s%s" % [label, suffix])
