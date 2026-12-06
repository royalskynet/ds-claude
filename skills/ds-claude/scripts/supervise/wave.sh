#!/usr/bin/env bash
# wave.sh <worktree>：單張工單全自動迴圈。結束時只會是 DONE 或 ESCALATE（寫 task/ESCALATE）。
set -u
wt="$1"; ROUNDS="${ROUNDS:-3}"; SC="$(cd "$(dirname "$0")/.." && pwd)"
cd "$wt" || exit 9
L=task/wave.log; : > "$L"; rm -f task/ESCALATE
say() { printf '%s %s\n' "$(date +%H:%M:%S)" "$*" | tee -a "$L"; }
esc() { printf '%s\n' "$*" > task/ESCALATE; say "ESCALATE: $*"; exit 2; }
sig() { { git status --porcelain=v1; git diff HEAD; git ls-files -o --exclude-standard | grep -v '^task/' | xargs -I{} sh -c 'cat "{}"' 2>/dev/null; } | shasum | cut -c1-12; }
n=$(git log --oneline HEAD --not --remotes | wc -l | tr -d ' ')
[ "$n" -eq 0 ] || esc "base 有 $n 個未 push 提交，審查 diff 會被撐大；先 push 底座分支"
prev_sig=""; prev_reason=""
for r in $(seq 1 "$ROUNDS"); do
  say "round $r/$ROUNDS 開始"
  if [ "$r" -eq 1 ]; then
    gtimeout 900 bash task/verify.sh >/dev/null 2>&1 && esc "verify 在 base 就通過，沒有判別力（會被 SKIPPED）"
    say "base verify 失敗（符合預期）"
  fi
  DCQ_JOB_MAX="${DCQ_JOB_MAX:-1500}" "$SC/ds-dispatch.sh" "$wt" hard > task/dispatch.out 2>&1
  say "dispatch 結束：$(grep -E 'PASS|FAIL' task/dispatch.out | tail -1 | cut -c1-120)"
  s=$(sig)
  if [ "$s" = "$prev_sig" ]; then
    if grep -q SKIPPED task/dispatch.out; then esc "第 $r 輪 SKIPPED：verify 在動工前就通過，審查退回項沒有對應的失敗檢查；先在 verify 加一條針對退回項的斷言再重跑（見 task/review.md）"; fi
    esc "第 $r 輪產出與上一輪完全相同，Devin 無進展（空轉）"
  fi
  prev_sig="$s"
  if ! gtimeout 900 bash task/verify.sh > task/verify.out 2>&1; then
    say "verify 失敗：$(tail -2 task/verify.out | tr '\n' ' ' | cut -c1-160)"
    { printf '\n## 第 %s 輪 verify 失敗（自動附加）\n' "$r"; tail -8 task/verify.out; } >> task/SPEC.md
    continue
  fi
  say "verify 通過"
  if ! grep -q 'APPROVE' task/dispatch.out; then
    gtimeout 900 "$SC/ds-run.sh" "$wt" --review > task/review.out 2>&1
    grep -q 'PASS review: APPROVE\|PASS review: SKIP' task/review.out || {
      reason=$(grep '^REASON:' task/review.md | tail -1)
      say "第一審 REJECT：$reason"
      { printf '\n## 第 %s 輪第一審退回（自動附加，逐項照辦；若與 AGENTS.md 衝突以 AGENTS.md 為準）\n' "$r"; grep -vE '^(VERDICT|REASON)' task/review.md | tail -12; } >> task/SPEC.md
      esc "第一審 REJECT，需先補針對退回項的 verify 斷言才能重派（否則下一輪必 SKIPPED）：$reason"
    }
  fi
  say "第一審 APPROVE"
  git add $(cat task/scope.txt) && git commit -q -m "feat: $(basename "$wt") (wave.sh)

Co-Authored-By: Claude Sonnet 5.5 <noreply@anthropic.com>" || esc "commit 失敗"
  say "DONE $(git log --oneline -1)"; exit 0
done
esc "$ROUNDS 輪用完仍未通過"
