# 引擎与工具链基线

| 项 | 值 |
|---|---|
| 引擎版本 | **Godot 4.7.2.stable.official.ed1daf0bf**（锁定，全项目不升级） |
| 引擎路径 | `E:/Code/GoDot/Engine/Godot_v4.7.2-stable_win64.exe` |
| 控制台版 | `E:/Code/GoDot/Engine/Godot_v4.7.2-stable_win64_console.exe`（命令行一律用这个，能看到 stdout） |
| 导出模板 | `C:/Users/hsyrian/AppData/Roaming/Godot/export_templates/4.7.2.stable`（已安装） |
| 渲染后端 | Forward+（Mobile 为降级预案，切换需同步改 M3 光照参数） |
| 基准分辨率 | 1920×1080 |
| 脚本语言 | GDScript 2.0，全程静态类型注解 |
| Git | 2.55.0；Git LFS 3.7.1 |

---

## 1. 为什么锁版本

Godot 4.x 各小版本之间渲染管线仍有行为差异（光照烘焙、后期处理、材质参数都改过）。
单人 60 小时项目里，中期升级引擎属于高危操作：一旦出现渲染异常，分不清是自己的
改动还是版本差异。因此**本项目全程不升级引擎**，包括 bugfix 版本。

若确需升级（例如遇到引擎级 bug），流程是：新建分支 → 升级 → 跑 `dev/` 下全部
验收场景 → 确认无回归再合回。不要在演示前两周内做这件事。

---

## 2. 常用命令

> 所有命令均在项目根目录 `E:/Code/GoDot/Projects/MedScene` 下执行。
> 下文用 `$GODOT` 指代 `E:/Code/GoDot/Engine/Godot_v4.7.2-stable_win64_console.exe`。

```bash
# 导入资源（首次 clone 后、或新增资产后必须跑一次）
"$GODOT" --headless --path . --import

# 运行主场景
"$GODOT" --path . res://scenes/main.tscn

# 运行某个模块的独立验收场景
"$GODOT" --path . res://dev/dev_m1.tscn

# M5 交互自检：1–5 对准物件、F 执行、6 转身 180°、P 截图
"$GODOT" --path . res://dev/dev_m5.tscn

# M6 UI 自检：1 显示处方、2 勾选、3 出库、4 复位、Tab 清单、I 药品信息
"$GODOT" --path . res://dev/dev_m6.tscn

# 重新写入工程基线（输入映射 + 渲染/物理/窗口设置，幂等）
"$GODOT" --headless --path . --script res://dev/tools/setup_project_baseline.gd

# 导出 Windows 单文件 exe（输出到 build/windows/）
mkdir -p build/windows
"$GODOT" --headless --path . --export-release "Windows Desktop"

# 验证导出的 exe 可启动（无 Godot 环境下同样适用）
./build/windows/MedScene.exe --headless --quit
```

---

## 3. 已知坑：ProjectSettings.save() 不持久化「等于默认值」的设置

手写 `project.godot` 时若某项的值与引擎内置默认值相同，引擎下次调用
`ProjectSettings.save()`（编辑器退出也会触发）会**静默丢弃**该行。M1 期间已踩到：
`renderer/rendering_method`、`window/vsync/vsync_mode`、`physics/*` 三处被丢过一次。

**处理方式**：所有基线项一律经 `dev/tools/setup_project_baseline.gd` 的
`set_setting()` 写入。脚本末尾有回读校验，改完看输出即可确认是否落盘。
当前运行时值（已回读确认）：

| 设置 | 值 |
|---|---|
| `rendering/renderer/rendering_method` | `forward_plus` |
| `display/window/size/viewport_width` / `height` | `1920` / `1080` |
| `display/window/vsync/vsync_mode` | `1`（Enabled） |
| `physics/common/physics_ticks_per_second` | `60` |
| `medscene/input/look_sensitivity` | `0.0022` |
| `medscene/input/look_damping` | `12.0` |

---

## 4. 已知坑：输入映射的两个静默失效（M1 首版全中）

