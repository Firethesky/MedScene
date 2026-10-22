extends Node3D
## 药房工位业务动作（M10 · T10.1–T10.8）
##
## 职责边界只有一条：**它做动作，不做判断**。
## 「现在该做什么」是 Director 的事；这里只负责「按 F 之后世界里发生什么」。
## 一旦这条边界模糊（比如在某个回调里顺手改 current_step），M8 的迁移表就形同虚设。
##
## 它建三类东西：
##   1. 5 个交互代理（叫号面板 / 处方单 / 扫描仪 / 扫描区 / 交付区）——
##      「对准 + 提示 + 按 F」的契约全部由 Interactable 保证，这里只填「哪一步做什么」；
##   2. 按 .tres 处方生成的药盒，摆在 cabinet_slot 指向的格位（数据驱动，不写死坐标）；
##   3. 设备反馈：叫号面板亮度、扫描仪灯带闪光、扫描区里的药品排列。
##
## 为什么交互代理是「不可见碰撞体 + 让设备本身发光」而不是贴一块青色面片：
## 代理体不可见，让它自己发光等于没有反馈；把高亮作用到设备材质上，
## 观众看到的是「扫描仪在亮」，而不是「扫描仪上贴了张会亮的纸」。

## 处方单的场景（M24）。纸自带 SubViewport 与命中代理的绑定，
## Station 只负责「按锚点把它摆好」，不参与三态逻辑
const PAPER_SCENE := "res://scenes/rx_paper.tscn"

## 形似药相对目标药的横向偏移（M18 / M29）。
## 0.19 m：两盒各 0.18 m 宽（M29 放大），中间留 1 cm 缝 ——
## 够近才像「拿错」，够开才看得出是两个盒子。
## 往 +X 偏是因为格位标签板在 -0.24 处（`build_scene.gd` 的 LabelPlate），往左会压住它。
const DECOY_OFFSET_X := 0.19

## 一个格位里三盒的横向位置（相对格位中心）。真药取其中一个，
## 两盒形似药占另外两个 —— 见 `_rebuild_boxes` 里「真药位置按药错开」的注释。
const CLUSTER_SLOTS: Array[float] = [-0.19, 0.0, 0.19]

## 暂存区三盒的横向间距（M10 定 0.14，M29 随盒宽放大改 0.20）。
## 判据是「大于盒宽」：盒宽 0.18 时间距 0.14 会让三盒互相压住，
## 远看是一坨白块 —— 正是 M10 当年写「间距必须大于盒宽」要避免的现象。
const STAGING_PITCH := 0.20

const PLACE_ARC := 0.16
const DELIVER_ARC := 0.24

## 三个时长都做成变量：验收要把它们压到几十毫秒（headless 下 delta 走得慢），
## M11 的节奏校准也要调它们。写死成 const 会逼着改代码。
##
## M11 校准（T11.4）：取药 0.45→0.55、归位 0.32→0.40、交付 0.55→0.70、闪光 0.42→0.50。
## 依据不是「好看」，是讲解节奏 —— 每次动作的动画要能盖住一句话的开头，
## 太短则讲解被打断，太长则演示者要等画面。
@export var pick_time := 0.55
@export var place_time := 0.40
@export var deliver_time := 0.70
## 扫描灯带闪一下的时长
@export var flash_time := 0.50

## M27 三段时序。全部 @export：验收要把它们压到几十毫秒，
## 否则 `verify_m27` 每跑一次打包就要等 1.5 s。
## 0.40 / 0.50 / 0.60 是 DESIGN_V3 §2-M27 定的节奏：
## 飞行要看得清「药在移动」，扫描要有停顿（观众读到「在扫」），
## 打包最长（袋子张开 → 三盒进袋 → 折口）。
@export var scan_time := 0.50
@export var pack_time := 0.60

var _main: Node3D
var _boxes: Array[DrugBox] = []
## 形似药（M18）。与 `_boxes` 一起重建 —— 它们必须成对出现，
## 分开管理迟早出现「药盒换了、旁边的形似药还是上一轮的」。
var _decoys: Array[DrugDecoy] = []

var _call_proxy: StepProxy
var _beam_proxy: StepProxy
## 纸质清单（M24）。纸与命中代理是两个节点：纸负责视觉与三态，
## 代理必须是 Station 的直接子节点（6 个既有脚本按名字取它），
## 所以两者的关系是「代理绑定纸」，不是父子
var _paper: RxPaper
var _rx_hit: RxPaperHit
## 喇叭（M26）：一个物件两个步骤两个动作 —— 核对不符时劝离、交付前告知用法
var _speaker_proxy: StepProxy
## 喇叭口的材质。高亮作用在它上面，见 `_build_speaker()`
var _speaker_mat: StandardMaterial3D
## 纸袋（M27）。打包阶段建、交付或复位时清
var _bag: Node3D

