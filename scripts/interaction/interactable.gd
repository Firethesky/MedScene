class_name Interactable
extends Area3D
## 所有可交互 3D 物件的基类（M5 · T5.1）
##
## 交互契约（DESIGN M5）：id / 提示文案 / 可用条件 / 执行回调。
## 任何 3D 物件想被「对准 + 按 F」，就挂这个脚本，不写第二套输入路径。
##
## 为什么继承 Area3D 而不是 Node3D：
##   交互命中靠的是「比模型大一圈」的不可见代理体（DESIGN M5 的关键细节）。
##   Area3D 自带形状与层，代理体就是这个节点本身，不用再挂一个隐藏碰撞体；
##   它也不参与刚体物理，不会被玩家「撞到」或推动。
##
## 为什么走物理射线而不是 Area3D 的 input_event：
##   本项目是「屏幕中心对准」，而默认光标可见（决策 A），
##   鼠标位置与视线方向并不一致，input_event 的命中点没有意义。

## 物理层掩码：第 3 层 = interactable。
## Interactor 的射线只查这一层，所以墙、台面、设备这些普通静态几何
## 既不会挡住射线，也不会被误命中 —— 这是「代理碰撞优先命中」的实现方式。
const LAYER_MASK := 1 << 2

## 唯一标识，供 Director / M10 判断「这一步要操作的是哪个物件」
@export var id: StringName = &""
## 动作名，显示为「按 F · <动作名>」。只写动作，不写操作方式（F 由 UI 统一加）
@export var prompt_text: String = "操作"
## 允许交互的流程步骤，取 Director.Step 枚举值；-1 = 任何步骤都允许
@export var required_step: int = -1
## 步骤不匹配时给出的提示文案（门禁式 toast，DESIGN §5.1-3）
@export var blocked_text: String = "现在不需要操作这个"
## 临时禁用（例如药盒已取走）。与 required_step 是两回事：
## required_step 表达「流程还没到」，enabled 表达「这个物件本身失效了」
@export var enabled: bool = true

## 高亮色。刻意用低饱和青色而不是描边：
## 描边需要额外的 pass 与法线外扩，灰盒阶段的收益抵不上成本（T5.3 二选一，不叠加）
@export var highlight_color: Color = Color(0.10, 0.60, 0.70)
@export var highlight_energy: float = 0.55
@export var pulse_hz: float = 2.2

## 交互成功时发射，payload 是 id。M10 的业务动作可以订阅，也可以直接赋 on_interact
signal interacted(id: StringName)

# ---------------------------------------------------------------- 名称标签（M15）
#
# 与「按 F · 取药」的提示是两件事，不要合并：
#   提示回答「能做什么」（动作），标签回答「这是什么」（名字）。
#   合并成一行，1.3 m 外的长药名会把操作提示挤到看不清。
#
# 默认空字符串 = 不建标签。药盒已经有自己的 Label3D（药名），
# 再挂一个只会重叠 —— 需要标签的物件显式赋值即可。

## 标签文本。空则不建
@export var label_text: String = ""
## 相对物件原点的偏移。默认抬到代理体上沿之外，避免和物件本身重叠
@export var label_offset: Vector3 = Vector3(0.0, 0.22, 0.0)
## 字号（Label3D 的像素字号）与像素尺寸的乘积决定世界尺寸
@export var label_font_size: int = 40
@export var label_pixel_size: float = 0.0008
@export var label_color: Color = Color(0.86, 0.94, 1.0)

var _label: Label3D

## 执行回调。两条路都支持：
##   1. 子类覆盖 _on_interact()
##   2. 运行时直接给 on_interact 赋值一个 Callable（验收场景与 M10 走这条，
##      避免为每个物件建一个脚本文件）
var on_interact: Callable = Callable()

var _highlighted := false
var _mats: Array[StandardMaterial3D] = []
var _phase := 0.0


func _ready() -> void:
	# 层与掩码在 _ready 里强制写死，不依赖编辑器里的勾选 ——
	# 漏勾一层就静默不响应，是这类框架最常见的排查成本
	collision_layer = LAYER_MASK
	collision_mask = 0
	monitoring = false
	input_ray_pickable = false
	_collect_materials()
	build_label()
	set_process(false)


# ------------------------------------------------------------------ 名称标签

