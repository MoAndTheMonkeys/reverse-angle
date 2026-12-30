from pathlib import Path
import ast
import subprocess
import tempfile
import xml.etree.ElementTree as ET
import json
import re
import shutil
import sys

root = Path(__file__).resolve().parent
ET.parse(root / json.loads((root / "t3.json").read_text())["iconPath"])
tracked = subprocess.check_output(["git", "ls-files", "-z"]).decode().split("\0")
private_types = (".zip", ".mp4", ".mov", ".reverse", ".reverseid", ".receipt", ".book", ".open", ".jsonl")
private_folders = {"evidence", "sessions", "reverse angle"}
if any(
    name.endswith(private_types)
    or private_folders.intersection(name.split("/")[:-1])
    or Path(name).match("reverse-angle-*.json")
    or Path(name).match("screening-*.json")
    for name in map(str.lower, tracked)
):
    raise SystemExit("Keep screening evidence and media off Git.")
for path in (root / "tools").rglob("*.py"):
    ast.parse(path.read_bytes(), filename=str(path))
with tempfile.TemporaryDirectory() as scratch:
    binary = Path(scratch) / "analysis-tests.exe"
    subprocess.run(["rustc", "--test", "native/analysis.rs", "-o", binary], check=True)
    subprocess.run([binary], check=True)
native = root / "native"
spec = (native / "project.yml").read_text()
listed = set(re.findall(r"- path: (\S+\.swift)$", spec, re.M))
apps = {p.name for p in native.glob("*.swift") if p.name != "Icon.swift" and not p.stem.endswith("Checks")}
if listed != apps:
    raise SystemExit(f"native/project.yml sources differ from native Swift files: missing {sorted(apps - listed)}, absent {sorted(listed - apps)}")
for key in ("NSCameraUsageDescription", "NSMicrophoneUsageDescription", "NSFaceIDUsageDescription", "CURRENT_PROJECT_VERSION: 14"):
    if key not in spec:
        raise SystemExit(f"native/project.yml lacks {key}")
logo = (native / "Logo.swift").read_text(encoding="utf8")
for name in ("Icon.svg", "IconSmall.svg"):
    drawing = (native / name).read_text(encoding="utf8")
    outline = re.search(r' d="([^"]*)"', drawing)[1]
    x, y, radius = re.search(r'<circle cx="(\d+)" cy="(\d+)" r="(\d+)"', drawing).groups()
    if f'"{outline}",eye:CGPoint(x:{x},y:{y}),radius:{radius})' not in logo:
        raise SystemExit(f"native/Logo.swift draws another logo than native/{name}")
for harness in native.glob("*Checks.swift"):
    if not re.search(r"@main\s+(?:enum|struct)\s+\w+", harness.read_text(encoding="utf8")):
        raise SystemExit(f"{harness.name} needs a standalone entry point")
for script in native.glob("*.sh"):
    if b"\r" in script.read_bytes():
        raise SystemExit(f"{script.name} must use LF line endings")
if sys.platform == "darwin" and shutil.which("swiftc") and (native / "rehearsal.mp4").exists():
    subprocess.run(["bash", native / "test.sh"], check=True)