## 重建代数：交付飞行的收尾协程只在「期间没有重建过」时才销毁药盒，
## 否则会把下一轮刚建出来的盒子删掉
var _gen := 0


func _ready() -> void:
	_main = get_parent() as Node3D
	if _main == null:
		push_error("[M10] Station 必须挂在 Main 下")
		return

	_build_paper()
	_build_speaker()
	_build_proxies()
	_rebuild_boxes()

	EventBus.step_changed.connect(_on_step_changed)
	EventBus.step_leaving.connect(_on_step_leaving)
	EventBus.round_reset.connect(_on_round_reset)
	EventBus.checkout_started.connect(_on_checkout_started)
	_update_equipment(int(Director.current_step))


# ------------------------------------------------------------------ 交互代理

func _build_proxies() -> void:
	# 叫号面板：待机步才可交互
	_call_proxy = _proxy("CallPanelHit", _anchor("CallPanel") + Vector3(0.0, 0.05, 0.0),
		Vector3(0.26, 0.20, 0.24), _glow("Equipment/CallPanelButton/Mesh"), "叫号面板",
		{Director.Step.IDLE: &"call"},
		{Director.Step.IDLE: "叫号"})

	# 喇叭（M26）：窗台上，两个步骤两个动作。几何由 `_build_speaker()` 建好，
	# 这里只补「哪一步做什么」。
	#
	# `intercept` 只在姓名不符时可用 —— 守卫在 Director 里，
	# 代理通过 `_extra_available()` 问同一个接口（见 step_proxy.gd）
	_speaker_proxy = _proxy("SpeakerHit", _anchor("DeliveryArea") + Vector3(0.55, 0.03, 0.0),
		Vector3(0.20, 0.18, 0.20), _speaker_mat, "喇叭",
		{Director.Step.VERIFY_ID: &"intercept", Director.Step.DELIVER: &"counsel"},
		{Director.Step.VERIFY_ID: "劝离患者", Director.Step.DELIVER: "告知用法"})
	# M31：按键音由「拥有喇叭的模块」转发 —— StepProxy 不认识喇叭，
	# 它只知道「有人按了」；把「这是喇叭」这件事留在 Station 里
	_speaker_proxy.pressed.connect(func() -> void: EventBus.speaker_pressed.emit())

	# 纸质清单（M24）：三态与命中代理都由 `_build_paper()` 建好。
	# 不是「步骤 → 动作」的一对一映射（见 rx_paper_hit.gd 的说明）。

	# 扫描仪：第 6 步的结束动作「扫描出库并打包」。
	# 第三轮把 V2 的「放入扫描区 + 扫描出库」两格合并成这一处，
	# 三阶段时序（飞行 / 扫描 / 打包）由 M27 补齐；现在按一次即完成。
	_beam_proxy = _proxy("ScannerHit", _anchor("Scanner"), Vector3(0.38, 0.24, 0.30),
		_glow("Equipment/ScannerBeam/Mesh"), "扫描仪",
		{Director.Step.PICK: &"checkout"},
		{Director.Step.PICK: "扫描出库并打包"})

	# 扫描区：第三轮不再有独立动作（放入扫描区已并入出库）。
	# 保留代理节点是为了 M27 的打包动画有一个可寻址的落点；
	# actions 为空 = 永远不可交互，射线不会停在它上面。
	_proxy("ScanAreaHit", _anchor("ScanArea") + Vector3(0.0, 0.04, 0.0),
		Vector3(0.36, 0.12, 0.28), _glow("Equipment/ScanZone/Mesh"), "扫描区",
		{}, {})

	# 交付区：窗口台面
	_proxy("DeliveryHit", _anchor("DeliveryArea") + Vector3(0.0, 0.04, 0.0),
		Vector3(0.40, 0.12, 0.26), _glow("Equipment/DeliveryZone/Mesh"), "交付区",
		{Director.Step.DELIVER: &"deliver"},
		{Director.Step.DELIVER: "交付"})


func _proxy(n: String, pos: Vector3, size: Vector3, glow: StandardMaterial3D,
		label: String, actions: Dictionary, prompts: Dictionary) -> StepProxy:
	var p := StepProxy.new()
	p.name = n
	p.actions = actions
	p.prompts = prompts
	p.prompt_text = label
	p.blocked_text = "现在不需要操作%s" % label
	p.highlight_energy = 0.9
	p.glow_material = glow
	# 基准亮度从材质现值起步：扫描区/交付区本来就是自发光的青色面，
	# 从 0 起步会让「对准」变成「先变黑再亮」，闪一下很难看
	p.base_energy = glow.emission_energy_multiplier if glow != null else 0.0

	var cs := CollisionShape3D.new()
	cs.name = "Hit"
	var shape := BoxShape3D.new()
	shape.size = size
	cs.shape = shape
	p.add_child(cs)

	add_child(p)
	p.global_position = pos
	return p


