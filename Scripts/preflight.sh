#!/bin/zsh
# 发布前门禁：构建 → 签名 → 自测断言 → 几何回归。
# 只验证可发布性，不提交、不打标签、不发 Release。
#
#   ./Scripts/preflight.sh [版本号] [build号]
#
# 退出码：
#   0  全部通过
#   20 构建失败
#   21 自测断言失败 / 缺少期望日志
#   22 自测超时
#   23 几何回归失败
#   24 签名校验失败
#   25 dmg 打包失败
#
# 注意：不要开 set -e。计时循环里的 (( ticks + 1 )) 在旧式写法下返回非 0 会导致脚本早退。
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
VERSION="${1:-$(git -C "$ROOT" describe --tags --abbrev=0 2>/dev/null | sed 's/^v//')}"
VERSION="${VERSION:-1.4.0}"
BUILD="${2:-$(git -C "$ROOT" rev-list --count HEAD 2>/dev/null || echo 1)}"
BIN="$ROOT/build/PinSnap.app/Contents/MacOS/PinSnap"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/pinsnap-preflight.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT

fail() {
  echo "✗ $1"
  exit "${2:-21}"
}

echo "== 构建 $VERSION ($BUILD) =="
if ! "$ROOT/Scripts/build.sh" "$VERSION" "$BUILD" >"$TMP/build.log" 2>&1; then
  cat "$TMP/build.log"
  fail "构建失败" 20
fi
/usr/bin/codesign --verify --deep --strict "$ROOT/build/PinSnap.app" || fail "签名校验失败" 24

# run_case 名称 期望日志 超时秒 期望退出码 [环境变量...]
run_case() {
  local name="$1" token="$2" limit="${3:-25}" expect_exit="${4:-0}"
  shift 4
  local log="$TMP/$name.log" pid rc ticks=0

  env PINSNAP_AUTOTEST=1 PINSNAP_AUTOTEST_STRICT=1 \
      PINSNAP_PREFS_SUITE="pinsnap-preflight-$name" "$@" "$BIN" >"$log" 2>&1 &
  pid=$!

  while kill -0 "$pid" 2>/dev/null; do
    sleep 0.1
    ticks=$((ticks + 1))
    if (( ticks > limit * 10 )); then
      kill -9 "$pid" 2>/dev/null
      wait "$pid" 2>/dev/null
      fail "$name 超时 ${limit}s" 22
    fi
  done

  wait "$pid"
  rc=$?
  if (( rc != expect_exit )); then
    tail -n 15 "$log"
    fail "$name 退出码 $rc（期望 $expect_exit）" 21
  fi
  if ! grep -Eq "$token" "$log"; then
    tail -n 15 "$log"
    fail "$name 缺少断言 /$token/" 21
  fi
  echo "✓ $name"
}

echo "== 自测 =="
# 核心回归：每一版都跑，任何一条退化都不允许发版。
run_case geometry    'self-test geometry: PASS'          30 0 PINSNAP_AUTOTEST_REGION=1 PINSNAP_AUTOTEST_DUMP=1
run_case placeholder 'alpha=.*placeholder=true'          20 0 PINSNAP_AUTOTEST_PLACEHOLDER=1
run_case fastdrag    'fastdrag after snapshot: phase=editing' 25 0 PINSNAP_AUTOTEST_FASTDRAG=1
run_case cancel      'cancel-mid-capture result: editorPresent=false' 25 0 PINSNAP_AUTOTEST_CANCELDURINGCAPTURE=1

# 1.4.0 起：设置底座
run_case settings    'check: reset.delay PASS'           20 0 PINSNAP_AUTOTEST_SETTINGS=1
# 1.4.2：取色放大镜的像素采样纯逻辑回归，不触发额外屏幕遮罩。
run_case color-sampler '1.4.2 pixel mapping:.*colorSampler=true ok=true' 20 0 PINSNAP_AUTOTEST_142=1
# 1.4.4：箭头/线条工具的三种样式回归，复用区域截图编辑器但不启动额外真实截图。
run_case line 'PinSnap line styles:.*solid=true dashed=true arrow=true geometry=true ok=true' 20 0 PINSNAP_AUTOTEST_LINE=1

# 负向自证：严格模式必须把失败翻成退出码 2，否则门禁形同虚设。
run_case negative    'negative-control FAIL'             15 2 PINSNAP_AUTOTEST_SELFTEST_NEGATIVE=1

# 后续版本在此追加：
# 1.4.1: delay / repeat
# 1.4.2: magnifier
# 1.4.4: line styles
# 1.4.5: autocopy / autosave
# 1.4.6: recent / hotkey
# 1.4.7: history_filter / retention / history_codec

echo "== 几何回归 =="
if ! "$ROOT/Scripts/verify-geometry.sh" 0 >"$TMP/geometry.log" 2>&1; then
  tail -n 20 "$TMP/geometry.log"
  fail "几何对齐失败" 23
fi
echo "✓ geometry-align"

if [[ "${PREFLIGHT_DMG:-0}" == "1" ]]; then
  echo "== 打包 dmg =="
  if ! "$ROOT/Scripts/package-dmg.sh" "$VERSION" >"$TMP/dmg.log" 2>&1; then
    tail -n 10 "$TMP/dmg.log"
    fail "dmg 打包失败" 25
  fi
  tail -n 2 "$TMP/dmg.log"
fi

echo "PREFLIGHT PASS $VERSION ($BUILD)"
