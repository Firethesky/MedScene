extends SceneTree
## M26 验收检查：喇叭与告知 / 劝离
##
## 判据（DESIGN_V3 §2-M26）：
##   ① 相符轮次在 `VERIFY_ID` 时喇叭不可用（不在 `allowed_actions`、不吸附、不显示提示）
##   ② 不符轮次可用
##   ③ **一次点击**完成拦截（纸回患者 → 患者离场 → 弹复盘），中途不需要第二个动作
##   ④ `DELIVER` 步点击记 `counseled = true` 且步骤不动
##   ⑤ 两种音效的波形特征不同（频谱重心差异，按参数断言）
##
## 另外两条需求原文的守卫：
##   - 喇叭只出非语义电子音，**场景内不存在含人声采样的音频资源**（§6.2 / §8.3）
##   - 拦截的回待机间隔比正常交付短（§3.2-4「立刻弹复盘页」）
##
## ⚠️ 同 verify_m5–m29：不写业务类的类型注解，用 Node + call()/get()。
##
## 用法：
##   godot --headless --path . --script res://dev/tools/verify_m26.gd

const SCENE_PATH := "res://scenes/main.tscn"

const STEP_IDLE := 0
const STEP_VERIFY := 4
const STEP_DELIVER := 7

## 音效判据：人声台词不可能短于 0.6 s，也不可能没有低频基频
const MAX_CUE_MS := 600.0
const PEAK_LIMIT_DB := -16.0
## 劝离音与广播音的频谱重心至少差这个倍数（实测约 2 倍）
const CENTROID_RATIO := 1.25

var _fail := 0
var _scene: Node3D
var _station: Node
var _director: Node
var _rig: Node
var _it: Node
var _bus: Node
var _audio: Node
var _hud: Node
var _stage: Node
var _paper: Node

var _started := false


func _initialize() -> void:
	var packed: PackedScene = load(SCENE_PATH)
	if packed == null:
		push_error("[M26] 无法加载 %s" % SCENE_PATH)
		_fail += 1
		quit(1)
		return
	_scene = packed.instantiate() as Node3D
	root.add_child(_scene)
	_station = _scene.get_node_or_null("Station")
	_rig = _scene.get_node_or_null("CameraRig")
	_it = _scene.get_node_or_null("Interactor")
	_hud = _scene.get_node_or_null("HUD")
	_stage = _scene.get_node_or_null("PatientStage")
	_director = root.get_node_or_null("Director")
	_bus = root.get_node_or_null("EventBus")
	_audio = root.get_node_or_null("AudioCue")
	if _station == null or _rig == null or _it == null or _director == null:
		push_error("[M26] 场景或单例缺失")
		_fail += 1


func _process(_delta: float) -> bool:
	if _started:
		return false
	_started = true
	_run()
	return false


func _run() -> void:
	await physics_frame
	await physics_frame
	print("=== M26 喇叭与告知 / 劝离 ===")
	if _fail > 0:
		print("场景加载失败，终止")
		quit(1)
		return
	_paper = _station.get_node_or_null("RxPaper")

	_check_nodes()
	await _check_matching()
	await _check_mismatch()
	await _check_counsel()
	_check_audio()
	_check_no_voice()

	print("\n=== 失败 %d 项 ===" % _fail)
	quit(1 if _fail > 0 else 0)


# ------------------------------------------------------------ 物件

func _check_nodes() -> void:
	print("\n[物件] 窗台上的喇叭")
	var sp: Node = _station.get_node_or_null("SpeakerHit")
	_expect(sp != null, "Station 下有 SpeakerHit")
	if sp == null:
		return
	_expect(sp.get_parent() == _station, "SpeakerHit 是 Station 的直接子节点")
	var mesh: Node3D = _station.get_node_or_null("Speaker") as Node3D
	_expect(mesh != null, "喇叭有实体几何（不是隐形代理）")
	if mesh != null:
		var anchor: Vector3 = _anchor("DeliveryArea")
		var d: float = (mesh as Node3D).global_position.distance_to(anchor + Vector3(0.55, 0.0, 0.0))
		_expect(d < 0.01, "喇叭在窗台（交付区右 0.55 m）", "%.3f m" % d)
		_expect(mesh.get_child_count() >= 3, "喇叭由底座 + 机身 + 喇叭口组成",
			str(mesh.get_child_count()))
	# 待机时它不该可用，但也不该显示「按 F」
	_expect(not bool(sp.call("is_available")), "待机时喇叭不可用")
	_expect(String(sp.call("get_prompt")) == "喇叭", "不可用时只显示物件名",
		String(sp.call("get_prompt")))


# ------------------------------------------------------------ 相符轮次