# -------------------------------------------------------------------- 药盒

func _rebuild_boxes() -> void:
	_gen += 1
	for b in _boxes:
		if is_instance_valid(b):
			b.kill_flight()
			b.queue_free()
	_boxes.clear()
	for d in _decoys:
		if is_instance_valid(d):
			# 形似药 M25 起也会飞（取 / 放回），重建前必须先杀补间 ——
			# 否则那条补间会在下一帧去写一个已释放的节点
			d.kill_flight()
			d.queue_free()
	_decoys.clear()

	var rx: Prescription = Director.prescription
	if rx == null:
		push_error("[M10] 处方为空，药盒无法生成")
		return

	for i in rx.drugs.size():
		var d: Drug = rx.drugs[i]
		if d == null:
			continue
		var b := DrugBox.new()
		b.name = "DrugBox_%d" % (i + 1)
		b.setup(d, i)
		# 暂存区按固定槽位排开（M25）：三盒飞到同一个点会完全重叠，
		# 远看是一坨白方块，近看是 z-fighting。
		# 用**固定槽位**而不是「按已取数量居中」：后者在「取错 → 放回 → 再取」
		# 的路径上会让盒子左右跳 —— 玩家刚放回一盒，剩下的盒子整体挪一下。
		b.staging_pos = _staging_slot_pos(i)
		b.flight_time = pick_time
		add_child(b)
		# 盒底贴着层板：锚点给的是层板高度，盒子的原点在几何中心
		# 三盒在格位里按 0.19 m 等距排开，**真药的位置按药错开**：
		# 第 1 味靠左、第 2 味居中、第 3 味靠右。
		#
		# 为什么不错开：三簇都让真药居中，观众看两轮就会总结出「拿中间那盒」——
		# 那正好绕过了这一轮要证明的事（必须看清药名与规格）。
		# 错开之后，三次取药分别落在左/中/右，动作本身就在说「他在读标签」。
		#
		# 为什么不是三盒一路向右：最外一盒决定「九盒同屏」的可读性下限
		# （±0.19 m 时 13.9 px，0.38 m 时只有 12.6 px，低于判据）。
		var real_slot: int = i % CLUSTER_SLOTS.size()
		b.global_position = _slot_pos(d.cabinet_slot) \
			+ Vector3(CLUSTER_SLOTS[real_slot], DrugBox.SIZE.y * 0.5, 0.0)
		# 放回时要飞回原格位（M25）。记的是摆好之后的坐标，
		# 不是格位锚点 —— 三盒在格位里各有各的横向偏移
		b.cabinet_pos = b.global_position
		# M11：离柜时在格位口打一圈扩散环。绑定盒子本身而不是步骤信号 ——
		# 取药是逐盒发生的，用步骤信号只能响一次
		b.interacted.connect(_on_box_taken.bind(b))
		_boxes.append(b)

		# 形似药（M18 / M29）：同格位并排，真药在中间、形似药一左一右。
		# 放在药盒定位之后再摆，否则拿到的是盒子还没落到格位时的原点坐标。
		#
		# 为什么左右对称而不是三盒一路向右：最外一盒决定了「九盒同屏」的可读性下限
		# （0.19 m 偏移时 13.9 px，0.38 m 时只有 12.6 px，低于判据）。
		# 对称摆法把最外盒钉在 ±0.19，同时真药居中，视觉上也更像真实货架。
		var variants: Array[Dictionary] = d.decoy_items()
		var free_slots: Array[float] = []
		for si in CLUSTER_SLOTS.size():
			if si != real_slot:
				free_slots.append(CLUSTER_SLOTS[si])
		for k in variants.size():
			var decoy := DrugDecoy.new()
			decoy.name = "DrugDecoy_%d_%d" % [i + 1, k + 1]
			decoy.setup(d, i, k)
			decoy.flight_time = pick_time
			add_child(decoy)
			var dx: float = free_slots[k] if k < free_slots.size() else 0.0
			decoy.global_position = _slot_pos(d.cabinet_slot) \
				+ Vector3(dx, DrugBox.SIZE.y * 0.5, 0.0)
			# M25：形似药也可取、可放回 —— 与真药同一套坐标契约
			decoy.cabinet_pos = decoy.global_position
			decoy.staging_pos = _staging_slot_pos(3 + i * 2 + k)
			decoy.interacted.connect(_on_box_taken.bind(decoy))
			_decoys.append(decoy)


