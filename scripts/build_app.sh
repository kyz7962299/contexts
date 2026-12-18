#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

python3 -B - "$@" <<'PY'
from __future__ import annotations

import argparse
import hashlib
import json
import os
import plistlib
import re
import shlex
import shutil
import subprocess
from pathlib import Path
from scripts.version import next_beta, release_version

parser = argparse.ArgumentParser(prog="build_app.sh")
parser.add_argument("--beta", action="store_true", help="build a numbered local Beta without replacing the release app")
args = parser.parse_args()
root = Path.cwd()
app_name = os.environ.get("CONTEXTS_APP_NAME", "Contexts").strip() or "Contexts"
bundle_id = os.environ.get("CONTEXTS_BUNDLE_ID", "local.contexts.app").strip() or "local.contexts.app"
icon_name = os.environ.get("CONTEXTS_APP_ICON", "logo2").strip() or "logo2"
version, build = release_version()
app_version = os.environ.get("CONTEXTS_APP_VERSION", "").strip() or version
if args.beta:
    bundle_id = "local.contexts.beta"
    build_version = next_beta()
    app_name = f"Contexts Beta {build_version}"
else:
    build_version = os.environ.get("CONTEXTS_BUILD_VERSION", "").strip() or (
        next_beta() if bundle_id == "local.contexts.beta" else build
    )
exec_name = "Contexts"
sign_identity = os.environ.get("CONTEXTS_SIGN_IDENTITY", "-").strip() or "-"
sign_options = [] if sign_identity == "-" else ["--options", "runtime", "--timestamp"]

def sign(path: Path, identifier: str | None = None) -> None:
    identifier_args = ["--identifier", identifier] if identifier else []
    subprocess.run(
        ["codesign", "--force", "--sign", sign_identity, *sign_options, *identifier_args, str(path)],
        check=True,
    )

github_repo = os.environ.get("CONTEXTS_GITHUB_REPO", "").strip()
if not github_repo:
    try:
        origin_url = subprocess.check_output(
            ["git", "remote", "get-url", "origin"],
            cwd=str(root),
            text=True,
            stderr=subprocess.DEVNULL,
        ).strip()
        m_repo = re.search(r"github\.com[:/]([^/]+/[^/]+?)(?:\.git)?$", origin_url)
        if m_repo:
            github_repo = m_repo.group(1)
    except Exception:
        github_repo = ""
if not github_repo:
    github_repo = "kyz7962299/contexts"

final_app = root / f"dist/{app_name}.app"
final_app.parent.mkdir(parents=True, exist_ok=True)
(final_app.parent / ".metadata_never_index").touch()

# Build in a non-.app staging directory first so LaunchServices never indexes an incomplete bundle
staging = root / "build" / f"staging_{exec_name}"
if staging.exists():
    shutil.rmtree(staging)
contents = staging / "Contents"
(contents / "MacOS").mkdir(parents=True, exist_ok=True)
(contents / "Helpers").mkdir(parents=True, exist_ok=True)
resources = contents / "Resources"
resources.mkdir(parents=True, exist_ok=True)

# 1. Validate .strings syntax & key parity
localizations = ["zh-Hans", "en"]
source_resources = root / "app/Resources"
tables = sorted(source_resources.rglob("*.strings"))
for lang in localizations:
    if source_resources / f"{lang}.lproj/Localizable.strings" not in tables:
        raise FileNotFoundError(f"Missing {lang} localization")
subprocess.run(["plutil", "-lint", *map(str, tables)], check=True)

zh_dict = plistlib.loads(subprocess.check_output(["plutil", "-convert", "xml1", "-o", "-", str(source_resources / "zh-Hans.lproj/Localizable.strings")]))
en_dict = plistlib.loads(subprocess.check_output(["plutil", "-convert", "xml1", "-o", "-", str(source_resources / "en.lproj/Localizable.strings")]))
missing_en = set(zh_dict) - set(en_dict)
missing_zh = set(en_dict) - set(zh_dict)
if missing_en or missing_zh:
    raise RuntimeError(f"Localization key mismatch: missing_en={missing_en}, missing_zh={missing_zh}")

# 2. Verify all SF Symbols referenced in Swift sources exist on this macOS SDK
symbols: set[str] = set()
app_symbols_file = root / "app/Views/Shared/AppSymbols.swift"
if app_symbols_file.is_file():
    for m in re.finditer(r'static let \w+\s*=\s*"([^"]*)"', app_symbols_file.read_text(encoding="utf-8")):
        symbols.add(m.group(1))
for swift_file in sorted((root / "app").rglob("*.swift")):
    txt = swift_file.read_text(encoding="utf-8")
    for m in re.finditer(r'(?:systemImage|systemName):\s*"([^"]*)"', txt):
        symbols.add(m.group(1))
if "" in symbols:
    raise RuntimeError("Empty SF Symbol literal found in Swift sources")

