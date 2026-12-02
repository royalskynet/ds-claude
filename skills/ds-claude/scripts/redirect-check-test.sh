#!/usr/bin/env bash
# redirect-check.sh 自測：好設定要過，壞 JSON、指向不存在腳本都要 fail。
set -u
H="$(cd "$(dirname "$0")" && pwd)/redirect-check.sh"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
fail() { echo "FAIL: $*"; exit 1; }
good="$(cd "$(dirname "$H")" && pwd)/ds-dispatch.sh"
printf '{"exempt_types":[],"keep_marker":"K","rules":{"sonnet":{"to":"x","cmd":"bash %s <workdir> mid"}}}' "$good" > "$T/good.json"
bash "$H" "$T/good.json" >/dev/null || fail "好設定應 PASS"
echo '{broken' > "$T/bad.json"
bash "$H" "$T/bad.json" >/dev/null && fail "壞 JSON 應 fail"
printf '{"keep_marker":"K","rules":{"sonnet":{"to":"x","cmd":"bash /nonexistent/zzz.sh <workdir>"}}}' > "$T/missing.json"
bash "$H" "$T/missing.json" >/dev/null && fail "指向不存在腳本應 fail"
bash "$H" "$T/nope.json" >/dev/null && fail "找不到設定檔應 fail"
echo "PASS redirect-check-test"