## 暂存区的第 n 个固定槽位（3 列 × 3 行，槽距 0.20 m / 行距 0.18 m）。
##
## 3 列与 STAGING_PITCH 一致：三盒真药正好占满第一行，与 M10 的观感相同。
## 形似药（最多 6 盒）落到第二、三行 —— 它们只是「被错拿的东西」，
## 不需要和真药抢前排。
func _staging_slot_pos(slot: int) -> Vector3:
	var col: int = slot % 3
	var row: int = slot / 3
	return _anchor("DrugStaging") + Vector3(
		(float(col) - 1.0) * STAGING_PITCH,
		DrugBox.SIZE.y * 0.5 + 0.005,
		-float(row) * 0.18)


func _slot_pos(slot: int) -> Vector3:
	var s: int = clampi(slot, 1, 3)
	var m: Node3D = _main.get_node_or_null("Anchors/CabinetSlot_%d" % s) as Node3D
	if m == null:
		push_error("[M10] 缺少锚点 CabinetSlot_%d" % s)
		return Vector3.ZERO
	return m.global_position


# ------------------------------------------------------------ 步骤钩子

func _on_step_changed(step: int, _payload: Dictionary) -> void:
	_update_equipment(step)
	match step:
		Director.Step.TAKE_RX:
			# 接单：清单面板（M24 起转 dev-only）被动展开，不占 UI 锁。
			# 占锁就转不了身，而取药要转身面向药柜。
			EventBus.panel_requested.emit(&"checklist", true, true)
		Director.Step.PICK:
			# 取药步保持清单可见（第三轮它是纸，不是面板；这里只管 dev 面板）
			EventBus.panel_requested.emit(&"checklist", true, true)
			_pulse(_anchor("Scanner") + Vector3(0.0, 0.12, 0.0),
				PulseRing.DEFAULT_COLOR, 0.10, 0.40, 0.55)
		Director.Step.DELIVER:
			# 第三轮：扫描打包在进入交付前已经完成，这里只做视觉收尾。
			# **归位不在这里** —— 它由 `checkout_started` 触发（玩家按扫描台那一刻）。
			# 两处都调会让落位音响两次（实测：place 计数 2）。
			EventBus.panel_requested.emit(&"checklist", false, true)
			_flash_beam()
			_pulse(_anchor("Scanner") + Vector3(0.0, 0.12, 0.0),
				Color(0.86, 0.94, 1.0), 0.10, 0.44, 0.55)
		_:
			pass


func _on_step_leaving(step: int) -> void:
	if step == Director.Step.DELIVER:
		_deliver()


func _on_checkout_started() -> void:
	_arrange_on_scan_area()


func _on_round_reset() -> void:
	# 纸袋必须先清：它是打包协程建的，复位时协程已被 `_gen` 作废，
	# 没人会再来收拾它 —— 留着就是「下一轮开局桌上多一个袋子」
	_clear_bag()
	_rebuild_boxes()
	_update_equipment(int(Director.current_step))


# ---------------------------------------------------- 设备状态（T10.1 / T10.6）

func _update_equipment(step: int) -> void:
	# 叫号面板：待机时亮（提示「可以按」），叫过之后暗下去
	if _call_proxy != null:
		_call_proxy.base_energy = 1.5 if step == Director.Step.IDLE else 0.25
	if _beam_proxy != null:
		_beam_proxy.base_energy = _beam_base(step)
	# 纸质清单（M24）：第 4、5 步亮起来，提示「这张纸现在可以点」。
	# 纸自己知道此刻该说「取清单」还是「举起细看」，这里只给基准亮度
	if _rx_hit != null:
		_rx_hit.base_energy = 1.2 if (step == Director.Step.TAKE_RX
			or step == Director.Step.VERIFY_ID) else 0.0
	# 喇叭（M26）：用 `is_available()` 而不是「步骤对不对」——
	# 相符轮次里 `intercept` 被守卫拒掉，喇叭就该是暗的，
	# 亮着等于暗示「这里可以按」
	if _speaker_proxy != null:
		_speaker_proxy.base_energy = 1.2 if _speaker_proxy.is_available() else 0.0


func _beam_base(step: int) -> float:
	# 取药步亮（提示「扫这里出库」），交付步保持亮（刚扫完）
	return 1.1 if step == Director.Step.PICK or step == Director.Step.DELIVER else 0.45


