extends Node
## 音效调度（Autoload: AudioCue）—— M20 · T20.2 / T20.3
##
## 一张「信号 → 音效」映射表，别处不再出现任何 `play()` 调用。
## 与 Director 的分工：Director 只发信号（步骤迁移、设备内容变化），
## 本文件决定「哪一步该响什么」。要改音效，改这张表或换 `audio/sfx/*.wav`，
## 不改业务代码。
##
## 为什么用 2D `AudioStreamPlayer` 而不是 `AudioStreamPlayer3D`：
## 视点固定、房间只有 6×5.7 m，3D 衰减调参的收益为零，
## 反而引入「距离变了音量变了」的额外变量 —— 而音效的作用是提示，不是空间感。
##
## 音量策略：**素材峰值已按方案标定**（call/deliver −18、beep −16、place −20 dBFS），
## 所以播放器与总线都是 0 dB。不在这里再乘一个系数 ——
## 那样「调音量」就有两个地方可改，最后没人知道哪个在生效。
##
## 需求 §7 的约束：「音效不得掩盖讲解」。落地口径是峰值 ≤ −16 dBFS、
## 时长 ≤ 0.6 s、无低频成分。三条都由 `dev/tools/build_sfx.py` 在合成时保证，
## 并由 `verify_m20` 回读 PCM 复核 —— 不是靠听感。

## 音效清单。键是 cue id，值是文件路径。
const SFX_PATHS := {
	&"call": "res://audio/sfx/call.wav",
	&"beep": "res://audio/sfx/beep.wav",
	&"place": "res://audio/sfx/place.wav",
	&"deliver": "res://audio/sfx/deliver.wav",
	# M26：喇叭的两种非语义电子音。
	#   counsel   —— 交付前告知用法（下行两音，像广播）
	#   intercept —— 核对不符时劝离患者（高频三连，比广播急）
	# 两者必须一听就分开（需求 §6.2 / §8.3），参数差写在 build_sfx.py 里
	&"counsel": "res://audio/sfx/counsel.wav",
	&"intercept": "res://audio/sfx/intercept.wav",
	# M31：物件音。这 7 条不是「提示」，是「这个东西动了一下」——
	# 需求 §8.2 的 10 行里，「返还清单」复用 paper_place、「取错药」不出声，
	# 所以新增文件是 7 个而不是 8 个（方案里写「扩到 12 条」是漏算了 M26 的两条，
	# 实际 13 条，见 DESIGN_V3 §2-M31 实施注）。
	&"step": "res://audio/sfx/step.wav",
	&"paper_place": "res://audio/sfx/paper_place.wav",
	&"paper_fly": "res://audio/sfx/paper_fly.wav",
	&"paper_lift": "res://audio/sfx/paper_lift.wav",
	&"speaker_click": "res://audio/sfx/speaker_click.wav",
	&"pick": "res://audio/sfx/pick.wav",
	&"pack": "res://audio/sfx/pack.wav",
}

const BUS_NAME := &"SFX"

## Director.Step.CALL 的数值。在 `_ready` 里从 Director 读，
## 不硬编码 —— 但也不在编译期引用 `Director.Step`：
## 本文件是 Autoload，编译顺序早于其他单例，写死枚举路径容易在
## `--script` 模式下连带编译失败（M5 踩过同类问题）。
var _step_call_patient := 1

var _players: Dictionary = {}
var _streams: Dictionary = {}
var _counts: Dictionary = {}
## 加载失败的 cue。空数组 = 四个都在
var _missing: Array[String] = []
var _muted := false


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_step_call_patient = int(Director.Step.CALL)

	var bus_index := AudioServer.get_bus_index(BUS_NAME)
	if bus_index < 0:
		push_warning("[AudioCue] 找不到 SFX 总线，退回 Master")
		bus_index = 0

	for cue in SFX_PATHS:
		var path := String(SFX_PATHS[cue])
		var stream: AudioStream = load(path) as AudioStream
		if stream == null:
			_missing.append(path)
			push_warning("[AudioCue] 无法加载音效 %s" % path)
			continue
		_streams[cue] = stream
		var p := AudioStreamPlayer.new()
		p.name = "Sfx_%s" % String(cue)
		p.stream = stream
		p.bus = String(BUS_NAME)
		p.volume_db = 0.0
		add_child(p)
		_players[cue] = p
		_counts[cue] = 0

	EventBus.step_changed.connect(_on_step_changed)
	EventBus.screen_content_changed.connect(_on_screen_content_changed)
	EventBus.drug_placed.connect(_on_drug_placed)
	EventBus.drug_delivered.connect(_on_drug_delivered)
	# M26：喇叭
	EventBus.step_branched.connect(_on_step_branched)
	EventBus.counsel_requested.connect(_on_counsel_requested)
	# M31：物件音。全部绑「动作完成的时刻」，不绑步骤迁移 ——
	# 步骤迁移只说明流程走到哪，不说明「刚才那一下有没有发生」
	EventBus.patient_step.connect(_on_patient_step)
	EventBus.drug_picked.connect(_on_drug_picked)
	EventBus.paper_placed.connect(_on_paper_placed)
	EventBus.paper_flying.connect(_on_paper_flying)
	EventBus.paper_lifted.connect(_on_paper_lifted)
	EventBus.speaker_pressed.connect(_on_speaker_pressed)
	EventBus.pack_started.connect(_on_pack_started)
	print("[AudioCue] ready, cues=%d, missing=%d" % [_players.size(), _missing.size()])


