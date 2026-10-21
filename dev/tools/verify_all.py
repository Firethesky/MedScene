#!/usr/bin/env python3
"""并行全量回归：一次跑所有 dev/tools/verify_m*.gd，每个脚本完成时立刻打印一行。

为什么不用「串行 + 逐个进程」：
    每个 verify 脚本都是独立的 SceneTree（Godot 一个进程只能有一个主循环），
    22 个脚本串行 = 22 次冷启动 × 约 8 s ≈ 3 分半，而且没有中间输出，
    看起来就像卡死了。这个运行器把启动时间摊到多个进程上，
    并且每完成一个就打印一行 —— 你随时看得到它还在跑。

用法：
    python dev/tools/verify_all.py            # 全部（自动发现 verify_m*.gd）
    python dev/tools/verify_all.py 8 10 22    # 只跑指定模块
    python dev/tools/verify_all.py -j 8       # 并发数（默认 6）

注意：
    - 各脚本是只读的（不写截图、不写文件），并发安全。
    - verify_m12 断言「exe 不比 main.tscn 旧」；若你刚改了场景没导出，它会红，是预期的。
"""
from __future__ import annotations

import concurrent.futures as cf
import glob
import re
import subprocess
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
GODOT = r"E:/Code/GoDot/Engine/Godot_v4.7.2-stable_win64_console.exe"


def modules(args: list[str]) -> list[int]:
    given = [int(a) for a in args if a.isdigit()]
    if given:
        return sorted(set(given))
    out = []
    for f in glob.glob(str(ROOT / "dev" / "tools" / "verify_m*.gd")):
        m = re.search(r"verify_m(\d+)\.gd$", f)
        if m:
            out.append(int(m.group(1)))
    return sorted(out)


TIMEOUT_S = 120


def run_one(m: int) -> tuple[int, int, float, str]:
    """跑一个脚本。**必须有超时** —— 验收脚本自己死等某个步骤时，
    没有超时的运行器会一起挂住，看起来就是「卡死了」。
    超时按失败处理，并把它最后打印的几行带回来，方便定位死在哪一步。"""
    t0 = time.monotonic()
    try:
        p = subprocess.run(
            [GODOT, "--headless", "--path", str(ROOT), "--script",
             f"res://dev/tools/verify_m{m}.gd"],
            capture_output=True, text=True, encoding="utf-8", errors="replace",
            timeout=TIMEOUT_S,
        )
        return m, p.returncode, time.monotonic() - t0, p.stdout + p.stderr
    except subprocess.TimeoutExpired as e:
        out = (e.stdout or "") + (e.stderr or "")
        if isinstance(out, bytes):
            out = out.decode("utf-8", "replace")
        tail = "\n".join(out.splitlines()[-6:])
        return m, 124, time.monotonic() - t0, \
            out + f"\n  ✗ 超时 {TIMEOUT_S}s（最后输出：\n{tail}\n）"


def summarize(m: int, rc: int, elapsed: float, out: str) -> tuple[str, list[str], int, int]:
    # 断言数 = ✓ + ✗。M1–M4 成功时不打 ✓（只打一行结论），所以计数为 0 时
    # 不能显示「断言 0」—— 那看起来像「什么都没验」。此时取脚本自己的结论行。
    ok = len(re.findall(r"✓", out))
    bad_lines = [ln.strip() for ln in out.splitlines() if "✗" in ln]
    state = "✓" if rc == 0 and not bad_lines else "✗"
    total = ok + len(bad_lines)
    if total > 0:
        metric = f"断言 {total:>3d}"
    else:
        concl = re.search(r"=== (结论：[^=]+) ===", out)
        metric = concl.group(1) if concl else "—"
    line = f"  M{m:<3d} {state}  {metric}  {elapsed:5.1f}s"
    if bad_lines:
        line += f"  失败 {len(bad_lines)} 项"
    return line, bad_lines, ok, len(bad_lines)


def main() -> int:
    args = sys.argv[1:]
    workers = 6
    if "-j" in args:
        i = args.index("-j")
        workers = int(args[i + 1])
        args = args[:i] + args[i + 2:]
    mods = modules(args)
    if not mods:
        print("没有找到 dev/tools/verify_m*.gd")
        return 1
    print(f"并行回归 {len(mods)} 个脚本（{workers} 并发）……")
    t0 = time.monotonic()

    results: dict[int, tuple[int, float, str]] = {}
    failed_lines: dict[int, list[str]] = {}
    total_ok = 0
    total_bad = 0
    done = 0

    with cf.ThreadPoolExecutor(max_workers=workers) as pool:
        futs = {pool.submit(run_one, m): m for m in mods}
        for fut in cf.as_completed(futs):
            m, rc, elapsed, out = fut.result()
            results[m] = (rc, elapsed, out)
            line, bad_lines, ok, bad = summarize(m, rc, elapsed, out)
            total_ok += ok
            total_bad += bad
            failed_lines[m] = bad_lines
            done += 1
            print(f"{line}  [{done}/{len(mods)}]", flush=True)

    print()
    fail_mods = [m for m in mods if results[m][0] != 0 or failed_lines[m]]
    if fail_mods:
        print("失败明细：")
        for m in fail_mods:
            print(f"  M{m}（exit={results[m][0]}）")
            for ln in failed_lines[m][:8]:
                print(f"    {ln}")
    print(f"\n=== {len(mods)} 个脚本，断言 {total_ok + total_bad} 项，"
          f"失败 {total_bad} 项，用时 {time.monotonic() - t0:.0f}s ===")
    return 1 if total_bad or fail_mods else 0


if __name__ == "__main__":
    sys.exit(main())