## 灯带闪一下（T10.6 的「灯光/微动画」）。
## 驱动的是代理的 base_energy 而不是材质本身 —— 玩家此刻正对着扫描仪，
## 高亮脉冲每帧都在写材质，直接 Tween 材质会被逐帧覆盖，闪不出来。
func _flash_beam() -> void:
	if _beam_proxy == null:
		return
	var tw := create_tween()
	tw.tween_property(_beam_proxy, "base_energy", 5.0, flash_time * 0.35)
	tw.tween_property(_beam_proxy, "base_energy", _beam_base(int(Director.current_step)),
		flash_time * 0.65)


# --------------------------------------------- 反馈（M11 · T11.3，无音效）

## 药盒离柜：在格位口打一圈扩散环。
##
## 绑在盒子自己的 interacted 信号上，而不是步骤信号 ——
## 取药是**逐盒**发生的，用步骤信号只能响一次，第 2、3 盒会静默。
##
## 环要**立在柜面前**：药柜是竖着的，水平环从平视角度看只有一条线；
## 位置还要往房间方向挪 10 cm，否则环长大会穿进层板与柜侧板，只剩一牙月牙。
func _on_box_taken(_id: StringName, box: DrugBox) -> void:
	if not is_instance_valid(box):
		return
	# 放回柜台不在这里打环：环是「从柜上取下」的反馈，
	# 给放回也打一个会让「取」和「放」看起来是同一个动作
	if box.is_returning() or box.is_staged():
		return
	_pulse(box.global_position + Vector3(0.0, 0.0, -0.10), PulseRing.DEFAULT_COLOR,
		0.05, 0.24, 0.42, Vector3(0.0, 0.0, -1.0))


## 扩散环的统一入口。颜色与尺度集中在 Station，调用点只写「哪里响」。
func _pulse(pos: Vector3, color: Color, start: float, end: float, dur: float,
		normal: Vector3 = Vector3.ZERO) -> void:
	PulseRing.spawn(self, pos, color, start, end, dur, normal)


## 当前存活的扩散环数量（验收用：确认反馈真的产生了，且会自己消失）
func pulse_count() -> int:
	var n := 0
	for c in get_children():
		if c is PulseRing:
			n += 1
	return n


# --------------------------------------------- 药品动作（T10.3 / T10.5 / T10.7）

## 扫描出库并打包（M27）：一个动作三段动画。
##
##   阶段 1 飞行（place_time 0.40）  已取的药从暂存区飞到扫描区
##   阶段 2 扫描（scan_time  0.50）  灯带闪、屏幕切「已出库」
##   阶段 3 打包（pack_time  0.60）  纸袋张开 → 药飞进袋 → 袋口折上
##
## 三段演完才提交 `pack_done`，步骤条在此之前一直停在取药 ——
## 玩家按下的瞬间就跳到「交付」的话，画面上的药还在半空（验收 ④）。
##
## **只搬「已取」的盒子**（`is_taken()`）：需求 §4.3 说系统不数数，
## 取了两盒也能扫描交付；柜上没拿的那盒必须留在柜上，
## 不能被这一趟顺手捎走 —— 那会让「缺药」这个错误在画面上消失。
func _arrange_on_scan_area() -> void:
	_gen += 1
	var gen := _gen
	var base: Vector3 = _anchor("ScanArea") + Vector3(0.0, DrugBox.SIZE.y * 0.5 + 0.01, 0.0)

	var picked: Array[DrugBox] = []
	for b in _boxes:
		if is_instance_valid(b) and b.is_taken():
			picked.append(b)
	var n := picked.size()

	# 阶段 1：飞行
	for i in n:
		picked[i].move_to(base + _row_offset(i, n, 0.14), PLACE_ARC, place_time)
	await get_tree().create_timer(place_time + 0.05).timeout
	if gen != _gen:
		return
	# 落位之后再响一次：飞行途中打环会被盒子挡住，落定那一刻才看得清
	_pulse(base + Vector3(0.0, 0.01, 0.0), PulseRing.DEFAULT_COLOR, 0.08, 0.26, 0.45)
	# M20：落位音与扩散环同一时刻。两者都是「落定了」的反馈，
	# 差一帧就会被听成两件事
	EventBus.drug_placed.emit()

	# 阶段 2：扫描
	_flash_beam()
	await get_tree().create_timer(scan_time).timeout
	if gen != _gen:
		return

	# 阶段 3：打包
	EventBus.pack_started.emit()
	# 纸袋落在扫描区台面上（不是「药盒中心高度」）：用 ScanArea 锚点本身，
	# 不用 base —— base 抬了半个盒高，袋底会浮在台面上方 5 cm
	_open_bag(_anchor("ScanArea"))
	await get_tree().create_timer(pack_time * 0.45).timeout
	if gen != _gen:
		return
	var bag_pos: Vector3 = base + Vector3(0.0, 0.10, 0.0)
	for i in n:
		picked[i].move_to(bag_pos + Vector3(0.0, 0.0, 0.01 * float(i)), 0.05,
			pack_time * 0.45)
	await get_tree().create_timer(pack_time * 0.55 + 0.05).timeout
	if gen != _gen:
		return
	_close_bag()
	for b in picked:
		if is_instance_valid(b):
			b.seal_in_bag()
	EventBus.pack_finished.emit()
	Director.request(&"pack_done")