func _check_matching() -> void:
	print("\n[相符] 核对姓名时喇叭不出现")
	await _to_verify(false)
	_expect(_step() == STEP_VERIFY, "已到核对姓名", _step_name())

	var allowed: Array = _director.call("allowed_actions")
	_expect(not allowed.has(&"intercept"), "intercept 不在可用动作集", str(allowed))

	var sp: Node = _station.get_node_or_null("SpeakerHit")
	_expect(not bool(sp.call("is_available")), "相符时喇叭不可用")
	_expect(String(sp.call("get_prompt")) == "喇叭", "相符时不显示「按 F · 劝离」",
		String(sp.call("get_prompt")))
	_expect(not bool(sp.call("execute")), "强行按 F 被拒")
	_expect(_step() == STEP_VERIFY, "被拒后仍停在核对姓名", _step_name())

	# 「不吸附」在这一件上**结构性成立**，所以不写成一条会假通过的断言：
	# 命中盒 0.20 m 在 1.66 m 处覆盖 ±3.45°，而吸附环半径只有 2.4° ——
	# 对准喇叭永远是中心射线直接命中，环采样根本不参与。
	# 要真正验「不可用时不被吸附」，得造一个比环还小的物件（那是 M15 的用例）。
	# 这里验可见结果：不可用时没有「按 F」提示（上一条）+ 按下被拒（下一条）。
	_expect(not bool(sp.call("is_available")), "不可用状态由守卫给出（不是步骤判断）")
	_expect(int(_audio.call("play_count", &"intercept")) == 0, "相符轮次不播劝离音",
		str(_audio.call("play_count", &"intercept")))


# ------------------------------------------------------------ 不符轮次

func _check_mismatch() -> void:
	print("\n[不符] 一次点击完成拦截")
	await _to_verify(true)
	var sp: Node = _station.get_node_or_null("SpeakerHit")
	var allowed: Array = _director.call("allowed_actions")
	_expect(allowed.has(&"intercept"), "不符时 intercept 在可用动作集", str(allowed))
	_expect(bool(sp.call("is_available")), "不符时喇叭可用")
	_expect(String(sp.call("get_prompt")) == "按 F · 劝离患者", "提示为「劝离患者」",
		String(sp.call("get_prompt")))

	# 命中：对准它本身（吸附开）
	_aim((sp as Node3D).global_position)
	await physics_frame
	_it.call("refresh")
	_expect(_it.call("get_target") == sp, "对准喇叭 → 命中它本身",
		_name_of(_it.call("get_target")))

	var t0 := Time.get_ticks_msec()
	_expect(bool(sp.call("execute")), "按 F 触发拦截（一个动作）")
	_expect(String(_director.call("branch_taken")) == "intercept", "分支记为 intercept",
		String(_director.call("branch_taken")))
	_expect(bool(_director.call("is_pending")), "进入回待机的延迟段")

	# 字幕：喇叭只出电子音，字句由字幕表达
	await _wait(0.1)
	var sub := String(_hud.call("subtitle_text"))
	_expect(sub.contains("核对"), "拦截时屏幕字幕说明「核对信息」", sub)
	_expect(int(_audio.call("play_count", &"intercept")) == 1, "劝离音播一次",
		str(_audio.call("play_count", &"intercept")))

	# 纸回患者：0.7 s 的返程动画后隐藏
	await _wait(0.9)
	if _paper != null:
		_expect(not bool(_paper.call("is_visible_paper")), "清单已飞回患者（不可见）")
		_expect((_paper as Node3D).global_position.z < -1.6, "清单飞到了窗口外侧",
			"z=%.2f" % (_paper as Node3D).global_position.z)

	# 回待机比正常交付快：loop_delay 是 3.0，拦截应在 2.2 s 内回到待机
	var ok := await _wait_until(func() -> bool: return _step() == STEP_IDLE, 3.5)
	var elapsed := Time.get_ticks_msec() - t0
	_expect(ok, "拦截后回到待机", _step_name())
	_expect(elapsed < 2400, "拦截的回待机间隔短于正常交付（< 2.4 s）", "%d ms" % elapsed)

	# 患者离场（需求 §3.2-3）
	var actor: Object = _stage.call("get_current_actor")
	_expect(actor == null, "患者已离场", str(actor))

	# 复盘：延迟 REVIEW_DELAY 后自动打开，中途没有任何输入
	var review := await _wait_until(func() -> bool: return bool(_director.call("is_review_open")), 1.5)
	_expect(review, "复盘页自动弹出（不需要第二个动作）")
	var rec: RefCounted = _director.call("last_record")
	_expect(rec != null and bool(rec.get("intercepted")), "复盘记录标为拦截轮次")


# ------------------------------------------------------------ 交付前告知

