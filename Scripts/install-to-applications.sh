#!/bin/zsh
# 将已构建、已签名的 PinSnap 安装到 /Applications，供用户手动验证。
# 默认拒绝替换；必须显式确认，避免误替换正在使用的应用。
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
VERSION="${1:?用法: Scripts/install-to-applications.sh 1.4.3 1}"
BUILD_NUMBER="${2:?用法: Scripts/install-to-applications.sh 1.4.3 1}"
SOURCE="$ROOT/build/PinSnap.app"
DEST="/Applications/PinSnap.app"
STAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP="/Applications/PinSnap.app.backup-$STAMP"

if [[ "${PINSNAP_INSTALL_CONFIRM:-}" != "YES" ]]; then
  echo "✗ 未安装：请先确认 PINSNAP_INSTALL_CONFIRM=YES"
  echo "  目标：$DEST"
  exit 30
fi

[[ -d "$SOURCE" ]] || { echo "✗ 缺少构建产物：$SOURCE"; exit 31; }
EXPECTED_VERSION="$VERSION" EXPECTED_BUILD="$BUILD_NUMBER" APP_PATH="$SOURCE" \
  /usr/bin/python3 - <<'PY'
import os
import plistlib
from pathlib import Path

app = Path(os.environ["APP_PATH"])
with (app / "Contents/Info.plist").open("rb") as f:
    info = plistlib.load(f)
version = str(info.get("CFBundleShortVersionString", ""))
build = str(info.get("CFBundleVersion", ""))
if version != os.environ["EXPECTED_VERSION"] or build != os.environ["EXPECTED_BUILD"]:
    raise SystemExit(f"构建版本不匹配：app={version} build={build}")
PY

if /usr/bin/pgrep -x PinSnap >/dev/null 2>&1; then
  echo "✗ PinSnap 正在运行，请先退出 /Applications/PinSnap.app"
  exit 32
fi

if [[ -e "$DEST" ]]; then
  echo "备份当前应用：$DEST -> $BACKUP"
  /bin/mv "$DEST" "$BACKUP"
fi

/bin/cp -R "$SOURCE" "$DEST"
/usr/bin/codesign --verify --deep --strict "$DEST"

SOURCE="$SOURCE" DEST="$DEST" /usr/bin/python3 - <<'PY'
import hashlib
import os
from pathlib import Path

source = Path(os.environ["SOURCE"]) / "Contents/MacOS/PinSnap"
dest = Path(os.environ["DEST"]) / "Contents/MacOS/PinSnap"
def digest(path):
    h = hashlib.sha256()
    with path.open("rb") as f:
        for block in iter(lambda: f.read(1024 * 1024), b""):
            h.update(block)
    return h.hexdigest()
if digest(source) != digest(dest):
    raise SystemExit("安装后可执行文件校验失败")
PY

/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$DEST/Contents/Info.plist"
/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$DEST/Contents/Info.plist"
echo "✓ 已安装到 $DEST"
if [[ -d "$BACKUP" ]]; then
  echo "  旧版本备份：$BACKUP"
fi