## 纸袋（M27）。打包阶段出现、交付时被递出去。
##
## 为什么用道具而不是「药盒直接消失」：需求 §3.1 末段要的是「扫描出库并打包」，
## 打包如果只是一个延时，观众看到的是三盒药凭空不见 —— 那是「被擦掉」，不是「装起来」。
func _open_bag(base: Vector3) -> void:
	_clear_bag()
	var bag := Node3D.new()
	bag.name = "DrugBag"
	add_child(bag)
	# 袋底贴扫描区台面：Body 的中心在 +0.09，所以根节点就放在台面高度
	bag.global_position = base

	var paper := StandardMaterial3D.new()
	paper.albedo_color = Color(0.88, 0.85, 0.77)
	paper.roughness = 0.92

	var body := MeshInstance3D.new()
	body.name = "Body"
	var bm := BoxMesh.new()
	bm.size = Vector3(0.24, 0.18, 0.14)
	body.mesh = bm
	body.material_override = paper
	bag.add_child(body)
	body.position = Vector3(0.0, 0.09, 0.0)

	# 折口：张开时向上翻 70°，合上时转回 0（平放盖住袋口）
	var flap := MeshInstance3D.new()
	flap.name = "Flap"
	var fm := BoxMesh.new()
	fm.size = Vector3(0.24, 0.012, 0.13)
	flap.mesh = fm
	flap.material_override = paper
	bag.add_child(flap)
	flap.position = Vector3(0.0, 0.18, -0.065)
	flap.rotation_degrees = Vector3(-70.0, 0.0, 0.0)

	bag.scale = Vector3(0.72, 0.72, 0.72)
	var tw := create_tween()
	tw.tween_property(bag, "scale", Vector3.ONE, 0.14).set_ease(Tween.EASE_OUT)
	_bag = bag


func _close_bag() -> void:
	if _bag == null or not is_instance_valid(_bag):
		return
	var flap: Node3D = _bag.get_node_or_null("Flap") as Node3D
	if flap == null:
		return
	var tw := create_tween()
	tw.tween_property(flap, "rotation_degrees:x", 0.0, 0.14)


## 清掉纸袋（复位与交付后各一次）。**不留残影**是验收 ⑤ 的判据：
## 复位时纸袋还在，下一轮开局就多一个袋子，而且它不会自己消失。
func _clear_bag() -> void:
	if _bag != null and is_instance_valid(_bag):
		_bag.queue_free()
	_bag = null


## 交付：药品飞向窗口，患者同时滑出（M9 订阅 step_leaving 做那一半）
##
## 打包过就递纸袋（药已经在里面）；没打包过（跳步/异常路径）退回逐个药盒，
## 不让「交付」这一步因为少了纸袋而什么都不动。
func _deliver() -> void:
	var base: Vector3 = _anchor("DeliveryArea") + Vector3(0.0, DrugBox.SIZE.y * 0.5 + 0.01, 0.0)
	_pulse(base + Vector3(0.0, 0.01, 0.0), Color(0.70, 0.92, 0.78), 0.12, 0.36, 0.60)

	if _bag != null and is_instance_valid(_bag):
		DrugFlight.fly(_bag as Node3D, base + Vector3(0.0, 0.05, 0.0), DELIVER_ARC, deliver_time)
		# 飞完再销毁：交付的观感是「东西被递出去」，中途消失会很怪。
		# 用代数守卫，避免这段时间里 round_reset 重建了药盒、这里把新的删掉。
		var gen := _gen
		await get_tree().create_timer(deliver_time + 0.1).timeout
		if gen != _gen:
			return
		# M20：交付音在销毁之前发。销毁之后再发就是「场景里什么都没有时响一声」
		EventBus.drug_delivered.emit()
		_clear_bag()
		for b in _boxes:
			if is_instance_valid(b):
				b.queue_free()
		_boxes.clear()
		return

	var n := _boxes.size()
	for i in n:
		var b: DrugBox = _boxes[i]
		if not is_instance_valid(b):
			continue
		b.move_to(base + _row_offset(i, n, 0.14), DELIVER_ARC, deliver_time)

	var gen2 := _gen
	await get_tree().create_timer(deliver_time + 0.1).timeout
	if gen2 != _gen:
		return
	EventBus.drug_delivered.emit()
	for b in _boxes:
		if is_instance_valid(b):
			b.queue_free()
	_boxes.clear()


