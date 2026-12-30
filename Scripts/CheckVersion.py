"""Windows 本地版本校验。默认不改写源码，不发布或同步远端。"""
import argparse
import csv
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import uuid
import zipfile

sys.dont_write_bytecode = True
from versioncheck import commands

ROOT = Path(__file__).resolve().parents[1]
TOOLS = ROOT / "Scripts/versioncheck"
VERSION = r"\d+\.\d+(?:\.\d+)*(?:F\d+)?"


def read(path):
    return Path(path).read_text(encoding="utf-8-sig")


def digest(path):
    with path.open("rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest()


def git(*args, root=ROOT):
    return subprocess.check_output(["git", "-c", "core.quotePath=false", *args],
                                   cwd=root, encoding="utf-8").rstrip("\n")


def save(path, rows):
    with path.open("w", newline="", encoding="utf-8-sig") as stream:
        csv.writer(stream).writerows(rows)


def tracked_files():
    for name in git("ls-files", "-z", "--cached").split("\0"):
        if not name or Path(name).parts[0].lower() in {"test", "cache", "setting", "log"}:
            continue
        if (ROOT / name).is_file():
            yield name


def file_stamp(path):
    stat = path.stat()
    return stat.st_size, stat.st_mtime_ns


def snapshot(where, stamps):
    for name in tracked_files():
        target = where / name
        target.parent.mkdir(exist_ok=True, parents=True)
        shutil.copy2(ROOT / name, target)
        stamps[name] = file_stamp(target)


def report_changes(run, stamps):
    current = set(tracked_files())
    rows = [["路径", "构建快照后变化"]]
    for name in sorted(current | stamps.keys()):
        if name not in current:
            rows.append([name, "已删除或移出索引"])
        elif name not in stamps:
            rows.append([name, "新增"])
        elif file_stamp(ROOT / name) != stamps[name]:
            rows.append([name, "大小或修改时间变化"])
    if len(rows) > 1:
        save(run / "workspace-changes.csv", rows)
        print(f"注意：快照后有 {len(rows)-1} 个路径发生变化，需复核 workspace-changes.csv", flush=True)


def history(run, base, mcp, version):
    for path, name in [(ROOT, "rmt"), (mcp, "mcp")]:
        if not (path / ".git").exists():
            continue
        info = [git(*args, root=path) for args in [
            ("rev-parse", "HEAD"), ("status", "-sb"), ("diff", "--cached", "--name-status"),
            ("diff", "--name-status"), ("ls-files", "--others", "--exclude-standard")]]
        (run / f"{name}-status.txt").write_text("\n\n".join(info), encoding="utf-8")
    if not base:
        base = git("describe", "--tags", "--abbrev=0", "--match", "v[0-9]*", "--exclude", "v" + version, "HEAD")
    if not re.fullmatch("v" + VERSION, base):
        raise ValueError("请用 --base 指定上一版标签")
    commit = git("rev-list", "-n1", base)
    (run / "base.txt").write_text(f"{base} {commit}", encoding="utf-8")
    for name, args in [("commits", ("log", "--oneline", commit + "..HEAD")),
                       ("changes", ("diff", "--name-status", "-M", commit, "HEAD"))]:
        (run / (name + ".txt")).write_text(git(*args), encoding="utf-8")
    git("-c", "core.whitespace=cr-at-eol", "diff", "--check", commit, "HEAD")
    return base + " " + commit


def release_notes(run, version):
    log = read("Docs/Web/更新日志.md")
    parts = re.findall(r"^##[ \t]+RMT[ \t]*v" + re.escape(version)
                       + r"[ \t]*更新内容[ \t]*\n(.*?)(?=^##[ \t]+|\Z)", log, re.M | re.S)
    if len(parts) != 1 or not parts[0].strip():
        raise ValueError("版本章节缺失、重复或为空")
    body = re.sub(r"(?m)(^-[^\n]+)\n(?:[ \t]*\n)+(?=- )", r"\1\n", parts[0].strip())
    (run / "release-notes.md").write_text(f"## RMTv{version}更新内容\n\n{body}\n", encoding="utf-8")


def audit_pet_images(archive, stage, builtins):
    expected = set(builtins)
    actual = {name for name in archive.namelist() if re.match(r"(?i)^(Pet|Images/Soft/Pet)/", name)}
    if len(expected) != 9 or actual != expected:
        raise ValueError(f"桌宠内置图片差异 {actual ^ expected}")
    for name in expected:
        if archive.read(name) != (stage / name).read_bytes():
            raise ValueError(f"包内桌宠图片不一致 {name}")


def audit_zip(run, out, version, arch):
    stage = run / "src"
    layout = json.loads(read(stage / "Scripts/ResourceLayout.json"))
    assets = out / ("RMTAssets_" + arch)
    expected = set(layout["required_by_arch"][arch])
    actual = {x.name for x in assets.glob("*.zip")}
    if actual != expected:
        raise ValueError(f"资源包差异 {actual ^ expected}")
    main = out / f"RMTv{version}_{arch}.zip"
    rows = [["包名", "字节", "文件数", "SHA256"]]
    for path in [main, *sorted(assets.glob("*.zip"))]:
        with zipfile.ZipFile(path) as z:
            names = z.namelist()
            if not names or len(set(n.casefold() for n in names)) != len(names) or z.testzip():
                raise ValueError(f"空包、重名或 CRC 错误 {path}")
            for name in names:
                if re.match(r"(?i)^(Test|Cache|Setting|Log|YoloTraining|(?:Docs|Thread/UpgradeDocs)/MyKnowledge|Images/(?:ScreenShot|FreePaste))/.+", name):
                    raise ValueError(f"{path.name} 带入用户文件 {name}")
            rows.append([path.name, path.stat().st_size, len(names), digest(path)])
            if path != main:
                continue
            audit_pet_images(z, stage, layout["pet_builtins"])
            for exe in ["RMT.exe", "Thread/Update.exe", "Thread/Work.exe"]:
                data = z.read(exe)
                pe = int.from_bytes(data[60:64], "little")
                machine = int.from_bytes(data[pe+4:pe+6], "little")
                if data[pe:pe+4] != b"PE\0\0" or machine != {"x86": 332, "x64": 34404}[arch]:
                    raise ValueError(f"{exe} 架构不符")
            for source in [*(p.relative_to(stage) for pattern in ("Lang/*.txt", "Plugins/RMTMcps/*.dll")
                             for p in stage.glob(pattern)),
                           Path("Plugins/YOLO/models/yolo26n.onnx"), Path("Plugins/YOLO/models/yolo26n-LICENSE.txt"),
                           *(Path(f"Plugins/YOLO/{arch}") / dll for dll in
                             ("RMT_YOLO.dll", "DirectML.dll", "onnxruntime.dll", "onnxruntime_providers_shared.dll")),
                           Path("Images/Soft/rabbitYolo.ico"), Path(f"Plugins/KeyboardCore/{arch}/KeyboardCore.dll")]:
                if z.read(source.as_posix()) != (stage / source).read_bytes():
                    raise ValueError(f"包内文件不一致 {source}")
            kb = stage / "Docs/Knowledge"
            for prefix in ["Docs/", "Thread/UpgradeDocs/"]:
                if z.read(prefix + "index.html") != (run / "src/Docs/Web/index.html").read_bytes():
                    raise ValueError(f"{prefix} 离线页与本次生成结果不同")
                index = z.read(prefix + "Knowledge/files.txt").decode("utf-8-sig").splitlines()
                articles = {p.relative_to(kb).as_posix(): p for p in kb.rglob("*.md")}
                articles.update({"Manual/" + p.name: p for p in (stage / "Docs/Web").glob("*.md")
                                 if p.name != "图片资源.md"})
                articles["Manual/README.md"] = stage / "README.md"
                listed = [x.replace("\\", "/") for x in index]
                packed = {n.removeprefix(prefix + "Knowledge/") for n in names
                          if n.startswith(prefix + "Knowledge/") and n.endswith(".md")}
                if sorted(listed) != sorted(articles) or packed != articles.keys():
                    raise ValueError(f"{prefix} 索引/条目差异 {packed ^ articles.keys()} {set(listed) ^ articles.keys()}")
                for name, source in articles.items():
                    if z.read(prefix + "Knowledge/" + name) != source.read_bytes():
                        raise ValueError(f"{prefix} 知识条目不一致 {name}")
    save(run / f"packages-{arch}.csv", rows)
    return f"{len(rows)-1} ZIP"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--mcp", type=Path, default=ROOT.parent / "RMTMcps-Dev")
    parser.add_argument("--ahk", type=Path, default=Path(os.environ["ProgramFiles"]) / "AutoHotkey/v2")
    parser.add_argument("--base", help="上一版本标签，默认从 HEAD 向前查找并排除当前版本标签")
    parser.add_argument("--excel", action="store_true", help="用本机 Excel COM 创建临时工作簿并验证标记颜色")
    parser.add_argument("--yolo", type=Path, nargs=2, metavar=("MODEL","IMAGE"),
                        help="本机 CPU 检测，传入可信 ONNX 模型和预期命中的图片")
    parser.add_argument("--pack", action="store_true", help="在跟踪文件副本中严格构建双架构包")
    parser.add_argument("--upgrade", nargs="+", type=Path, metavar="DIR",
                        help="按时间升序传入旧双架构 ZIP 目录，自动启用 --pack")
    parser.add_argument("--artifact", type=Path, help="独立下载的同批 CI 发行产物目录")
    parser.add_argument("--expected-sha", help="由 CI 运行记录独立核实的提交")
    parser.add_argument("--browser", action="store_true", help="使用 Playwright 和 Edge 离线实测")
    args = parser.parse_args()
    mcp, ahk = args.mcp.resolve(), args.ahk.resolve()
    if bool(args.artifact) != bool(args.expected_sha):
        parser.error("--artifact 和 --expected-sha 必须同时提供")
    artifact = args.artifact.resolve() if args.artifact else None
    old = [p.resolve() for p in args.upgrade or []]
    yolo = [p.resolve() for p in args.yolo or []]
    os.chdir(ROOT)
    version = re.search(r'(?m)^global RMT_VERSION\s*:=\s*"(' + VERSION + ')"', read("RMT.ahk"))[1]
    sha = git("rev-parse", "HEAD")
    run = ROOT / "Test/output" / ("verify-" + uuid.uuid4().hex[:12])
    run.mkdir(parents=True)
    (run / "context.json").write_text(json.dumps(dict(version=version, sha=sha, root=str(ROOT),
        tag="v" + version, mcp=str(mcp)), ensure_ascii=False, indent=2), encoding="utf-8")
    stage, out = run / "src", run / "packages"
    build = ROOT / "Cache/Build" / run.name
    build.mkdir(parents=True)
    print(f"RMT {version} {sha}\n{run}", flush=True)
    results = [["检查", "状态", "说明或日志"]]

    def step(key, fn, enabled=True):
        if not enabled:
            status, message = "未执行", "未启用或前置未通过"
        else:
            try:
                message = fn() or ""
                status = "通过"
            except Exception as exc:
                status, message = "失败", str(exc)
        results.append([key, status, message])
        save(run / "results.csv", results)
        print(key, status, message, flush=True)
        return status == "通过"

    def execute(label, *cmd, cwd=ROOT, timeout=180, logdir=run):
        log = logdir / (label + ".log")
        with log.open("wb") as output:
            proc = subprocess.run(cmd, cwd=cwd, timeout=timeout, stdout=output, stderr=subprocess.STDOUT)
        with (run / "executions.jsonl").open("a", encoding="utf-8") as stream:
            print(json.dumps(dict(command=list(map(str, cmd)), cwd=str(cwd),
                                  exit_code=proc.returncode, log=str(log)), ensure_ascii=False), file=stream)
        if proc.returncode:
            raise RuntimeError(f"退出码 {proc.returncode}，见 {log}")
        return str(log)

    checklist = re.findall(r"^- \[ \] \*\*(R\d+\.\d+) (.+?)\*\*", read("Docs/版本内容校验.md"), re.M)
    if not checklist or len({k for k, _ in checklist}) != len(checklist):
        raise ValueError("清单为空或编号重复")
    save(run / "checks.csv", [["编号","操作","版本","提交","环境","预期","实际","状态","证据","待办"],
         *[[k, title, version, sha, "", "", "", "未执行", "", ""] for k, title in checklist]])
    step("R1 变更基准", lambda: history(run, args.base, mcp, version))
    step("R9 发行说明", lambda: release_notes(run, version))
    step("R10 工作区空白", lambda: git("diff","--check"))
    step("R10 暂存区空白", lambda: git("diff","--cached","--check"))
    for label, params in [("languages", ["Scripts/CheckTranslations.ps1", "-Strict"]),
                          ("encoding", [".github/scripts/check-encoding.ps1"]),
                          ("signpath", [".github/scripts/signpath-artifacts.ps1", "-Mode", "Check"])]:
        step(label, lambda: execute(label, "pwsh", "-NoProfile", "-File", *params))
    stamps = {}
    ready = step("R7 跟踪文件快照", lambda: snapshot(stage, stamps))

    def help_page():
        original = read(stage / "Docs/Web/index.html")
        execute("html", "node", "Docs/Web/JS/SingleHtml.js", cwd=stage)
        if read(stage / "Docs/Web/index.html") != original:
            raise ValueError("离线帮助已过期，运行 node Docs/Web/JS/SingleHtml.js")
    step("R9 离线帮助", help_page, ready)
    step("R2 R11 菜单与配置注册", lambda: commands.inventory(run))
    for bits in (64, 32):
        exe = ahk / f"AutoHotkey{bits}.exe"
        for entry in ("RMT.ahk", "Thread/Work.ahk", "Thread/Update.ahk"):
            label = f"syntax-{Path(entry).stem}-{bits}"
            step(label, lambda: execute(label, exe, "/ErrorStdOut=UTF-8", "/Validate", entry))
        step(f"R6 迁移 {bits}", lambda: execute(f"migration-{bits}", exe, "/ErrorStdOut=UTF-8",
                                               TOOLS / "Migration.ahk", run.name, version, timeout=45))
        step(f"R8 R11 原生参数 {bits}", lambda: execute(f"native-{bits}", exe, "/ErrorStdOut=UTF-8",
                                                    TOOLS / "Native.ahk", run, timeout=45))

        for mode, enabled in [("files", True), ("excel", args.excel), ("yolo", yolo)]:
            label = f"{mode}-{bits}"
            step("R8 " + label, lambda: execute(label, exe, "/ErrorStdOut=UTF-8",
                 stage / "Scripts/versioncheck/Effects.ahk", mode, *(yolo if mode == "yolo" else []),
                 cwd=stage, timeout=90), ready and enabled)

    def sync():
        # Sync 脚本按自身路径写回目录。仅在隔离目录调用，绝不覆盖开发中的 JSON。
        sync_script = run / "catalog/scripts/Sync-RmtCatalog.ps1"
        sync_script.parent.mkdir(parents=True)
        target = run / "catalog/src/RMTMcps.Core/rmt-current.json"
        target.parent.mkdir(parents=True)
        shutil.copyfile(mcp / "scripts" / sync_script.name, sync_script)
        execute("sync", "pwsh", "-File", sync_script, "-RmtRoot", stage,
                "-AutoHotkey", ahk / "AutoHotkey64.exe")
        if json.loads(read(target)) != json.loads(read(mcp / "src/RMTMcps.Core" / target.name)):
            raise ValueError(f"MCP 目录或来源哈希不同，见 {target}")

    step("R3 目录重导出", sync, ready)
    step("R11 参数说明和默认值", lambda: commands.parameters(run, mcp))
    built = step("R3 MCP 构建与测试", lambda: execute("mcp", "pwsh", "-File", "build.ps1",
                          "-Test", cwd=mcp, logdir=build, timeout=600))

    def dlls():
        rows = [["DLL", "构建 SHA256", "随包 SHA256"]]
        for name in ("RMTMcps.Core.dll", "Tomlyn.dll", "Newtonsoft.Json.dll"):
            rows.append([name, digest(mcp / "Release" / name), digest(ROOT / "Plugins/RMTMcps" / name)])
        save(run / "dlls.csv", rows)
        if any(a != b for _, a, b in rows[1:]):
            raise ValueError("随包 DLL 与构建产物不同，见 dlls.csv")
    step("R3 DLL", dlls, built)
    for mode in ("choices", "manual", "guides", "files"):
        step("R11 " + mode, lambda: execute(mode, sys.executable, "-X", "utf8",
             TOOLS / "commands.py", run, mcp, mode), built)

    pack = step("R7 双架构打包", lambda: execute("pack", "pwsh", "-File", "Scripts/PackRMT.ps1",
                "-Release", "both", "-Strict", "-NoPause", "-SkipProcessCheck", "-OutDir", out,
                cwd=stage, logdir=build, timeout=1200), ready and (args.pack or old))
    step("R5 成品清单", lambda: execute("manifest", "pwsh", "-File",
         ".github/scripts/signpath-artifacts.ps1", "-Mode", "StageRelease", "-Directory", run / "signing",
         "-ReleaseDirectory", out, "-ReleaseVersion", version, timeout=600), pack)
    for arch in ("x64", "x86"):
        verified = step("R4 R7 " + arch, lambda: audit_zip(run, out, version, arch), pack)
        step("R6 连续替换 " + arch, lambda: upgrade(run, out, old, version, arch, execute), verified and old)
    step("R9 浏览器", lambda: execute("offline", "node", TOOLS / "offline.cjs",
         stage / "Docs/Web/index.html", version), args.browser and ready)
    step("R7 CI 发行元数据", lambda: execute("metadata", "pwsh", "-File",
         ".github/scripts/check-release-package.ps1", "-Directory", artifact,
         "-ExpectedSha", args.expected_sha, "-ExpectedTag", "v" + version), artifact)
    if ready:
        report_changes(run, stamps)
    failed = sum(row[1] == "失败" for row in results)
    print(f"失败 {failed} 项，未执行 {sum(row[1]=='未执行' for row in results)} 项。人工清单见 {run / 'checks.csv'}")
    return int(bool(failed))


def upgrade(run, out, old, version, arch, execute):
    packages = []
    for directory in old:
        matches = list(directory.glob(f"RMTv*_{arch}.zip"))
        if len(matches) != 1:
            raise ValueError(f"{directory} 需恰好一个 {arch} 旧包")
        package = matches[0]
        match = re.fullmatch(f"RMTv({VERSION})_{arch}.zip", package.name)
        if not match:
            raise ValueError(package.name)
        source = match[1]
        # 不执行 ZIP 中的程序。使用对应来源标签中的替换函数，不借用当前版冒充旧版。
        script = run / f"update-{source}-{arch}.ps1"
        code = git("show", f"v{source}:Thread/UpdateFiles.ps1")
        if "function Install-RmtPackage" not in code or "$MyInvocation.InvocationName -ne '.'" not in code:
            raise ValueError(f"v{source} 不支持隔离调用，请手工验证")
        script.write_text(code.lstrip("\ufeff"), encoding="utf-8-sig")
        packages.append(dict(path=str(package), version=source, script=str(script), sha256=digest(package)))
    target = out / f"RMTv{version}_{arch}.zip"
    packages.append(dict(path=str(target), version=version, sha256=digest(target)))
    def order(p):
        number, _, preview = p["version"].partition("F")
        return tuple(map(int, number.split("."))), not preview, int(preview or 0)
    if any(order(a) >= order(b) for a, b in zip(packages, packages[1:])):
        raise ValueError("升级顺序须为旧版到新版")
    plan = run / f"chain-{arch}.json"
    plan.write_text(json.dumps(packages, ensure_ascii=False, indent=2), encoding="utf-8")
    return execute(f"chain-{arch}", "pwsh", "-NoProfile", "-File", TOOLS / "Upgrade.ps1",
                   plan, arch, timeout=900)


if __name__ == "__main__":
    sys.exit(main())
