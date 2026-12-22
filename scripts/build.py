#!/usr/bin/env python3
"""Build the Apple silicon application from source and verified upstream assets."""
import argparse
import hashlib
import json
from pathlib import Path
import platform
import shutil
import subprocess
import tarfile
import tempfile
from urllib.parse import urlsplit

ROOT = Path(__file__).resolve().parents[1]
SOURCE = ROOT / "Source"
BUILD = ROOT / "build"
ASSETS = json.loads(Path(__file__).with_name("dependencies.json").read_text())


def digest(path):
    sha = hashlib.sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            sha.update(chunk)
    return sha.hexdigest()


def obtain(item, cache, offline):
    url = item["url"]
    path = cache / Path(urlsplit(url).path).name
    if not path.exists():
        if offline:
            raise SystemExit(f"本地缺少依赖文件 {path}")
        print(f"下载 {url}", flush=True)
        with tempfile.TemporaryDirectory(dir=cache) as stage:
            temp = Path(stage) / path.name
            subprocess.run(["curl", "--fail", "--location", "--proto", "=https",
                            "--retry", "3", "--connect-timeout", "30",
                            "--output", str(temp), url], check=True)
            if digest(temp) != item["sha256"]:
                raise SystemExit(f"下载文件校验失败 {path.name}")
            temp.replace(path)
    elif digest(path) != item["sha256"]:
        raise SystemExit(f"校验失败，请检查后移走缓存文件并重试 {path}")
    print(f"SHA-256 OK  {path.name}", flush=True)
    return path


def install_asset(path, item, contents):
    if "destination" in item:
        shutil.copyfile(path, contents / item["destination"])
        return
    # Copy only the regular files in our manifest. Ignore archive paths and links.
    missing = dict(item["files"])
    with tarfile.open(path, "r|*") as archive:
        for member in archive:
            name = Path(member.name).name
            if member.isfile() and name in missing:
                target = contents / missing.pop(name)
                with archive.extractfile(member) as src, target.open("xb") as dest:
                    shutil.copyfileobj(src, dest)
    if missing:
        raise SystemExit(f"{path.name} 缺少文件 {list(missing)}")


def assemble(app, assets):
    contents = app / "Contents"
    for folder in ["MacOS", "Frameworks", "Helpers", "Resources/Speech"]:
        (contents / folder).mkdir(parents=True)
    for item, path in zip(ASSETS, assets):
        install_asset(path, item, contents)
    src = SOURCE / "src"
    shutil.copyfile(src / "Info.plist", contents / "Info.plist")
    shutil.copyfile(src / "JianJi.icns", contents / "Resources/JianJi.icns")
    notices = contents / "Resources/licenses"
    notices.mkdir()
    for license_file in (SOURCE / "licenses").glob("*.txt"):
        shutil.copyfile(license_file, notices / license_file.name)
    shutil.copyfile(ROOT / "LICENSE", notices / "JianJi-MIT.txt")
    for folder in ["Frameworks", "Helpers"]:
        for file in sorted((contents / folder).iterdir()):
            file.chmod(0o755)
            subprocess.run(["codesign", "--force", "--sign", "-", file], check=True)
    subprocess.run([
        "swiftc", "-target", "arm64-apple-macos26.0",
        "-module-cache-path", BUILD / "cache", "-O",
        "-import-objc-header", src / "c-api.h",
        "-L", contents / "Frameworks", "-lsherpa-onnx-c-api",
        "-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks",
        *sorted(src.glob("*.swift")), "-o", contents / "MacOS/JianJi",
    ], check=True)
    subprocess.run(["codesign", "--force", "--sign", "-", app], check=True)
    subprocess.run(["codesign", "--verify", "--deep", "--strict", app], check=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--cache", type=Path, default=ROOT / ".cache")
    parser.add_argument("--offline", action="store_true", help="仅使用已有的依赖缓存")
    args = parser.parse_args()
    if platform.system() != "Darwin" or platform.machine() != "arm64":
        raise SystemExit("需要 Apple 芯片 Mac 和原生 arm64 工具链。")
    output = BUILD / "简记会议.app"
    if output.exists():
        raise SystemExit(f"请先移走之前的构建产物 {output}")
    args.cache.mkdir(parents=True, exist_ok=True)
    assets = [obtain(item, args.cache, args.offline) for item in ASSETS]
    BUILD.mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory(dir=BUILD) as stage:
        app = Path(stage) / output.name
        assemble(app, assets)
        app.rename(output)
    print(f"构建完成 {output}")


if __name__ == "__main__":
    main()