func _row_offset(i: int, n: int, spacing: float) -> Vector3:
	return Vector3((float(i) - (float(n) - 1.0) * 0.5) * spacing, 0.0, 0.0)


# ------------------------------------------------------------ 材质与几何

## 复制设备材质再改：设备材质是共享的，直接改会把所有青色面一起点亮
func _glow(path: String) -> StandardMaterial3D:
	var mi: MeshInstance3D = _main.get_node_or_null(path) as MeshInstance3D
	if mi == null:
		push_error("[M10] 找不到设备网格 %s" % path)
		return null
	var src: StandardMaterial3D = mi.material_override as StandardMaterial3D
	if src == null:
		push_error("[M10] %s 的材质不是 StandardMaterial3D" % path)
		return null
	var dup: StandardMaterial3D = src.duplicate() as StandardMaterial3D
	dup.emission_enabled = true
	mi.material_override = dup
	return dup


## 喇叭（M26）：窗台上一件真实物件，不是「贴在窗台上的代理」。
##
## 四个部件就够读出「这是喇叭」：底座、机身、锥形喇叭口、发声面。
## 口朝 +Z（玩家侧）—— 它是对着药师说话的设备，不是对着患者。
## 自发光只给发声面：整只喇叭一起亮会像一块灯牌，
## 而「对准时亮的是发声的那个面」才读得出「这里会响」。
func _build_speaker() -> void:
	var root := Node3D.new()
	root.name = "Speaker"
	add_child(root)
	root.global_position = _anchor("DeliveryArea") + Vector3(0.55, 0.0, 0.0)

	var dark := StandardMaterial3D.new()
	dark.albedo_color = Color(0.17, 0.19, 0.22)
	dark.roughness = 0.5
	dark.metallic = 0.4

	var base := MeshInstance3D.new()
	base.name = "SpeakerBase"
	var bm := BoxMesh.new()
	bm.size = Vector3(0.14, 0.02, 0.14)
	base.mesh = bm
	base.material_override = dark
	root.add_child(base)
	base.position = Vector3(0.0, 0.012, 0.0)

	var body := MeshInstance3D.new()
	body.name = "SpeakerBody"
	var cm := CylinderMesh.new()
	cm.top_radius = 0.040
	cm.bottom_radius = 0.048
	cm.height = 0.10
	body.mesh = cm
	body.material_override = dark
	root.add_child(body)
	body.position = Vector3(0.0, 0.072, 0.0)

	# 喇叭口：锥面朝 +Z（玩家侧）。CylinderMesh 的轴是 Y，
	# **绕 X 转 +90°** 才让「顶面」（大端）指向 +Z —— 转 −90° 是反的，
	# 从玩家看过去只剩一个直径 4 cm 的小口，像一颗发光的球（第一版就是这样）
	var horn := MeshInstance3D.new()
	horn.name = "SpeakerHorn"
	var hm := CylinderMesh.new()
	hm.top_radius = 0.075
	hm.bottom_radius = 0.022
	hm.height = 0.06
	horn.mesh = hm
	horn.rotation_degrees = Vector3(90.0, 0.0, 0.0)
	horn.material_override = dark
	root.add_child(horn)
	horn.position = Vector3(0.0, 0.072, 0.055)

	var mouth := MeshInstance3D.new()
	mouth.name = "SpeakerMouth"
	var mm := CylinderMesh.new()
	mm.top_radius = 0.062
	mm.bottom_radius = 0.062
	mm.height = 0.004
	mouth.mesh = mm
	mouth.rotation_degrees = Vector3(90.0, 0.0, 0.0)
	root.add_child(mouth)
	mouth.position = Vector3(0.0, 0.072, 0.083)

	_speaker_mat = dark.duplicate() as StandardMaterial3D
	_speaker_mat.albedo_color = Color(0.10, 0.42, 0.50)
	_speaker_mat.emission_enabled = true
	_speaker_mat.emission = Color(0.10, 0.60, 0.70)
	_speaker_mat.emission_energy_multiplier = 0.0
	mouth.material_override = _speaker_mat


