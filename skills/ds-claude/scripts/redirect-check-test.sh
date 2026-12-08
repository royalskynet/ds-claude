#!/usr/bin/env bash
# redirect-check.sh 自測：好設定要過，壞 JSON、指向不存在腳本、多出預設範本沒有的 rules key 都要 fail。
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
printf '{"keep_marker":"K","rules":{"sonnet":{"to":"x","cmd":"bash %s <workdir> mid"},"haiku":{"to":"x","cmd":"bash %s <workdir> easy"}}}' "$good" "$good" > "$T/extra.json"
bash "$H" "$T/extra.json" >/dev/null && fail "多出預設範本沒有的 rules key 應 fail"
printf '{"keep_marker":"K","extra_rules":["haiku"],"rules":{"sonnet":{"to":"x","cmd":"bash %s <workdir> mid"},"haiku":{"to":"x","cmd":"bash %s <workdir> easy"}}}' "$good" "$good" > "$T/extra-ok.json"
bash "$H" "$T/extra-ok.json" >/dev/null || fail "列進 extra_rules 的 key 應 PASS"
echo "PASS redirect-check-test"
