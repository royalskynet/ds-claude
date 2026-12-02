#!/usr/bin/env bash
# ds-dispatch.sh 回歸：假 dcq（不碰任何模型），驗 symlink 解析、od 展開、非正本拒跑訊息。
set -u
H="$(cd "$(dirname "$0")" && pwd)/ds-dispatch.sh"
T="$(cd "$(mktemp -d)" && pwd -P)"; trap 'rm -rf "$T"' EXIT
fail() { echo "FAIL: $*"; exit 1; }
mkdir -p "$T/dev/orchestrator/bin" "$T/.local/bin" "$T/other" "$T/work"
cat > "$T/dev/orchestrator/bin/dcq" <<'S'
#!/usr/bin/env bash
echo "STUB sub=$1 MODELS=${DCQ_MODELS:-} ORDER=${DCQ_ORDER:-} tier=${!#}"
S
chmod +x "$T/dev/orchestrator/bin/dcq"
ln -s "$T/dev/orchestrator/bin/dcq" "$T/.local/bin/dcq"
printf 'order.easy=od\norder.mid=od\norder.hard=od\norder.default=od\n' > "$T/policy.conf"
run() { HOME="$T" PATH="$T/.local/bin:/usr/bin:/bin" DS_POLICY="$T/policy.conf" bash "$H" "$@" 2>&1; }

for tier in easy mid hard; do
  out="$(run "$T/work" "$tier")"; rc=$?
  [ "${rc}" -eq 0 ] && echo "$out" | grep -q "sub=contract MODELS=od ORDER= tier=$tier" || fail "contract ${tier}: ${out}"
  out="$(run "$T/work" "$tier" --ask q)"
  echo "$out" | grep -q "sub=ask MODELS=od ORDER= tier=$tier" || fail "ask ${tier}: ${out}"
done

# 連續 --ask：舊的 task/notes.md 要改名保留，不得留在原位（否則驗收動工前就過、派工被中止）
mkdir -p "$T/work/task"; echo old-answer > "$T/work/task/notes.md"
out="$(run "$T/work" easy --ask q2)"
[ ! -e "$T/work/task/notes.md" ] || fail "舊 notes.md 沒移走：${out}"
ls "$T/work/task"/notes.*.md >/dev/null 2>&1 || fail "舊答案沒被保留"
grep -q old-answer "$T/work/task"/notes.*.md || fail "保留的檔案內容不對"

# 非正本（衍生副本）必須拒跑、exit 2，且訊息可讀（不得是 unbound variable）
cp "$T/dev/orchestrator/bin/dcq" "$T/other/dcq"; rm "$T/.local/bin/dcq"; ln -s "$T/other/dcq" "$T/.local/bin/dcq"
out="$(run "$T/work" mid)"; rc=$?
[ $rc -eq 2 ] || fail "非正本應 exit 2，實得 ${rc}：${out}"
echo "$out" | grep -q "非正本 $T/other/dcq" || fail "拒跑訊息不含解析路徑：${out}"
echo "$out" | grep -q 'unbound' && fail "訊息含 unbound variable：${out}"
echo "PASS ds-dispatch"