## 纸质清单（M24）：实例化纸 + 建命中代理。
##
## 位置全部来自锚点：`DeliveryArea` 给窗台，`PaperDesk` 给桌面正中。
## 纸自己不去房间树里找锚点 —— 那样它就得知道 `Main/Anchors` 的存在，
## 而验收场景里的层级不一定一样（dev 场景多包了一层）。
func _build_paper() -> void:
	var packed: PackedScene = load(PAPER_SCENE)
	if packed == null:
		push_error("[M24] 无法加载 %s" % PAPER_SCENE)
		return
	var p: Node3D = packed.instantiate() as Node3D
	if p == null:
		push_error("[M24] %s 根节点不是 Node3D" % PAPER_SCENE)
		return
	p.name = "RxPaper"
	add_child(p)
	_paper = p as RxPaper
	_paper.setup(_anchor("DeliveryArea"), _anchor("PaperDesk"))

	# 命中代理必须是 Station 的直接子节点：既有脚本按 `Station/RxPaperHit` 取它。
	# 碰撞盒比纸大一圈（0.20 × 0.24 × 0.06），纸厚只有 2 mm ——
	# 按纸的实际厚度做碰撞，射线几乎必然擦过去
	var hit := RxPaperHit.new()
	hit.name = "RxPaperHit"
	hit.prompt_text = "取清单"
	var cs := CollisionShape3D.new()
	cs.name = "Hit"
	var shape := BoxShape3D.new()
	shape.size = Vector3(0.20, 0.24, 0.06)
	cs.shape = shape
	hit.add_child(cs)
	add_child(hit)
	hit.bind(_paper)
	_rx_hit = hit
	_paper.bind_hit(hit)


func _anchor(n: String) -> Vector3:
	var m: Node3D = _main.get_node_or_null("Anchors/" + n) as Node3D
	if m == null:
		push_error("[M10] 缺少锚点 Anchors/%s" % n)
		return Vector3.ZERO
	return m.global_position


# ------------------------------------------------------------------ 对外查询

func drug_boxes() -> Array[DrugBox]:
	return _boxes


func call_proxy() -> StepProxy:
	return _call_proxy


func beam_proxy() -> StepProxy:
	return _beam_proxy


## 按名字取交互代理（M16 步骤指引的取数入口）。
##
## 为什么不给 StepGuide 一个「取药代理」「交付代理」这样的专用接口：
## 指引要指的东西会随步骤表变化，每加一个目标就加一个方法，接口会膨胀成场景树的副本。
## 名字是稳定的（`CallPanelHit` 等），返回类型统一是 Interactable，够用。
##
## M24 起返回类型从 `StepProxy` 放宽到 `Interactable`：纸的代理是 `RxPaperHit`，
## 它不是 StepProxy（一步两个子态，表表达不了）。调用方本来就只当 Node3D 用。
func find_proxy(n: String) -> Interactable:
	var c: Node = get_node_or_null(n)
	return c as Interactable


## 下一盒还没取的药（M16 取药步的动态目标）。全部取完时返回 null。
##
## 判据是 `is_taken()` 而不是「清单勾了几项」：药盒自己知道有没有被取走，
## 清单是另一条通道，两条通道在「取药动画还没落地」的那几帧里会不一致。
func next_pending_box() -> DrugBox:
	for b in _boxes:
		if is_instance_valid(b) and not b.is_taken():
			return b
	return null


## 下一盒是第几盒（1 起）。全部取完返回 0。文案「取药（第 2/3 盒）」用它。
func pending_box_ordinal() -> int:
	var taken := 0
	for b in _boxes:
		if not is_instance_valid(b):
			continue
		if not b.is_taken():
			return taken + 1
		taken += 1
	return 0


## 本轮药盒总数
func pending_box_total() -> int:
	return _boxes.size()


## 当前纸袋（M27）。没有则 null。验收用它断言「打包产生了袋子」「复位清掉了」
func bag() -> Node3D:
	return _bag if _bag != null and is_instance_valid(_bag) else null


## 本轮形似药（M18）。数量等于「配了形似药的药品数」，不是固定 3 ——
## 允许某味药暂时没有形似药，验收按 `has_decoy()` 计数。
func decoys() -> Array[DrugDecoy]:
	return _decoys


## 某味药旁边的形似药（按处方下标）。没配则 null
## 某味药的第一盒形似药（右侧那盒）。保留这个接口是因为 M18 的断言
## 只认「右侧 0.19 m」这一个位置；要遍历全部用 `decoys_for()`。
func decoy_for(index: int) -> DrugDecoy:
	for d in _decoys:
		if is_instance_valid(d) and d.index == index and d.variant == 0:
			return d
	return null


## 某味药的全部形似药（M29 起 2 盒）。顺序与 `Drug.decoy_items()` 一致。
func decoys_for(index: int) -> Array[DrugDecoy]:
	var out: Array[DrugDecoy] = []
	for d in _decoys:
		if is_instance_valid(d) and d.index == index:
			out.append(d)
	return out