这两个坑的共同点是**不会报错**：工程能跑、编辑器里输入表看着正常、代码里
`Input.is_action_just_pressed("interact")` 语法正确，但按 F 就是没反应。
M1 首版两个都踩了，靠 `dev/tools/verify_m1.gd` 才查出来。

### 4.1 `InputMap.add_action()` 不写回 `project.godot`

`InputMap` 是运行时单例，`add_action()` / `action_add_event()` 只改内存。
进程退出后全部丢失，表现是「本机能跑，clone 到另一台机器没有输入」。

必须同时写 `ProjectSettings`：

```gdscript
ProjectSettings.set_setting("input/%s" % name, {
    "deadzone": 0.2,
    "events": events,   # Array[InputEvent]
})
```

写入后 `project.godot` 才会出现 `[input]` 段。**判断依据不是「脚本跑成功了」，
而是 `grep '^\[input\]' project.godot` 有输出。**

### 4.2 `InputEvent.new()` 的 `device` 默认不是 -1

Godot 4.7 里：

| 类型 | `.new()` 后的 `device` |
|---|---|
| `InputEventKey` | **16**（键盘设备类型位） |
| `InputEventMouseButton` | **32**（鼠标设备类型位） |

而 `InputEvent::is_match()` 只在**存储端** `device == -1` 时才忽略设备比对。
于是脚本生成的动作在编辑器里看得见、按下去匹配不上，真实按键 `device = 0` 永远不命中。

```gdscript
var e := InputEventKey.new()
e.keycode = KEY_F
e.physical_keycode = KEY_F
e.device = -1          # 必须显式设置
```

编辑器 UI 手动配置写的就是 `-1`，所以手配工程不会踩这个坑 —— 这也是它难以排查的原因：
网上所有手写 InputMap 的示例都默认 `-1`，没人提这一句。

`verify_m1.gd` 的「匹配」检查会用模拟事件走一遍真实匹配路径，把这类失效挡在 M1。

---

## 5. 已知坑：GDScript 未声明类型按错误处理

`debug/gdscript/warnings/untyped_declaration = 1`（Error）。这是刻意开的：
DESIGN §3.1 要求「全程加静态类型注解」，靠编译器强制执行比靠自觉可靠。

副作用是 `var x := some_variant_returning_call()` 会直接编译失败。典型触发点：
`ProjectSettings.get_setting()`、`Dictionary.get()`，需要写成显式类型，例如
`var s: String = ProjectSettings.get_setting("...", "")`。

若某次确实需要放宽，改 `project.godot` 的这一项为 `0`（Ignore）或 `2`（Warn），
但请说明理由。

### 5.1 新增 `class_name` 后必须先扫描一次（M5 踩到）

新写的脚本带 `class_name`（如 `Interactable` / `Interactor`）时，
`.godot/global_script_class_cache.cfg` **不会**自动更新，其他脚本引用它直接报：

```
Parse Error: Identifier "Interactable" not declared in the current scope
```

处理：新增带 `class_name` 的脚本后，先跑一次

```bash
"$GODOT" --headless --path . --import
```

它会触发一次编辑器扫描并重建类缓存。判断依据是
`.godot/global_script_class_cache.cfg` 里能搜到类名，而不是「脚本没报错」。

---

## 6. Git LFS

### 6.1 现状：装是装了，但用不了

`git lfs version` 报 `'lfs' is not a git command`，但 git-lfs **确实在机器上**：

| 位置 | 大小 | 说明 |
|---|---|---|
| `C:/Program Files/Git/mingw64/bin/git-lfs.exe` | 12.7 MB | 真实二进制，Git for Windows 自带 |
| `C:/Program Files/Git/cmd/git-lfs` | 46 KB | shell 包装脚本，git 的子命令分发执行不了它 |
| `C:/Users/hsyrian/.local/bin/git-lfs.exe` | 12.7 MB | 10-19 复制的副本 |

全局配置 `filter.lfs.clean = git-lfs clean -- %f` 存在，所以 `git add` 会真的去调 filter。

