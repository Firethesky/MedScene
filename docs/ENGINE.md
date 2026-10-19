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

## 4. 已知坑：GDScript 未声明类型按错误处理

`debug/gdscript/warnings/untyped_declaration = 1`（Error）。这是刻意开的：
DESIGN §3.1 要求「全程加静态类型注解」，靠编译器强制执行比靠自觉可靠。

副作用是 `var x := some_variant_returning_call()` 会直接编译失败。典型触发点：
`ProjectSettings.get_setting()`、`Dictionary.get()`，需要写成显式类型，例如
`var s: String = ProjectSettings.get_setting("...", "")`。

若某次确实需要放宽，改 `project.godot` 的这一项为 `0`（Ignore）或 `2`（Warn），
但请说明理由。

---

## 5. Git LFS

`.gitattributes` 已登记 `.glb/.gltf/.blend/.fbx/.obj/.png/.jpg/.exr/.hdr/.psd/.ttf/.wav`
等二进制走 LFS。**尚未有二进制资产入库，规则已用探针文件验证生效**（M1）。

本机 `git lfs` 的可用性依赖 PATH 顺序：系统 Git 的 `C:/Program Files/Git/cmd/git-lfs`
是一个 shell 脚本包装，git 的 `git lfs` 子命令分发无法执行它，会报
`'lfs' is not a git command`。已把真实的 `git-lfs.exe`（12.7 MB，来自
`C:/Program Files/Git/mingw64/bin/`）复制到 `C:/Users/hsyrian/.local/bin/`。

由于该目录在 PATH 中排在 `C:/Program Files/Git/cmd` 之后，需要显式前置：

```bash
export PATH="/c/Users/hsyrian/.local/bin:$PATH"
git lfs version      # 正常输出 git-lfs/3.7.1
```

普通的 `git add` / `git commit` 不受影响 —— LFS 过滤器经 `sh` 执行，能正确解析
那个脚本包装。只有 `git lfs ls-files`、`git lfs track` 这类**子命令**需要上面的 PATH 前置。
