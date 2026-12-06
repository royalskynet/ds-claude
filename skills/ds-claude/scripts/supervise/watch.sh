#!/usr/bin/env bash
# watch.sh <worktree>...  零 token 監看 wave；發現卡關時派 Devin 當修復工，守衛不過或超過次數才結束並通知主 session。
# env: INTERVAL(45) IDLE_MIN(35) MAX_FIX(2) MAX_RESTART(1)
set -u
P="$(cd "$(dirname "$0")" && pwd)"; W="$P/wave.sh"; STATE="${SUPERVISE_STATE:-${TMPDIR:-/tmp}/ds-supervise}"; S="$STATE/watch"; mkdir -p "$S"
INTERVAL=${INTERVAL:-45}; IDLE_MIN=${IDLE_MIN:-35}; MAX_FIX=${MAX_FIX:-2}; MAX_RESTART=${MAX_RESTART:-1}
log(){ printf '%s %s\n' "$(date +%H:%M:%S)" "$*" | tee -a "$S/watch.log"; }
human(){ log "HUMAN $1: $2"; echo "$1: $2" >> "$S/HUMAN.txt"; echo 1 > "$S/$(basename "$1").halt"; }
cnt(){ cat "$S/$(basename "$1").$2" 2>/dev/null || echo 0; }
bump(){ echo $(( $(cnt "$1" "$2") + 1 )) > "$S/$(basename "$1").$2"; }
launch(){ ( cd /tmp && nohup env DCQ_JOB_MAX="${DCQ_JOB_MAX:-900}" ROUNDS="${ROUNDS:-2}" "$W" "$1" >"$S/$(basename "$1").wave.out" 2>&1 & ); }
alive(){ pgrep -f "wave.sh $1" >/dev/null 2>&1; }
fix(){ # $1=worktree  派 Devin 補 verify/SPEC，守衛：只准新增行、新增後 verify 必須失敗
  wt=$1; n=$(basename "$wt"); reason=$(cat "$wt/task/ESCALATE" 2>/dev/null | head -c 600)
  cp "$wt/task/verify.sh" "$S/$n.verify.pre"
  t="$S/$n.fix.md"
  cat > "$t" <<EOT
# 修復工：補強驗收（只動 task/verify.sh 與 task/SPEC.md）
工作目錄 $wt。監督腳本偵測到下列卡關：
$reason

先讀 task/review.md（若存在）、task/verify.sh、task/SPEC.md、task/wave.log 尾端。做法：
1. 若是第一審退回：為退回的每一項在 task/verify.sh 末端（\`set -eu\` 之前的靜態區或檔尾均可）新增一條會失敗的斷言，失敗時印出一句說明缺什麼。
2. 若是 verify 沒有判別力或靜默失敗：新增能在目前狀態失敗的斷言，並讓所有既有 grep -q 缺項時印訊息。
3. 把退回理由與明確做法追加到 task/SPEC.md 結尾（新標題「## 監督補充」），寫成實作者看得懂的條款。
## 禁止
- 不得刪除或改弱 task/verify.sh 既有任何一行（只准新增）。不得改 task/ 以外任何檔案。不得 commit、push。不得修實作本身。
## 驗收
bash $P/watch-guard.sh $wt $S/$n.verify.pre
EOT
  ( cd "$wt" && "$DEVIN_EXEC" "照工單補強驗收" -f "$t" -m devin/swe-2-1-high >"$S/$n.fix.out" 2>&1 ) 
  if bash "$P/watch-guard.sh" "$wt" "$S/$n.verify.pre" >"$S/$n.guard.out" 2>&1; then
    rm -f "$wt/task/ESCALATE"; bump "$wt" fix; launch "$wt"; log "$n 修復工通過守衛，已重派 wave"
  else
    cp "$S/$n.verify.pre" "$wt/task/verify.sh"; human "$wt" "修復工未通過守衛：$(tail -2 "$S/$n.guard.out" | tr '\n' ' ')"
  fi
}
DEVIN_EXEC=${DEVIN_EXEC:-$(command -v devin-exec 2>/dev/null || true)}; [ -n "$DEVIN_EXEC" ] && [ -x "$DEVIN_EXEC" ] || { echo "需要 devin-exec，請設定 DEVIN_EXEC" >&2; exit 2; }
log "watch 開始：$*"
while :; do
  open=0
  for wt in "$@"; do
    n=$(basename "$wt"); [ -f "$S/$n.halt" ] && continue
    lf="$wt/task/wave.log"; last=$(tail -n1 "$lf" 2>/dev/null)
    case "$last" in *DONE*) [ -f "$S/$n.done" ] || { echo 1 >"$S/$n.done"; log "$n DONE"; }; continue;; esac
    open=1
    if [ -f "$wt/task/ESCALATE" ]; then
      if [ "$(cnt "$wt" fix)" -ge "$MAX_FIX" ]; then human "$wt" "已自動修復 $MAX_FIX 次仍卡關：$(head -c 200 "$wt/task/ESCALATE")"; else log "$n ESCALATE → 派修復工"; fix "$wt"; fi
      continue
    fi
    if ! alive "$wt"; then
      if [ "$(cnt "$wt" restart)" -ge "$MAX_RESTART" ]; then human "$wt" "wave 已停且無 DONE／ESCALATE：$last"; else bump "$wt" restart; log "$n wave 已停，重啟"; launch "$wt"; fi
      continue
    fi
    age=$(( ( $(date +%s) - $(stat -f %m "$lf" 2>/dev/null || date +%s) ) / 60 ))
    [ "$age" -ge "$IDLE_MIN" ] && human "$wt" "wave.log ${age} 分鐘沒動：$last"
    ( cd "$wt" && git fetch -q origin 2>/dev/null; up=$(git rev-parse -q --verify '@{u}' 2>/dev/null) && [ "$(git rev-list --count HEAD..@{u} 2>/dev/null)" -gt 0 ] ) && human "$wt" "分支落後 origin（有人推了新提交）"
  done
  [ -f "$S/HUMAN.txt" ] && { log "有待人工事項，結束監看"; exit 3; }
  [ "$open" = 0 ] && { log "全部完成"; exit 0; }
  sleep "$INTERVAL"
done