### 6.2 一个被推翻的结论（2026-10-21 实测）

本节原写「普通的 `git add` / `git commit` 不受影响 —— LFS 过滤器经 `sh` 执行，
能正确解析那个脚本包装」。**这是错的。** 实测：

```
$ git add probe.png
git-lfs filter-process: line 1: git-lfs: command not found
error: could not read greeting from subprocess 'git-lfs filter-process'
error: initialization for subprocess 'git-lfs filter-process' failed
fatal: probe.png: clean filter 'lfs' failed
```

原因：Git 较新版本起 LFS 走 `filter.lfs.process = git-lfs filter-process` 批处理通道，
它同样通过 `sh` 找 `git-lfs`，而 PATH 里能匹配到的是 `cmd/git-lfs` 那个包装；
包装内部再找 `git-lfs` 时形成自指，最终 `command not found`。

**结论：任何匹配 LFS 规则的文件都 `git add` 不进去** —— 是显式失败，不是静默入库。
显式失败比静默把 100 MB 塞进历史好，但它仍然是一道必须先处理的门。

### 6.3 两种修法

**A. 修 PATH（治本，但只对当前 shell 生效）**

```bash
export PATH="/c/Users/hsyrian/.local/bin:$PATH"
git lfs version      # git-lfs/3.7.1
```

局限：只对执行过这行的 shell 有效。IDE 的 Git 集成、另开的终端仍然是坏的。

**B. 装 winget 版（治本，全局生效，推荐）**

```bash
winget install GitHub.GitLFS
```

装完重开终端，`git lfs version` 应有输出。

### 6.4 当前规则范围（2026-10-21 收敛）

只保留「单个几十 MB 起」的资产：

```
blend  fbx  obj  glb  gltf        ← 3D 源文件
exr    hdr  psd  ktx  basis       ← HDRI / 高位深 / 分层源文件
```

删掉了 `png jpg jpeg tga wav mp3 ogg ttf otf zip`。理由写在 `.gitattributes`
的注释段里，一句话：**小文件走 LFS 是负收益** —— 克隆方多一道环境依赖，
而 GitHub LFS 免费额度只有 1 GB 存储 / 1 GB 月流量。

删规则前确认过两件事，所以这次收敛零迁移成本：

1. 仓库历史里**没有**任何 LFS 指针（`git rev-list --all` 逐提交 grep
   `git-lfs.github.com/spec`，结果为空）；
2. 已跟踪文件里**没有**匹配旧规则的文件（几何全部由 `build_scene.gd` 程序化生成，
   `assets/` 只有 `.gitkeep`；截图输出到 `dev/shots/`，已 gitignore）。

删完实测：`probe.png` / `probe.wav` 正常入库（实体字节，不是指针），
`probe.glb` 仍被拦下（保留的规则依旧悬空，符合预期）。

> **方向性提醒**：规则**可以事后加**（对之后 `git add` 的文件立即生效），
> 但**不能事后随意删** —— 已入库的 LFS 指针不会因为删规则而还原成实体文件。
> 这个仓库之所以能随便改，是因为历史上一个 LFS 对象都没有。

---

## 7. 验收与测量命令

### 7.1 自动检查（headless，可进 CI）

```bash
GODOT="E:/Code/GoDot/Engine/Godot_v4.7.2-stable_win64_console.exe"

# M1：引擎/基线/输入映射/输入匹配/Autoload
"$GODOT" --headless --path . --script res://dev/tools/verify_m1.gd

# M2：锚点坐标/视线遮挡/碰撞完整性
"$GODOT" --headless --path . --script res://dev/tools/verify_m2.gd

# M4：相机位置锁定/限位裁剪/平滑无回弹/鼠标模式状态机
"$GODOT" --headless --path . --script res://dev/tools/verify_m4.gd

# M5：对准提示/执行/步骤门禁/代理碰撞/距离上限/防重入
"$GODOT" --headless --path . --script res://dev/tools/verify_m5.gd

# M6：主题/HUD 骨架/清单渲染与动画/面板 UI 锁/文案红线/显示器三态
"$GODOT" --headless --path . --script res://dev/tools/verify_m6.gd

# M7：药品资源/格位对应/处方/文案红线/改数据即改文案
"$GODOT" --headless --path . --script res://dev/tools/verify_m7.gd
```

