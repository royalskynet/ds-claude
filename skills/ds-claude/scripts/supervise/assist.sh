#!/usr/bin/env bash
# assist.sh <worktree>  輔助輪：零 Claude token 輪詢 wave 的 Devin 工單，卡住就派「診斷員 Devin」（同為免費 swe-2）給逐步提示。
# 階梯：L0 正常 → L1 停滯 STALL_S 秒：診斷員 Devin 寫逐步提示→附到 SPEC→取消工單→重啟 wave
#       L2 附提示後仍停滯：寫 HELP.md（證據包）並 exit 3，由主 session 呼叫 advisor。診斷員只用 Devin，不用 codex／Claude。
# 借鏡：loopbuster（重複失敗輸出、狀態振盪）、deer-flow#5267（warn 先記錄、escalate 才動作；診斷員隔離）
# env: WARN_S(120) STALL_S(420) POLL(30) MAX_HINT(1) FREE_SLOTS(2，Devin Free mode 同時 session 上限：Pro 2、Max 4)
set -u
wt=$1; n=$(basename "$wt"); P="$(cd "$(dirname "$0")" && pwd)"; STATE="${SUPERVISE_STATE:-${TMPDIR:-/tmp}/ds-supervise}"; S="$STATE/assist/$n"; mkdir -p "$S" "$STATE/watch"
WARN_S=${WARN_S:-120}; STALL_S=${STALL_S:-420}; POLL=${POLL:-30}; MAX_HINT=${MAX_HINT:-1}; FREE_SLOTS=${FREE_SLOTS:-2}
DEVIN_EXEC=${DEVIN_EXEC:-$(command -v devin-exec 2>/dev/null || true)}; [ -n "$DEVIN_EXEC" ] && [ -x "$DEVIN_EXEC" ] || { echo "需要 devin-exec，請設定 DEVIN_EXEC" >&2; exit 2; }
log(){ printf '%s %s\n' "$(date +%H:%M:%S)" "$*" | tee -a "$S/assist.log"; }
fp(){ ( cd "$wt" && { git diff HEAD --stat; git ls-files -o --exclude-standard | grep -v -E '^(task/|node_modules/)' | xargs -I{} cksum "{}" 2>/dev/null; git diff HEAD | cksum; } | cksum ); }
walive(){ pgrep -f "wave.sh $wt" >/dev/null 2>&1; }
jobid(){ grep -o 'id=[0-9A-Za-z_-]*' "$wt/task/dispatch.out" 2>/dev/null | tail -1 | cut -d= -f2; }
running_devin(){ command -v dcq >/dev/null 2>&1 || { printf ''; return 0; }; dcq status 2>/dev/null | awk '/^running/ {print $2; exit}'; }
dcq_cancel(){ [ -n "${1:-}" ] && command -v dcq >/dev/null 2>&1 && dcq cancel "$1" >/dev/null 2>&1; return 0; }
failsig(){ grep -E 'verify:|REJECT|ESCALATE|rc=' "$wt/task/wave.log" 2>/dev/null | sed -E 's/^[0-9:]+ //' | tail -1 | cksum; }
hints=0; last=$(fp); t_last=$(date +%s); seen=" $last "; fsig=$(failsig); frep=0; warned=0
log "assist 開始 $wt STALL_S=$STALL_S"
while walive; do
  sleep "$POLL"
  cur=$(fp); now=$(date +%s)
  # ExactRepeat：同一則失敗訊息連續出現（loopbuster）。fsig 變動才計一次
  nf=$(failsig)
  if [ "$nf" != "$fsig" ]; then fsig=$nf; frep=0; elif [ "$(wc -l < "$wt/task/wave.log" 2>/dev/null)" != "${wl:-}" ]; then frep=$((frep+1)); fi
  wl=$(wc -l < "$wt/task/wave.log" 2>/dev/null)
  if [ "$cur" != "$last" ]; then
    # CycleDetection：指紋回到先前出現過的值＝來回改同一處
    case "$seen" in *" $cur "*) log "振盪：工作區回到先前狀態，視同停滯"; t_last=$((now - STALL_S)); last=$cur; warned=0 ;; *) seen="$seen$cur "; last=$cur; t_last=$now; warned=0; continue ;; esac
  fi
  idle=$((now - t_last))
  [ "$frep" -ge 2 ] && { log "同一失敗訊息重複 $frep 次，視同停滯"; idle=$STALL_S; }
  [ "$idle" -ge "$WARN_S" ] && [ "$warned" = 0 ] && { log "WARN 閒置 ${idle}s（僅記錄）"; warned=1; }
  [ "$idle" -ge "$STALL_S" ] || continue
  id=$(jobid)
  if [ "$hints" -ge "$MAX_HINT" ]; then
    { echo "# 輔助輪呼救（${n}）"; echo "停滯 ${idle}s，已給過 $hints 次診斷提示仍無檔案變化。"; echo; echo "## 最近提示"; cat "$S/hint.$hints.md" 2>/dev/null; echo; echo "## 目前 verify 輸出（尾 20 行）"; ( cd "$wt" && VERIFY_STATIC=1 bash task/verify.sh 2>&1 | tail -20 ); echo; echo "## wave.log 尾 8 行"; tail -8 "$wt/task/wave.log"; } > "$S/HELP.md"
    log "L2 呼救主模型／顧問：$S/HELP.md"; echo "$S/HELP.md" >> "$STATE/watch/HUMAN.txt"; dcq_cancel "$id"; exit 3
  fi
  if [ "$(running_devin)" -ge "$FREE_SLOTS" ] 2>/dev/null; then log "Devin 席位已滿，延後診斷"; continue; fi
  hints=$((hints+1)); h="$S/hint.$hints.md"; t="$S/diag.$hints.md"; v="$S/verify.$hints.out"
  ( cd "$wt" && VERIFY_STATIC=1 bash task/verify.sh >"$v" 2>&1; git status --short | grep -v '^??' > "$S/status.$hints.txt" )
  before=$(fp); X="$S/ctx.$hints"; rm -rf "$X"; mkdir -p "$X"; cp "$wt/task/SPEC.md" "$wt/task/verify.sh" "$wt/task/wave.log" "$X/" 2>/dev/null; cp "$v" "$S/status.$hints.txt" "$X/" 2>/dev/null
  cat > "$t" <<EOT
