#!/bin/zsh
# 给已提交、已通过门禁的提交打 annotated tag 并推送。
# 不 git add、不 git commit、不创建 GitHub Release（Release 只在 1.4 收尾手工发一次）。
#
#   ./Scripts/tagpush.sh 1.4.2
#
# 退出码：
#   10 工作区不干净
#   11 不在 main
#   12 本地或远端 tag 已存在
#   13 preflight 失败
#   14 app 内版本与 tag 不一致
#   15 push 失败
#   16 版本格式不对
#   17 缺少用户手动验证确认
set -euo pipefail

# 强制发布门禁：自动化通过不等于用户手动验证通过。
# 只有用户明确确认后，才允许继续到任何 push/tag 操作。
if [[ "${PINSNAP_MANUAL_CONFIRM:-}" != "YES" || "${PINSNAP_MANUAL_TEST:-}" != "PASS" ]]; then
  echo "✗ 未推送：必须先完成 /Applications/PinSnap.app 手动测试，并设置："
  echo "  PINSNAP_MANUAL_CONFIRM=YES PINSNAP_MANUAL_TEST=PASS"
  exit 17
fi

if [[ ! -d /Applications/PinSnap.app ]]; then
  echo "✗ 未推送：/Applications/PinSnap.app 不存在，必须先安装供用户手动测试"
  exit 17
fi

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
VERSION="${1:?用法: Scripts/tagpush.sh 1.4.2}"

[[ "$VERSION" =~ ^1\.4\.[0-9]+$ ]] || { echo "✗ 版本必须形如 1.4.x"; exit 16; }

BRANCH="$(git -C "$ROOT" branch --show-current)"
[[ "$BRANCH" == "main" ]] || { echo "✗ 只能在 main 上打标签，当前 $BRANCH"; exit 11; }

if [[ -n "$(git -C "$ROOT" status --porcelain)" ]]; then
  echo "✗ 工作区不干净：先提交或还原再打标签"
  git -C "$ROOT" status --short
  exit 10
fi

if git -C "$ROOT" rev-parse -q --verify "refs/tags/v$VERSION" >/dev/null; then
  echo "✗ 本地已存在 tag v$VERSION"
  exit 12
fi
if git -C "$ROOT" ls-remote --exit-code --tags origin "refs/tags/v$VERSION" >/dev/null 2>&1; then
  echo "✗ 远端已存在 tag v$VERSION"
  exit 12
fi

BUILD="$(git -C "$ROOT" rev-list --count HEAD)"
if ! "$ROOT/Scripts/preflight.sh" "$VERSION" "$BUILD"; then
  echo "✗ preflight 未通过，未打标签"
  exit 13
fi

GOT="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' \
      "$ROOT/build/PinSnap.app/Contents/Info.plist" 2>/dev/null || echo "")"
[[ "$GOT" == "$VERSION" ]] || { echo "✗ 版本不一致：app=$GOT tag=$VERSION"; exit 14; }

git -C "$ROOT" tag -a "v$VERSION" -m "PinSnap $VERSION"

if ! git -C "$ROOT" push origin main; then
  echo "✗ push main 失败"
  exit 15
fi
if ! git -C "$ROOT" push origin "v$VERSION"; then
  echo "✗ push tag 失败（本地 tag 已创建）"
  exit 15
fi

echo "✓ 已推送 v$VERSION（build $BUILD）"
echo "  GitHub Release 留到 1.4 收尾统一发布"
