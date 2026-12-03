#!/usr/bin/env bash
# 子代理改派入口：照 policy.conf 的 order.<難度> 決定 O 派法，統一走 dcq。
# 用法：ds-dispatch.sh <cwd> <easy|mid|hard> [--ask "問題"]
#   實作：需先寫好 task/SPEC.md、scope.txt、verify.sh → dcq contract
#   唯讀：--ask → dcq ask
#   任意工單（repo 外雜活、沒有 task/ 契約）：--task <工單.md 絕對路徑> → dcq add；不接審查
# 一步到底：入列 → 等完成 → 印結果。主 session 整條丟背景（run_in_background）即可，不必另外 dcq wait。
# 實作單 PASS 後自動接第一審（ds-run.sh --review，他牌模型；小 diff 自動 SKIP）。DS_REVIEW=0 關閉。--ask 不審。
# exit：0 完成；1 失敗；2 用法／契約錯；3 order=off 或沒有 runner；4 SKIPPED（驗收動工前就過，模型沒動工）；5 審查 REJECT／審查出錯。
set -u
here="$(cd "$(dirname "$(readlink -f "$0" 2>/dev/null || echo "$0")")" && pwd)"
cwd="${1:-}"; tier="${2:-mid}"; shift 2 2>/dev/null || true
[ -d "$cwd" ] || { echo "用法：ds-dispatch.sh <cwd> <easy|mid|hard> [--ask 問題 | --task 工單.md]" >&2; exit 2; }
ord="$("$here/ds-policy.sh" order "$tier")"
[ "$ord" = off ] && { echo "ds-claude: order.$tier=off，這個難度不外派，留主 session" >&2; exit 3; }
envpart="$("$here/ds-policy.sh" env "$tier")"
# dcq 的正本是 PATH 裡那份（本機 ~/.local/bin/dcq → dev/orchestrator）。
# 先寫死 orchestrator 會拿到公開 mirror 的舊版；2026-12-01 DCQ_MODELS=od 因此沒展開，被當成 opencode/od。
dcq="${DCQ_BIN:-}"
[ -x "$dcq" ] || dcq="$(command -v dcq 2>/dev/null || echo '')"
[ -x "$dcq" ] || dcq="$HOME/dev/orchestrator/bin/dcq"
[ -x "$dcq" ] || { echo "ds-claude: 找不到 dcq" >&2; exit 2; }
# realpath guard：沒設 DCQ_BIN 時，解析結果必須是唯一正本，拿到衍生副本（舊 mirror、worktree）直接拒跑
if [ -z "${DCQ_BIN:-}" ]; then
  # 必須連檔案本身的符號連結一起解開：~/.local/bin/dcq 是 symlink，只 pwd -P 目錄會永遠算成 ~/.local/bin/dcq 而誤拒
  real="$(readlink -f "$dcq" 2>/dev/null || true)"
  [ -n "$real" ] || real="$(cd "$(dirname "$dcq")" 2>/dev/null && pwd -P)/$(basename "$dcq")"
  canon="$(cd "$HOME/dev/orchestrator/bin" 2>/dev/null && pwd -P)/dcq"
  # 變數後接全形標點，bash 3.2 會吃進變數名（set -u 下 unbound variable），一律用 ${}
  [ "$real" = "$canon" ] || { echo "ds-claude: dcq 解析到非正本 ${real}，拒絕派工" >&2; exit 2; }
fi
dcqreal="$(readlink -f "$dcq" 2>/dev/null || true)"
[ -n "$dcqreal" ] || dcqreal="$(cd "$(dirname "$dcq")" 2>/dev/null && pwd -P)/$(basename "$dcq")"
dcqdir="$(dirname "$dcqreal")"
if [ "$ord" = devin ] && [ ! -x "$dcqdir/devin-exec" ]; then
  echo "ds-claude: order.${tier}=devin，但 ${dcqdir} 沒有可執行的 devin-exec（orchestrator 太舊？），不入列" >&2
  exit 2