# ------------------------------------------------------------------ 播放

## 播放一个 cue。返回 false 表示没响（静音 / 复盘阶段 / 资源缺失）。
##
## **复盘阶段一律不响**（DESIGN_V2 §M20 验收②）：那一刻玩家在看复盘页，
## 任何提示音都会把注意力从文字上拉走，而复盘阶段本来也没有「操作成功」这回事。
func play(cue: StringName) -> bool:
	if _muted:
		return false
	if Director.is_review_open():
		return false
	var p: AudioStreamPlayer = _players.get(cue)
	if p == null:
		return false
	p.play()
	_counts[cue] = int(_counts.get(cue, 0)) + 1
	return true


func _on_step_changed(step: int, _payload: Dictionary) -> void:
	# 叫号：两声短促电子提示。这是唯一由「步骤迁移」直接驱动的音效 ——
	# 其余三个都绑在设备/动作的完成时刻上，那些时刻比步骤迁移更准
	if step == _step_call_patient:
		play(&"call")


func _on_screen_content_changed(content_id: StringName) -> void:
	# 显示器内容切换里只有两种是「扫描成功」：
	#   prescription ← 接单扫描完成（进入取药步）
	#   checkout     ← 出库扫描完成（进入交付步）
	# idle 是复位，不响 —— 复位时响一声会被当成「刚才那步成功了」
	match String(content_id):
		"prescription", "checkout":
			play(&"beep")


func _on_drug_placed() -> void:
	play(&"place")


func _on_drug_delivered() -> void:
	play(&"deliver")


## 拦截分支：劝离音。绑 `step_branched` 而不是 `step_changed` ——
## 拦截与「正常交付回待机」在 step_changed 上完全一样（都回 IDLE），
## 只有分支信号分得开。
func _on_step_branched(branch: StringName) -> void:
	if branch == &"intercept":
		play(&"intercept")


## 告知用法：广播音。与交代面板同时发生 —— 声音说「有广播」，
## 面板说「广播了什么」。喇叭本身不念字句（需求 §6.2）。
func _on_counsel_requested() -> void:
	play(&"counsel")


# ------------------------------------------------------- 物件音（M31）

func _on_patient_step() -> void:
	play(&"step")


## 取药：拿对拿错**同一份资源**（需求 §8.2）。
## 这个回调不收任何参数 —— 接收端没有「对不对」这个概念，想区分也做不到。
func _on_drug_picked() -> void:
	play(&"pick")


func _on_paper_placed() -> void:
	play(&"paper_place")


func _on_paper_flying() -> void:
	play(&"paper_fly")


func _on_paper_lifted() -> void:
	play(&"paper_lift")


func _on_speaker_pressed() -> void:
	play(&"speaker_click")


## 打包：绑 `pack_started`（袋口刚张开）而不是 `checkout_started`（玩家按下那一刻）。
## 一个动作走三段，声音要落在「打包」这一段 —— 按下就响会变成「扫描仪咔了一声」
func _on_pack_started() -> void:
	play(&"pack")


# ------------------------------------------------------------------ 静音

func is_muted() -> bool:
	return _muted


## F4 切换。同时设总线静音与标志位：
##   标志位让 `play()` 直接返回 false（否则静音期间计数还在涨，验收会误判）；
##   总线静音让**已经在响**的声音立刻断掉 —— 这才是「静音」的语义。
func toggle_mute() -> void:
	set_muted(not _muted)


func set_muted(on: bool) -> void:
	_muted = on
	var bus_index := AudioServer.get_bus_index(BUS_NAME)
	if bus_index >= 0:
		AudioServer.set_bus_mute(bus_index, on)
	if on:
		for p in _players.values():
			if (p as AudioStreamPlayer).playing:
				(p as AudioStreamPlayer).stop()
	EventBus.toast.emit("音效已关闭   [F4]" if on else "音效已开启   [F4]")


func _unhandled_input(event: InputEvent) -> void:
	if not event.is_action_pressed("toggle_mute"):
		return
	toggle_mute()
	get_viewport().set_input_as_handled()


# ------------------------------------------------------------ 验收用读接口

func play_count(cue: StringName) -> int:
	return int(_counts.get(cue, 0))


func total_plays() -> int:
	var n := 0
	for c in _counts.values():
		n += int(c)
	return n


func reset_counts() -> void:
	for c in _counts.keys():
		_counts[c] = 0


func cue_ids() -> Array[StringName]:
	var out: Array[StringName] = []
	for c in SFX_PATHS.keys():
		out.append(c)
	return out


func missing_streams() -> Array[String]:
	var out: Array[String] = []
	out.assign(_missing)
	return out


func stream_of(cue: StringName) -> AudioStream:
	return _streams.get(cue) as AudioStream


func player_of(cue: StringName) -> AudioStreamPlayer:
	return _players.get(cue) as AudioStreamPlayer


## 场景里全部播放器。验收断言「没有循环播放、没有 BGM」用
func all_players() -> Array[AudioStreamPlayer]:
	var out: Array[AudioStreamPlayer] = []
	for p in _players.values():
		out.append(p as AudioStreamPlayer)
	return out