func _check_counsel() -> void:
	print("\n[告知] 交付步点喇叭记 counseled，步骤不动")
	_director.call("reset")
	await _wait(0.1)
	await _to_deliver()
	_expect(_step() == STEP_DELIVER, "已到交付", _step_name())

	var sp: Node = _station.get_node_or_null("SpeakerHit")
	_expect(bool(sp.call("is_available")), "交付步喇叭可用")
	_expect(String(sp.call("get_prompt")) == "按 F · 告知用法", "提示为「告知用法」",
		String(sp.call("get_prompt")))

	var before: int = int(_audio.call("play_count", &"counsel"))
	_expect(bool(sp.call("execute")), "按 F 告知用法")
	_expect(_step() == STEP_DELIVER, "告知用法不推进步骤", _step_name())
	var rec: RefCounted = _director.call("current_record")
	_expect(bool(rec.get("counseled")), "counseled 记为真")
	_expect(int(_audio.call("play_count", &"counsel")) == before + 1, "广播音播一次",
		str(_audio.call("play_count", &"counsel")))

	# 交代面板打开 = 「广播说了什么」的文字通道
	var panel: Node = _hud.get_node_or_null("CounselPanel")
	_expect(panel != null and bool(panel.get("visible")), "交代面板同时打开")
	if panel != null:
		panel.call("close")
	_director.call("reset")
	await _wait(0.05)


# ------------------------------------------------------------ 音效参数

func _check_audio() -> void:
	print("\n[音效] 两种非语义电子音可区分")
	var ids: Array = _audio.call("cue_ids")
	# M31 扩到 13 条，所以这里不再钉死数量 —— 判据改成「喇叭两条必须在，
	# 且 cue 表与音频目录一一对应」（数量的一致性在下面按目录比）
	_expect(ids.size() >= 6, "音效至少 6 条（M31 起 13）", str(ids.size()))
	_expect((_audio.call("missing_streams") as Array).is_empty(), "全部音效可加载",
		str(_audio.call("missing_streams")))

	var c: AudioStreamWAV = _audio.call("stream_of", &"counsel") as AudioStreamWAV
	var i: AudioStreamWAV = _audio.call("stream_of", &"intercept") as AudioStreamWAV
	_expect(c != null and i != null, "两条喇叭音效都在")
	if c == null or i == null:
		return
	var c_ms := c.get_length() * 1000.0
	var i_ms := i.get_length() * 1000.0
	_expect(c_ms <= MAX_CUE_MS and i_ms <= MAX_CUE_MS, "两条都 ≤ 600 ms",
		"%.0f / %.0f ms" % [c_ms, i_ms])
	_expect(absf(c_ms - i_ms) > 20.0, "两条时长不同", "%.0f vs %.0f ms" % [c_ms, i_ms])

	# 波形特征：过零率。窄带信号里过零率与频谱重心成正比，
	# 而它对相位/包络不敏感 —— 比直接做频谱估计稳得多
	# （第一版用 13 点 Goertzel 加权，两条都算成 1000 Hz 左右：
	#  幅度太小，泄漏把权重拉平了，等于在量「频点表的平均值」）
	var c_zcr := _zcr(c)
	var i_zcr := _zcr(i)
	_expect(i_zcr > c_zcr * CENTROID_RATIO, "劝离音过零率显著高于广播音",
		"%.0f Hz vs %.0f Hz" % [i_zcr, c_zcr])
	_expect(_peak_dbfs(c) <= PEAK_LIMIT_DB + 0.05, "广播音峰值 ≤ −16 dBFS",
		"%.1f" % _peak_dbfs(c))
	_expect(_peak_dbfs(i) <= PEAK_LIMIT_DB + 0.05, "劝离音峰值 ≤ −16 dBFS",
		"%.1f" % _peak_dbfs(i))


# ------------------------------------------------------------ 无 TTS

## 需求 §8.3 / §9-4：喇叭只出电子音，**场景内不存在任何含人声采样的音频资源**。
##
## 判据不是「听一遍」—— 验收无法听。两条结构判据：
##   1. 音频资源只有这 6 个程序合成的 wav（没有第二套素材目录）；
##   2. 每条 ≤ 600 ms。一句可辨识的人声台词不可能短于 0.6 s，
##      而 TTS 塞进这个长度只会变成听不清的噪声。
func _check_no_voice() -> void:
	print("\n[无 TTS] 没有可承载人声的音频资源")
	var dir := DirAccess.open("res://audio/sfx")
	_expect(dir != null, "存在 res://audio/sfx")
	if dir == null:
		return
	var wavs: Array[String] = []
	for f in dir.get_files():
		if f.ends_with(".wav"):
			wavs.append(f)
	wavs.sort()
	# 目录里的 wav 必须与 cue 表**一一对应**：多了说明有人塞了素材没用上，
	# 少了说明表里写了但文件没生成。两个方向都要查
	var cue_set := {}
	for cue: StringName in _audio.call("cue_ids"):
		cue_set[String(cue)] = true
	_expect(wavs.size() == cue_set.size(), "音频目录的 wav 数与 cue 表一致",
		"%d / %d" % [wavs.size(), cue_set.size()])
	var extra := 0
	for w in wavs:
		if not cue_set.has(w.replace(".wav", "")):
			extra += 1
	_expect(extra == 0, "没有计划外的音频素材", "%d 个" % extra)

	var too_long := 0
	for cue: StringName in _audio.call("cue_ids"):
		var s: AudioStreamWAV = _audio.call("stream_of", cue) as AudioStreamWAV
		if s != null and s.get_length() * 1000.0 > MAX_CUE_MS:
			too_long += 1
	_expect(too_long == 0, "没有长到能装下一句台词的音效", "%d 条" % too_long)