两者均以退出码表示结果（0 通过 / 1 失败），失败项以 `✗` 开头。

> **验收脚本不要写 autoload 全局标识符，也不要写业务类的类型注解。**
> `--script` 模式的脚本在 autoload 注册之前编译：直接写 `EventBus` 会报
> `Identifier not found`；写 `var x: Interactor` 更糟 —— 它会把 `interactor.gd`
> 拉进同一次编译，级联失败后连 `Interactable.new()` 都变成「在 GDScript 上找 new」。
> 正确写法是 `root.get_node("EventBus")` + `Node` 类型 + `call()`（见 `verify_m4.gd` / `verify_m5.gd`）。
>
> 另：headless 下 `SceneTreeTimer` **不跟真实时间走**（实测 0.2 s 的计时器 54 ms 就返回），
> 需要「等过某个窗口」时不要用 `await create_timer()`，改为在业务侧提供显式复位方法。

### 7.2 帧率实测

**必须用非 headless 的可执行文件**（`Godot_v4.7.2-stable_win64.exe`），headless 用
Dummy 渲染器，测不出真实帧率。

```bash
# 空场景基线
"E:/Code/GoDot/Engine/Godot_v4.7.2-stable_win64.exe" \
  --path . res://dev/dev_m1.tscn -- --bench

# 灰盒场景
"E:/Code/GoDot/Engine/Godot_v4.7.2-stable_win64.exe" \
  --path . res://dev/dev_m2.tscn -- --bench

# 光照场景 + 后处理成本拆解（5 档：全开 / 关 Glow / 关 SSAO / 关 DOF / 仅光照）
"E:/Code/GoDot/Engine/Godot_v4.7.2-stable_win64.exe" \
  --path . res://dev/dev_m3.tscn -- --bench
```

`--bench` 会临时关闭垂直同步（否则被锁在 60），跑 5 s 后打印 avg/min 并退出。
交付版本必须保持 `display/window/vsync/vsync_mode = 1`，只在测量时临时关闭。

### 7.3 场景截图

```bash
"E:/Code/GoDot/Engine/Godot_v4.7.2-stable_win64.exe" \
  --path . res://dev/dev_m2.tscn -- --shot
```

依次截 6 个预设视角到 `dev/shots/`（已 gitignore，可随时重新生成）。
交互模式下按 `1`–`6` 切视角、`P` 单张截图、按住右键环顾。

M3 用同一开关截 4 个视角 + 1 张关后处理的 A/B 对比：

```bash
"E:/Code/GoDot/Engine/Godot_v4.7.2-stable_win64.exe" \
  --path . res://dev/dev_m3.tscn -- --shot
```

M4 截 6 个视角（含俯仰 ±60° 两个极限）：

```bash
"E:/Code/GoDot/Engine/Godot_v4.7.2-stable_win64.exe" \
  --path . res://dev/dev_m4.tscn -- --shot
```

M5 截 3 张（对准 cube_a 的提示 / 2.55 m 的小物件 / 转身 180° 无提示）：

```bash
"E:/Code/GoDot/Engine/Godot_v4.7.2-stable_win64.exe" \
  --path . res://dev/dev_m5.tscn -- --shot
```

M6 截 5 张（idle / 清单打开 / 勾选两项 / 药品信息 / 出库）：

```bash
"E:/Code/GoDot/Engine/Godot_v4.7.2-stable_win64.exe" \
  --path . res://dev/dev_m6.tscn -- --shot
```

**截图前必须等若干帧**（`WARMUP_FRAMES = 8`）：第一帧的光照与 TAA 尚未收敛，
直接截会得到一张偏暗、带锯齿的图，容易误判为「光照有问题」。