## 建（或重建）名称标签。公开是为了让验收脚本改完 `label_text` 后能重建，
## 也方便 M16 换文案时复用同一处逻辑。
##
## 字体必须**显式赋 SystemFont**：Label3D 默认字体与 UI 的 Theme 不是一套，
## 裸机导出时默认字体可能缺字（DESIGN_V2 §5.2-B3）。这里与 build_theme.gd
## 用同一份字体回退链，全项目只有一条中文字体路径要维护。
func build_label() -> void:
	if _label != null and is_instance_valid(_label):
		_label.queue_free()
		_label = null
	if label_text.is_empty():
		return
	var l := Label3D.new()
	l.name = "NameLabel"
	l.text = label_text
	l.font = _system_font()
	l.font_size = label_font_size
	l.pixel_size = label_pixel_size
	l.modulate = label_color
	l.outline_size = 8
	l.outline_modulate = Color(0.03, 0.05, 0.07, 0.85)
	l.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	l.no_depth_test = false
	l.position = label_offset
	l.visible = false          # 对准时才显示（见 set_highlight）
	add_child(l)
	_label = l


## 与 UI 主题同源的系统字体（回退链见 `scripts/util/med_font.gd`）。
##
## M16 起字体链收进 MedFont：UI Theme、3D 名称标签、步骤指引三处共用一份，
## 改字体只改一个地方。这里保留方法壳，因为它是这个类的公开契约。
##
## M29：3D 名称标签一律走距离场字形。名称标签是 billboard + 8 px 描边，
## 位图字形在 1.3 m 处被缩小到 18 px 时边缘会糊；距离场与视角、距离无关。
func _system_font() -> SystemFont:
	return MedFont.system_font(400, true)


## 当前标签（无则 null），供验收读取
func get_label() -> Label3D:
	return _label


# ------------------------------------------------------------------ 可用性

## 当前是否可交互。Interactor 不判断业务，只问这一句。
func is_available() -> bool:
	if not enabled:
		return false
	if required_step >= 0 and Director.current_step != required_step:
		return false
	return _extra_available()


## 子类可覆盖的附加条件（例如「清单未勾完不允许放入扫描区」）
func _extra_available() -> bool:
	return true


# -------------------------------------------------------------------- 执行

## 执行一次交互。返回是否真的执行了 —— 返回 false 时状态不得有任何变化。
func execute() -> bool:
	if not is_available():
		EventBus.step_blocked.emit(blocked_text)
		return false
	if on_interact.is_valid():
		on_interact.call(self)
	_on_interact()
	interacted.emit(id)
	return true


## 子类覆盖点
func _on_interact() -> void:
	pass


## 提示文案，形如「按 F · 叫号」（T5.4）
func get_prompt() -> String:
	return "按 F · %s" % prompt_text


# -------------------------------------------------------------------- 高亮

## 对准 / 移开时由 Interactor 调用。
## 用自发光脉冲而不是描边：不新增 pass，灰盒与最终材质都能用。
##
## M15：同时控制名称标签的显隐。标签只在「对准」时出现 ——
## 满屏常驻名字牌会把场景变成说明书，反而看不清哪里可以操作。
func set_highlight(on: bool) -> void:
	if _highlighted == on:
		return
	_highlighted = on
	_phase = 0.0
	set_process(on)
	if _label != null and is_instance_valid(_label):
		_label.visible = on
	if not on:
		_apply_energy(0.0)


func _process(delta: float) -> void:
	_phase += delta
	# 0 → energy 的正弦呼吸，最低点回到 0，避免「对准了却看不出变化」
	_apply_energy(highlight_energy * (0.5 - 0.5 * cos(_phase * TAU * pulse_hz)))


func _apply_energy(e: float) -> void:
	for m in _mats:
		m.emission_energy_multiplier = e


# ------------------------------------------------------------ 材质采集与复制

## 把自身及所有子 MeshInstance3D 的材质复制一份，改成可发光的独立实例。
## 必须复制：共享材质改一处会全场景一起亮。
func _collect_materials() -> void:
	var stack: Array[Node] = [self]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		if n is MeshInstance3D:
			_prepare_mesh(n as MeshInstance3D)
		for c in n.get_children():
			stack.append(c)


func _prepare_mesh(mi: MeshInstance3D) -> void:
	var mesh: Mesh = mi.mesh
	if mesh == null:
		return
	for s in mesh.get_surface_count():
		var src: Material = mi.get_surface_override_material(s)
		if src == null:
			src = mesh.surface_get_material(s)
		# 只处理 StandardMaterial3D。着色器材质不动 —— 换成 Standard 会改变外观，
		# 宁可这个物件没有高亮，也不要它突然变个样。
		if not (src is StandardMaterial3D):
			continue
		var dup: StandardMaterial3D = (src as StandardMaterial3D).duplicate() as StandardMaterial3D
		dup.emission_enabled = true
		dup.emission = highlight_color
		dup.emission_energy_multiplier = 0.0
		mi.set_surface_override_material(s, dup)
		_mats.append(dup)