check_swift = (
    "import AppKit\n"
    f"let names = {json.dumps(sorted(symbols))}\n"
    "var missing: [String] = []\n"
    "for n in names { if NSImage(systemSymbolName: n, accessibilityDescription: nil) == nil { missing.append(n) } }\n"
    "if !missing.isEmpty { fputs(\"Missing SF Symbols: \\(missing)\\n\", stderr); exit(1) }\n"
)
subprocess.run(["swift", "-"], input=check_swift, text=True, check=True)
print(f"Verified {len(symbols)} SF Symbols & {len(zh_dict)} localization keys.")

# 3. Compile Swift 6 PDF helper & main app
sdk = subprocess.check_output(["xcrun", "--show-sdk-path"], text=True).strip()
helper = contents / "Helpers/contexts-pdf"
subprocess.run(
    [
        "xcrun", "swiftc", "-swift-version", "6", "-strict-concurrency=complete", "-warnings-as-errors",
        "-O", "-target", "arm64-apple-macosx26.0", "-sdk", sdk,
        str(root / "native/pdf_text.swift"), "-o", str(helper),
    ],
    check=True,
)
sign(helper, f"{bundle_id}.pdf")

swift_sources = sorted(str(p) for p in (root / "app").rglob("*.swift"))
subprocess.run(
    [
        "xcrun", "swiftc", "-swift-version", "6", "-strict-concurrency=complete", "-warnings-as-errors",
        "-O", "-parse-as-library", "-target", "arm64-apple-macosx26.0", "-sdk", sdk,
        *swift_sources, "-o", str(contents / f"MacOS/{exec_name}"),
    ],
    check=True,
)

# 4. Compile app icon asset (or reuse cached assets under CommandLineTools without actool)
icon_info = root / "build/icon-info.plist"
icon_output = root / "build/icon-compiled"
icon_source = root / f"app/Assets/{icon_name}.icon"
if not icon_source.exists():
    raise FileNotFoundError(f"Missing icon bundle: {icon_source}")
