#!/usr/bin/env bash
# watch-guard.sh <worktree> <verify.pre>：修復工只准新增行；新增後 verify 必須失敗（有判別力）；只准動 task/ 內檔案
wt=$1; pre=$2
removed=$(diff "$pre" "$wt/task/verify.sh" | grep -c '^<')
[ "$removed" -eq 0 ] || { echo "GUARD: verify.sh 有 $removed 行被刪改"; exit 1; }
cmp -s "$pre" "$wt/task/verify.sh" && { echo "GUARD: verify.sh 沒有新增任何斷言"; exit 1; }
bash -n "$wt/task/verify.sh" || { echo "GUARD: verify.sh 語法錯誤"; exit 1; }
( cd "$wt" && VERIFY_STATIC=1 bash task/verify.sh >/tmp/guard-verify.$$ 2>&1 ) && { echo "GUARD: 補強後 verify 仍通過，沒有判別力"; rm -f /tmp/guard-verify.$$; exit 1; }
rm -f /tmp/guard-verify.$$; echo "GUARD ok"
