"""書き出したアプリを、GitHub Releases に載せる zip にまとめる（手元でも GitHub Actions でも使う）。

  python tools/package_release.py windows   # dist/SDFX Music Maker.exe ほか → dist/SDFX-Music-Maker-v<版>-windows-x86_64.zip
  python tools/package_release.py macos     # dist/SDFX Music Maker.app → dist/SDFX-Music-Maker-v<版>-macos-universal.zip（ditto を使うので macOS のみ）

版は project.godot の config/version から読む。作った zip のパスを最後に 1 行で出す。
"""
import pathlib
import re
import subprocess
import sys
import zipfile

ROOT = pathlib.Path(__file__).resolve().parent.parent
DIST = ROOT / "dist"
APP = "SDFX Music Maker"


def version() -> str:
    m = re.search(r'^config/version="([^"]+)"', (ROOT / "project.godot").read_text(encoding="utf-8"), re.M)
    if not m:
        sys.exit("project.godot に config/version がありません")
    return m.group(1)


def windows(ver: str) -> pathlib.Path:
    files = [f"{APP}.exe", f"{APP}.pck", "sfx_engine.windows.template_release.x86_64.dll"]
    for f in files:
        if not (DIST / f).is_file():
            sys.exit(f"dist/{f} がありません（先に Windows Desktop で書き出す）")
    out = DIST / f"SDFX-Music-Maker-v{ver}-windows-x86_64.zip"
    readme = (ROOT / "tools/release/readme_windows.txt").read_text(encoding="utf-8").replace("{version}", ver)
    license_text = (ROOT / "LICENSE").read_text(encoding="utf-8")
    with zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED) as z:
        for f in files:
            z.write(DIST / f, f"{APP}/{f}")
        # メモ帳で読みやすいように改行は CRLF
        z.writestr(f"{APP}/はじめに.txt", readme.replace("\n", "\r\n").encode("utf-8"))
        z.writestr(f"{APP}/LICENSE.txt", license_text.replace("\n", "\r\n").encode("utf-8"))
    return out


def macos(ver: str) -> pathlib.Path:
    app = DIST / f"{APP}.app"
    if not app.is_dir():
        sys.exit(f"dist/{APP}.app がありません（先に macOS で書き出す）")
    out = DIST / f"SDFX-Music-Maker-v{ver}-macos-universal.zip"
    out.unlink(missing_ok=True)
    # ditto は署名や実行属性を保ったまま zip にする（Python の zipfile だと署名が壊れる）
    subprocess.run(["ditto", "-c", "-k", "--keepParent", str(app), str(out)], check=True)
    return out


if __name__ == "__main__":
    if len(sys.argv) != 2 or sys.argv[1] not in ("windows", "macos"):
        sys.exit(__doc__)
    path = (windows if sys.argv[1] == "windows" else macos)(version())
    print(path)