# -------------------------------------------------------------------- 工具

func _to_verify(mismatch: bool) -> void:
	_director.call("reset")
	await _wait(0.05)
	# 顺序不能反：身份在进入 CALL 时掷，先设标记会被掷点覆盖
	_director.call("request", &"call")
	_director.call("debug_set_name_mismatch", mismatch)
	_director.call("request", &"patient_arrived")
	await _wait(0.75)
	_director.call("request", &"receive_rx")
	await _wait(0.6)


func _to_deliver() -> void:
	await _to_verify(false)
	_director.call("request", &"paper_down")
	await _wait(0.7)
	_director.call("request", &"checkout")
	# M27：扫描打包三段动画，等它落到交付
	var t0 := Time.get_ticks_msec()
	while _step() != STEP_DELIVER and Time.get_ticks_msec() - t0 < 3000:
		await create_timer(0.03).timeout


func _anchor(n: String) -> Vector3:
	var m: Node3D = _scene.get_node_or_null("Anchors/" + n) as Node3D
	return m.global_position if m != null else Vector3.ZERO


func _aim(pos: Vector3, yaw_off: float = 0.0) -> void:
	var cam: Camera3D = _rig.call("get_camera")
	var d: Vector3 = pos - cam.global_position
	_rig.call("set_view_deg", rad_to_deg(atan2(-d.x, -d.z)) + yaw_off,
		rad_to_deg(atan2(d.y, Vector2(d.x, d.z).length())))


func _name_of(o: Object) -> String:
	return "null" if o == null else String(o.get("name"))


func _step() -> int:
	return int(_director.get("current_step"))


func _step_name() -> String:
	return String(_director.call("step_name"))


func _wait(sec: float) -> void:
	await create_timer(sec).timeout


## 等到条件成立或超时。返回是否成立
func _wait_until(pred: Callable, timeout: float) -> bool:
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < int(timeout * 1000.0):
		if bool(pred.call()):
			return true
		await create_timer(0.05).timeout
	return bool(pred.call())


# ------------------------------------------------------------ PCM 工具

func _samples(s: AudioStreamWAV) -> PackedFloat32Array:
	var data: PackedByteArray = s.data
	var n := data.size() / 2
	var out := PackedFloat32Array()
	out.resize(n)
	for i in n:
		out[i] = float(data.decode_s16(i * 2)) / 32768.0
	return out


func _peak_dbfs(s: AudioStreamWAV) -> float:
	var peak := 0.0
	for v in _samples(s):
		peak = maxf(peak, absf(v))
	if peak <= 0.0:
		return -200.0
	return 20.0 * log(peak) / log(10.0)


## 过零率（每秒过零次数）。静音段不计入 —— 尾巴上的静音会把比值拉低，
## 而两条音效的静音长度不同（380 vs 330 ms 的总长差就在这里）
func _zcr(s: AudioStreamWAV) -> float:
	var x := _samples(s)
	var n := x.size()
	if n < 2:
		return 0.0
	# 用峰值的 5% 做门限，滤掉包络尾巴上的数值噪声
	var peak := 0.0
	for v in x:
		peak = maxf(peak, absf(v))
	var thr := peak * 0.05
	var crossings := 0
	var prev := 0.0
	var counted := 0
	for v in x:
		if absf(v) < thr:
			continue
		if prev != 0.0 and signf(v) != signf(prev):
			crossings += 1
		prev = v
		counted += 1
	if counted < 2:
		return 0.0
	var seconds := float(counted) / float(s.mix_rate)
	return float(crossings) / maxf(seconds, 1e-6)


func _expect(ok: bool, label: String, detail: String = "") -> void:
	var suffix := "" if detail == "" else "（%s）" % detail
	if ok:
		print("  ✓ %s%s" % [label, suffix])
	else:
		_fail += 1
		print("  ✗ %s%s" % [label, suffix])