fi
if [ "${1:-}" = "--task" ]; then
  [ -f "${2:-}" ] || { echo "--task 後面要接存在的工單檔（絕對路徑）" >&2; exit 2; }
  sub=add; set -- "$2" "$cwd" "$tier"
elif [ "${1:-}" = "--ask" ]; then
  [ -n "${2:-}" ] || { echo "--ask 後面要接問題" >&2; exit 2; }
  # 上一次 --ask 留下的 task/notes.md 會讓這張單的驗收（test -s task/notes.md）動工前就過，dcq 的 do-nothing 對照會中止派工。
  # 不直接刪（舊答案可能還沒讀），改名保留。
  if [ -s "$cwd/task/notes.md" ]; then
    old="$cwd/task/notes.$(date +%Y%m%d-%H%M%S).md"
    mv "$cwd/task/notes.md" "$old" && echo "ds-claude: 舊的 task/notes.md 已改名為 ${old}" >&2
  fi
  sub=ask; set -- "$cwd" "$2" "$tier"
else
  sub=contract; set -- "$cwd" "$tier"
fi
# 入列：id 是 stdout 最後一行（cmd_add 的其他訊息都走 stderr）；入列失敗或沒有 id 就不進 wait
out="$(env $envpart "$dcq" "$sub" "$@")"; rc=$?
[ "$rc" -eq 0 ] || { echo "ds-claude: 入列失敗 rc=${rc}" >&2; exit "$rc"; }
id="$(printf '%s\n' "$out" | tail -1)"
[ -n "$id" ] || { echo "ds-claude: dcq 沒回傳 id" >&2; exit 2; }
echo "ds-claude: 已入列 id=${id}，等待完成（背景跑即可，不必另外 dcq wait）" >&2
# 單一 id 一個參數（zsh 下 \$ids 不拆字會變成一個含空白的假 id）
"$dcq" wait "$id"; wrc=$?
st="$("$dcq" status "$id" 2>&1 | head -3)"
printf '%s\n' "$st"
# 動工前驗收就過：模型沒做事，不能算 PASS
if printf '%s' "$st" | grep -qi 'skipped'; then
  echo "ds-claude: 結果=SKIPPED（驗收動工前就過，模型沒動工），不算完成"; exit 4
fi
if [ "$wrc" -ne 0 ]; then
  echo "ds-claude: 結果=FAIL wait rc=${wrc} id=${id}（看 dcq status ${id} 與 ~/.dcq/logs）"; exit "$wrc"
fi
if [ "$sub" = ask ]; then
  echo "ds-claude: 結果=PASS id=${id}，答案在 ${cwd}/task/notes.md"; exit 0
fi
if [ "$sub" = add ]; then
  echo "ds-claude: 結果=PASS id=${id}（--task 不接審查）"; exit 0
fi
if [ "${DS_REVIEW:-1}" = 0 ]; then
  echo "ds-claude: 結果=PASS id=${id} review=關閉(DS_REVIEW=0)"; exit 0
fi
# 審查範圍收斂到這張單的 scope.txt：repo 裡其他未推送提交或殘留改動不是這張單的事，
# 之前混進來會讓審查以「與工單無關」退件（2026-12-02 同一個 repo 退了三次）。scope 外的改動 dcq 驗收階段已擋。
pathargs=()
if [ -s "$cwd/task/scope.txt" ]; then
  while IFS= read -r g || [ -n "$g" ]; do [ -n "$g" ] && pathargs+=(--path "$g"); done < "$cwd/task/scope.txt"   # || [ -n ] 接住沒有結尾換行的最後一行
fi
rl="$(bash "${DS_RUN_BIN:-$here/ds-run.sh}" "$cwd" --review ${pathargs[@]+"${pathargs[@]}"} 2>&1)"; rrc=$?
printf '%s\n' "$rl" | tail -3
if [ "$rrc" -ne 0 ]; then
  echo "ds-claude: 結果=REVIEW-FAIL id=${id} rc=${rrc}（實作已完成但審查未過，看上方 review 輸出）"; exit 5
fi
echo "ds-claude: 結果=PASS id=${id} review=$(printf '%s' "$rl" | tail -1)"
exit 0
