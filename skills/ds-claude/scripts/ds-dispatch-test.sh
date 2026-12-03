#!/usr/bin/env bash
# ds-dispatch.sh 回歸：假 dcq（不碰任何模型），驗 symlink 解析、od 展開、非正本拒跑訊息。
set -u
H="$(cd "$(dirname "$0")" && pwd)/ds-dispatch.sh"
T="$(cd "$(mktemp -d)" && pwd -P)"; trap 'rm -rf "$T"' EXIT
fail() { echo "FAIL: $*"; exit 1; }
mkdir -p "$T/dev/orchestrator/bin" "$T/.local/bin" "$T/other" "$T/work"
cat > "$T/dev/orchestrator/bin/dcq" <<'S'
#!/usr/bin/env bash
case "$1" in
  contract|ask|add)
    echo "STUB sub=$1 MODELS=${DCQ_MODELS:-} ORDER=${DCQ_ORDER:-} tier=${!#}" >&2
    [ "${FAKE_ADD_RC:-0}" -eq 0 ] || exit "$FAKE_ADD_RC"
    echo "dcq: 難度 x" >&2; echo "${FAKE_ID-fake-id-1}" ;;
  wait)   shift; echo "WAITARGS=$# $*" >> "$FAKE_LOG"; exit "${FAKE_WAIT_RC:-0}" ;;
  status) echo "${FAKE_STATUS:-fake-id-1 done}" ;;
esac
S
chmod +x "$T/dev/orchestrator/bin/dcq"
ln -s "$T/dev/orchestrator/bin/dcq" "$T/.local/bin/dcq"
printf 'order.easy=od\norder.mid=od\norder.hard=od\norder.default=od\n' > "$T/policy.conf"
export FAKE_LOG="$T/log"; : > "$FAKE_LOG"
cat > "$T/run.sh" <<'S'
#!/usr/bin/env bash
echo "RUN $*" >> "$FAKE_LOG"; echo "${FAKE_REVIEW_LINE:-PASS review: SKIP, fake}"; exit "${FAKE_REVIEW_RC:-0}"
S
run() { DS_RUN_BIN="$T/run.sh" HOME="$T" PATH="$T/.local/bin:/usr/bin:/bin" DS_POLICY="$T/policy.conf" bash "$H" "$@" 2>&1; }

for tier in easy mid hard; do
  out="$(run "$T/work" "$tier")"; rc=$?
  [ "${rc}" -eq 0 ] && echo "$out" | grep -q "sub=contract MODELS=od ORDER= tier=$tier" || fail "contract ${tier}: ${out}"
  out="$(run "$T/work" "$tier" --ask q)"
  echo "$out" | grep -q "sub=ask MODELS=od ORDER= tier=$tier" || fail "ask ${tier}: ${out}"
done

# 一步到底：wait 只收到一個參數（zsh 不拆字的坑）；入列失敗不進 wait；wait 失敗 → 同 rc；SKIPPED → exit 4
grep -q '^WAITARGS=1 fake-id-1$' "$FAKE_LOG" || fail "wait 參數不是單一 id：$(cat "$FAKE_LOG")"
: > "$FAKE_LOG"; out="$(FAKE_ADD_RC=7 run "$T/work" mid)"; rc=$?
[ $rc -eq 7 ] && [ ! -s "$FAKE_LOG" ] || fail "入列失敗應 exit 7 且不呼叫 wait：rc=${rc} log=$(cat "$FAKE_LOG")"
out="$(FAKE_ID= run "$T/work" mid)"; rc=$?
[ $rc -eq 2 ] && [ ! -s "$FAKE_LOG" ] || fail "沒有 id 應 exit 2 且不呼叫 wait：rc=${rc}"
out="$(FAKE_WAIT_RC=1 run "$T/work" mid)"; rc=$?
[ $rc -eq 1 ] && echo "$out" | grep -q '結果=FAIL' || fail "wait rc=1 應 exit 1 並印 FAIL：rc=${rc} ${out}"
out="$(FAKE_STATUS='fake-id-1 done skipped' run "$T/work" mid)"; rc=$?
[ $rc -eq 4 ] && echo "$out" | grep -q 'SKIPPED' || fail "SKIPPED 應 exit 4：rc=${rc} ${out}"
out="$(run "$T/work" mid)"; echo "$out" | tail -1 | grep -q '結果=PASS' || fail "成功最後一行應是 結果=PASS：${out}"

