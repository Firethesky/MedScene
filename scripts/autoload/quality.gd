extends Node
## 画质降级档（M12 · T12.2）
##
## 为什么要有这个东西：演示现场是别人的笔记本，不一定是这台 3050 Ti。
## 现场掉帧时最糟的处理是「临场改工程」—— 那时候人在紧张，改错一个参数就演示不了。
## 所以预案必须提前做好，现场只按键切档。
##
## 三档（DESIGN §T12.2 的三条，第三条因不烘焙而替换为「关阴影」）：
##
##   全开   F1  原样：DOF + Glow + SSAO + 筒灯投影 + 2× MSAA
##   关景深 F2  只关 DOF。这是最贵的一项，也是观感损失最小的一项
##              （患者面部靠「不建面部」这条结构约束兜底，见 docs/POLISH.md §2）
##   低配   F3  再关 Glow / SSAO / 筒灯投影 / MSAA。**保留 PatientFill 的投影** ——
##              患者一旦没有投影就会明显「浮」在窗口前（M3 的验收项之一）
##
## 降级顺序的依据是 M3 的逐项成本测量（docs/ART.md §6）：
## DOF 0.77 ms > SSAO 0.53 ≈ Glow 0.51 ms。先砍贵的、观感损失小的。
##
## 为什么做成 Autoload 而不是挂在 HUD 上：档位要能作用于相机、环境、灯光三类节点，
## 挂在哪一层都别扭；而它不持有任何业务状态，做成单例最省事。

enum Tier { FULL = 0, NO_DOF = 1, LOW = 2 }

const TIER_NAMES := {
	Tier.FULL: "全开",
	Tier.NO_DOF: "关景深",
	Tier.LOW: "低配",
}

## 按键 → 档位。用 F1–F3 是因为它们不与演示中的任何操作冲突
const KEYS := {
	KEY_F1: Tier.FULL,
	KEY_F2: Tier.NO_DOF,
	KEY_F3: Tier.LOW,
}

var _tier: int = int(Tier.FULL)
var _base_msaa: int = Viewport.MSAA_2X


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	# 记下项目默认值：全开档必须能「原样还原」，而不是硬编码一份常量 ——
	# 硬编码的话，将来改了 project.godot 的 MSAA，全开档就还原不回去了
	_base_msaa = get_viewport().msaa_3d


func _unhandled_input(event: InputEvent) -> void:
	if not (event is InputEventKey) or not event.pressed or event.echo:
		return
	var k := (event as InputEventKey).keycode
	if not KEYS.has(k):
		return
	apply(KEYS[k])
	get_viewport().set_input_as_handled()


# ------------------------------------------------------------------ 对外接口

func current_tier() -> int:
	return int(_tier)


func tier_name(t: int = -1) -> String:
	var v: int = int(_tier) if t < 0 else t
	return String(TIER_NAMES.get(v, "?"))


## 切档。任何时刻调用都安全：节点缺失时静默跳过该子项，
## 不会因为「场景还没加载完」而报错。
func apply(t: int) -> void:
	_tier = clampi(t, 0, 2)
	var cam := get_viewport().get_camera_3d()
	var env := _environment()
	var downlights := _downlights()

	var dof := _tier == Tier.FULL
	var post := _tier != Tier.LOW

	_set_dof(cam, dof)
	if env != null:
		env.glow_enabled = post
		env.ssao_enabled = post
	for l in downlights:
		if l is Light3D:
			(l as Light3D).shadow_enabled = post
	get_viewport().msaa_3d = _base_msaa if post else Viewport.MSAA_DISABLED

	print("[Quality] → %s（DOF %s / Glow+SSAO %s / 筒灯投影 %s / MSAA %s）" % [
		tier_name(), "开" if dof else "关", "开" if post else "关",
		"开" if post else "关", "开" if post else "关"])
	EventBus.toast.emit("画质：%s" % tier_name())


# -------------------------------------------------------------------- 内部

## 只改开关，不改数值 —— 关掉再打开必须回到完全一样的画面。
## 直接改 camera_attributes.tres 会污染磁盘上的资源（它是共享的）。
func _set_dof(cam: Camera3D, on: bool) -> void:
	if cam == null or cam.attributes == null:
		return
	cam.attributes.dof_blur_far_enabled = on


## 三盏筒灯。按名字前缀找，不用分组 —— 程序化建树 + pack() 的路径下
## add_to_group 不会写进 .tscn（实测），分组在运行时是空的。
## 名字前缀是 build_scene.gd 里的既有约定（Downlight_1..3），与锚点同名同源。
func _downlights() -> Array[Node]:
	return get_tree().root.find_children("Downlight_*", "SpotLight3D", true, false)


func _environment() -> Environment:
	var nodes := get_tree().root.find_children("*", "WorldEnvironment", true, false)
	if nodes.is_empty():
		return null
	return (nodes[0] as WorldEnvironment).environment


## 供验收与调试：一次读出当前生效的四个开关
func describe() -> Dictionary:
	var cam := get_viewport().get_camera_3d()
	var env := _environment()
	var shadows := 0
	for l in _downlights():
		if l is Light3D and (l as Light3D).shadow_enabled:
			shadows += 1
	return {
		"tier": int(_tier),
		"dof": cam != null and cam.attributes != null and cam.attributes.dof_blur_far_enabled,
		"glow": env != null and env.glow_enabled,
		"ssao": env != null and env.ssao_enabled,
		"downlight_shadows": shadows,
		"msaa": get_viewport().msaa_3d,
	}