# 診斷員：只讀。你的工作目錄是副本 ${X}，源碼在 ${wt}（只准讀，不得修改）
另一隻 Devin 在 $wt 做工單，已經 ${idle} 秒沒有任何檔案變化。你是診斷員，請：
1. 讀 $wt/task/SPEC.md、$wt/task/verify.sh、${v}（目前驗收輸出）、$S/status.$hints.txt、$wt/task/wave.log。
2. 判斷它最可能卡在哪一步、為什麼（SPEC 哪句不具體、驗收缺項沒說清楚、環境限制）。
3. 把給實作者的下一步寫到 ${h}：不超過 6 步，每步寫「檔案、舊文字、新文字、做完跑的檢查指令」，口吻直接可照做，不寫分析。
## 禁止
不得修改 $wt 內任何檔案，只准寫 ${h}。不得 commit、push。
## 驗收
test -s $h
EOT
  log "L1 停滯 ${idle}s → 派診斷員 Devin（第 $hints 次）"
  ( cd "$X" && DEVIN_TIMEOUT_S=300 "$DEVIN_EXEC" "照工單診斷" -f "$t" -m devin/swe-2-1-high >"$S/diag.$hints.out" 2>&1 )
  if [ "$(fp)" != "$before" ]; then log "診斷員改動了工作區，視為違規，改呼救"; hints=$MAX_HINT; echo "診斷員違規改檔" > "$h"; continue; fi
  [ -s "$h" ] || { log "診斷員沒有產出提示，改呼救"; hints=$MAX_HINT; echo "(診斷員無產出)" > "$h"; continue; }
  { printf '\n## 輔助輪提示 %s（診斷員 Devin 產生，逐步照做）\n' "$hints"; cat "$h"; } >> "$wt/task/SPEC.md"
  dcq_cancel "$id"
  pkill -f "wave.sh $wt" 2>/dev/null; sleep 3
  ( cd /tmp && nohup env DCQ_JOB_MAX="${DCQ_JOB_MAX:-600}" ROUNDS="${ROUNDS:-2}" "$P/wave.sh" "$wt" >"$S/wave.out" 2>&1 & )
  log "提示已附到 SPEC，工單取消並重啟 wave"
  last=$(fp); t_last=$(date +%s)
done
log "wave 已結束，assist 退出"