# 審查併進同一步：contract PASS 後呼叫 ds-run.sh --review；REJECT → exit 5；DS_REVIEW=0 不審；--ask 不審
: > "$FAKE_LOG"; out="$(run "$T/work" mid)"
grep -q "^RUN $T/work --review" "$FAKE_LOG" || fail "contract PASS 後沒接審查：$(cat "$FAKE_LOG")"
echo "$out" | tail -1 | grep -q 'review=PASS review: SKIP' || fail "最後一行沒帶審查欄：${out}"
# 審查範圍收斂到 scope.txt：每行 glob 變成一個 --path；沒有 scope.txt 就維持原樣（全 repo）
mkdir -p "$T/work/task"; printf 'a.py\ndocs/*\n' > "$T/work/task/scope.txt"
: > "$FAKE_LOG"; run "$T/work" mid >/dev/null
grep -q "^RUN $T/work --review --path a.py --path docs/\*$" "$FAKE_LOG" || fail "審查沒帶 scope 的 --path：$(cat "$FAKE_LOG")"
# 最後一行沒有結尾換行也不能漏
printf 'a.py\ndocs/*' > "$T/work/task/scope.txt"
: > "$FAKE_LOG"; run "$T/work" mid >/dev/null
grep -q "^RUN $T/work --review --path a.py --path docs/\*$" "$FAKE_LOG" || fail "scope.txt 無結尾換行時漏了最後一行：$(cat "$FAKE_LOG")"
rm -f "$T/work/task/scope.txt"
: > "$FAKE_LOG"; run "$T/work" mid >/dev/null
grep -q "^RUN $T/work --review$" "$FAKE_LOG" || fail "沒有 scope.txt 應照舊全審：$(cat "$FAKE_LOG")"
out="$(FAKE_REVIEW_RC=1 FAKE_REVIEW_LINE='REJECT: x' run "$T/work" mid)"; rc=$?
[ $rc -eq 5 ] && echo "$out" | grep -q 'REVIEW-FAIL' || fail "審查 REJECT 應 exit 5：rc=${rc} ${out}"
: > "$FAKE_LOG"; DS_REVIEW=0 run "$T/work" mid >/dev/null; grep -q '^RUN' "$FAKE_LOG" && fail "DS_REVIEW=0 仍呼叫審查"
: > "$FAKE_LOG"; run "$T/work" mid --ask q3 >/dev/null; grep -q '^RUN' "$FAKE_LOG" && fail "--ask 不該審查"

# --task：走 dcq add、wait 單一 id、不接審查
echo '## 任務' > "$T/job.md"; : > "$FAKE_LOG"
out="$(run "$T/work" mid --task "$T/job.md")"; rc=$?
[ $rc -eq 0 ] && echo "$out" | grep -q "sub=add .*tier=mid" || fail "--task 沒走 add：rc=${rc} ${out}"
grep -q '^WAITARGS=1 ' "$FAKE_LOG" && ! grep -q '^RUN' "$FAKE_LOG" || fail "--task 應 wait 單一 id 且不審查：$(cat "$FAKE_LOG")"
out="$(run "$T/work" mid --task "$T/nope.md")"; rc=$?
[ $rc -eq 2 ] || fail "--task 檔不存在應 exit 2：rc=${rc}"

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

rm "$T/.local/bin/dcq"; ln -s "$T/dev/orchestrator/bin/dcq" "$T/.local/bin/dcq"
printf 'order.easy=devin\norder.mid=devin\norder.hard=devin\norder.default=devin\n' > "$T/policy.conf"
: > "$FAKE_LOG"; out="$(run "$T/work" mid)"; rc=$?
[ $rc -eq 2 ] && echo "$out" | grep -q 'devin-exec' && ! echo "$out" | grep -q 'STUB sub=' && [ ! -s "$FAKE_LOG" ] || fail "缺 devin-exec 應 exit 2 且不呼叫 dcq：rc=${rc} ${out}"
: > "$FAKE_LOG"; out="$(run "$T/work" mid --ask q)"; rc=$?
[ $rc -eq 2 ] && echo "$out" | grep -q 'devin-exec' && ! echo "$out" | grep -q 'STUB sub=' && [ ! -s "$FAKE_LOG" ] || fail "--ask 缺 devin-exec 應 exit 2 且不呼叫 dcq：rc=${rc} ${out}"
: > "$FAKE_LOG"; out="$(run "$T/work" mid --task "$T/job.md")"; rc=$?
[ $rc -eq 2 ] && echo "$out" | grep -q 'devin-exec' && ! echo "$out" | grep -q 'STUB sub=' && [ ! -s "$FAKE_LOG" ] || fail "--task 缺 devin-exec 應 exit 2 且不呼叫 dcq：rc=${rc} ${out}"
printf '#!/bin/sh\n' > "$T/dev/orchestrator/bin/devin-exec"; chmod +x "$T/dev/orchestrator/bin/devin-exec"
out="$(run "$T/work" mid)"; rc=$?
[ $rc -eq 0 ] && echo "$out" | grep -q 'sub=contract MODELS=devin' || fail "有 devin-exec 應入列 devin：rc=${rc} ${out}"
chmod -x "$T/dev/orchestrator/bin/devin-exec"
: > "$FAKE_LOG"; out="$(run "$T/work" mid)"; rc=$?
[ $rc -eq 2 ] && echo "$out" | grep -q 'devin-exec' && [ ! -s "$FAKE_LOG" ] || fail "devin-exec 無執行位元應 exit 2：rc=${rc} ${out}"
rm -f "$T/dev/orchestrator/bin/devin-exec"
printf 'order.easy=od\norder.mid=od\norder.hard=od\norder.default=od\n' > "$T/policy.conf"
out="$(run "$T/work" mid)"; rc=$?
[ $rc -eq 0 ] && echo "$out" | grep -q 'MODELS=od' || fail "od 不該被 devin-exec 檢查誤擋：rc=${rc} ${out}"
echo "PASS ds-dispatch"