has_actool = subprocess.run(["xcrun", "--find", "actool"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL).returncode == 0
if has_actool:
    if icon_output.exists():
        shutil.rmtree(icon_output)
    icon_output.mkdir(parents=True, exist_ok=True)
    subprocess.run(
        [
            "xcrun", "actool", str(icon_source),
            "--compile", str(icon_output),
            "--platform", "macosx",
            "--minimum-deployment-target", "26.0",
            "--app-icon", icon_name,
            "--output-partial-info-plist", str(icon_info),
            "--target-device", "mac",
            "--product-type", "com.apple.product-type.application",
        ],
        check=True,
        stdout=subprocess.DEVNULL,
    )
    for asset in icon_output.iterdir():
        if asset.is_file():
            shutil.copy2(asset, resources / asset.name)
else:
    icon_output.mkdir(parents=True, exist_ok=True)
    cached_files = [p for p in icon_output.iterdir() if p.is_file()]
    if cached_files:
        for asset in cached_files:
            shutil.copy2(asset, resources / asset.name)
    else:
        default_res = root / "dist/Contexts.app/Contents/Resources"
        for name in ("Assets.car", f"{icon_name}.icns"):
            existing = default_res / name
            if existing.is_file():
                shutil.copy2(existing, resources / name)
                shutil.copy2(existing, icon_output / name)
    if not icon_info.is_file():
        raise RuntimeError("actool is unavailable and cached build/icon-info.plist is missing")

# 5. Copy localizations & provider icons
for lang in localizations:
    shutil.copytree(source_resources / f"{lang}.lproj", resources / f"{lang}.lproj")

provider_icons = resources / "ProviderIcons"
provider_icons.mkdir(exist_ok=True)
for pdf in sorted((source_resources / "ProviderIcons").glob("*.pdf")):
    shutil.copy2(pdf, provider_icons / pdf.name)

brand_marks_src = source_resources / "BrandMarks"
if brand_marks_src.is_dir():
    brand_marks_dst = resources / "BrandMarks"
    brand_marks_dst.mkdir(exist_ok=True)
    for svg in sorted(brand_marks_src.glob("*.svg")):
        shutil.copy2(svg, brand_marks_dst / svg.name)

sounds_src = source_resources / "Sounds"
if sounds_src.is_dir():
    sounds_dst = resources / "Sounds"
    sounds_dst.mkdir(exist_ok=True)
    for audio_file in sorted(sounds_src.iterdir()):
        if audio_file.is_file() and audio_file.suffix.lower() in {".wav", ".caf", ".aiff", ".mp3"}:
            shutil.copy2(audio_file, sounds_dst / audio_file.name)

# 6. Write Info.plist & workspace.json (isolating data_home automatically for non-default bundle IDs)
info = {
    "CFBundleName": app_name,
    "CFBundleDisplayName": app_name,
    "CFBundleIdentifier": bundle_id,
    "CFBundleExecutable": exec_name,
    "CFBundlePackageType": "APPL",
    "CFBundleShortVersionString": app_version,
    "CFBundleVersion": build_version,
    "CFBundleDevelopmentRegion": "zh-Hans",
    "CFBundleLocalizations": localizations,
    "LSMinimumSystemVersion": "26.0",
    "LSUIElement": False,
    "NSPrincipalClass": "NSApplication",
    "NSHighResolutionCapable": True,
    "ContextsGitHubRepo": github_repo,
    "ContextsUpdatePublicKey": (root / "scripts/update-public-key.txt").read_text().strip(),
}
info.update(plistlib.loads(icon_info.read_bytes()))
(contents / "Info.plist").write_bytes(plistlib.dumps(info))

raw_data_home = os.environ.get("CONTEXTS_DATA_HOME", "").strip()
if not raw_data_home and bundle_id != "local.contexts.app":
    suffix = re.sub(r"[^a-z0-9-]+", "-", bundle_id.split(".")[-1].lower()).strip("-") or "beta"
    raw_data_home = f"~/.contexts-{suffix}"

raw_data_home = raw_data_home or "~/.contexts"
workspace_cfg = {"data_home": raw_data_home}
(resources / "workspace.json").write_text(
    json.dumps(workspace_cfg, indent=2) + "\n",
    encoding="utf-8",
)

# 7. Bundle the relocatable arm64 runtime, including its upstream license files.
# https://github.com/astral-sh/python-build-standalone/releases/tag/20261215
runtime_name = "cpython-3.11.18+20261215-aarch64-apple-darwin-install_only.tar.gz"
runtime_sha256 = "d9fcb9ccd4e3bc66bc775bdf595789bc5bd1a12716d2742a0f071e7f8502446f"

def verify_runtime(archive: Path) -> None:
    digest = hashlib.sha256()
    with archive.open("rb") as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(block)
    if digest.hexdigest() != runtime_sha256:
        raise RuntimeError(f"Python runtime checksum mismatch: {archive}")

offline_archive = os.environ.get("CONTEXTS_PYTHON_ARCHIVE", "").strip()
archive = Path(offline_archive).expanduser() if offline_archive else root / "build" / runtime_name
if not offline_archive and not archive.is_file():
    partial = archive.with_suffix(".download")
    try:
        subprocess.run(
            ["/usr/bin/curl", "--fail", "--location", "--silent", "--show-error", "--retry", "2",
             "--output", str(partial),
             f"https://github.com/astral-sh/python-build-standalone/releases/download/20261215/{runtime_name}"],
            check=True,
        )
        verify_runtime(partial)
        partial.replace(archive)
    finally:
        partial.unlink(missing_ok=True)
verify_runtime(archive)

subprocess.run(["/usr/bin/tar", "-xzf", str(archive), "-C", str(resources)], check=True)
runtime = resources / "python"
mach_o_magics = {b"\xcf\xfa\xed\xfe", b"\xfe\xed\xfa\xcf", b"\xca\xfe\xba\xbe", b"\xca\xfe\xba\xbf"}
for binary in sorted(runtime.rglob("*")):
    if binary.is_symlink() or not binary.is_file():
        continue
    with binary.open("rb") as stream:
        if stream.read(4) not in mach_o_magics:
            continue
    sign(binary)

workspace = resources / "Workspace"
(workspace / "scripts").mkdir(parents=True)
for name in ("contexts_bridge.py", "seed_beta_demo.py"):
    shutil.copy2(root / "scripts" / name, workspace / "scripts" / name)
for name in ("contexts_core", "bin", "skills/contexts"):
    shutil.copytree(root / name, workspace / name, symlinks=True, ignore=shutil.ignore_patterns("__pycache__", "*.pyc"))

launcher = workspace / "skills/contexts/scripts/contexts"
launcher.rename(launcher.with_suffix(".py"))
launcher.write_text(
    "#!/bin/sh\n"
    'set -eu\n'
    'script=$(/bin/realpath "$0")\n'
    'resources=$(/bin/realpath "${script%/*}/../../../..")\n'
    'if [ -z "${CONTEXTS_HOME:-}" ]; then\n'
    f'    export CONTEXTS_HOME={shlex.quote(raw_data_home)}\n'
    'fi\n'
    'unset CONTEXTS_APP_ROOT\n'
    'export CONTEXTS_CLI_EXECUTABLE="$0"\n'
    'export CONTEXTS_PDF_BIN="$resources/../Helpers/contexts-pdf"\n'
    'exec "$resources/python/bin/python3" -IB "$script.py" "$@"\n',
    encoding="utf-8",
)
launcher.chmod(0o755)

# 8. Verify the signed staging bundle before replacing the previous build.
sign(staging, bundle_id)
subprocess.run(["codesign", "--verify", "--deep", "--strict", str(staging)], check=True)
if final_app.exists():
    shutil.rmtree(final_app)
staging.rename(final_app)

final_app.touch()
if args.beta:
    (root / "build" / "last-beta").write_text(build_version + "\n")
lsregister = Path("/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister")
if not args.beta and os.environ.get("CONTEXTS_REGISTER_APP", "1") != "0" and lsregister.is_file():
    subprocess.run([str(lsregister), "-f", str(final_app)], check=False)
print(f"Built signed app: {final_app}")
PY
