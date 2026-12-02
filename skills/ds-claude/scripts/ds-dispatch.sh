#!/usr/bin/env bash
# 子代理改派入口：照 policy.conf 的 order.<難度> 決定 O 派法，統一走 dcq。
# 用法：ds-dispatch.sh <cwd> <easy|mid|hard> [--ask "問題"]
#   實作：需先寫好 task/SPEC.md、scope.txt、verify.sh → dcq contract
#   唯讀：--ask → dcq ask
set -u
here="$(cd "$(dirname "$(readlink -f "$0" 2>/dev/null || echo "$0")")" && pwd)"
cwd="${1:-}"; tier="${2:-mid}"; shift 2 2>/dev/null || true
[ -d "$cwd" ] || { echo "用法：ds-dispatch.sh <cwd> <easy|mid|hard> [--ask 問題]" >&2; exit 2; }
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
if [ "${1:-}" = "--ask" ]; then
  [ -n "${2:-}" ] || { echo "--ask 後面要接問題" >&2; exit 2; }
  # 上一次 --ask 留下的 task/notes.md 會讓這張單的驗收（test -s task/notes.md）動工前就過，dcq 的 do-nothing 對照會中止派工。
  # 不直接刪（舊答案可能還沒讀），改名保留。
  if [ -s "$cwd/task/notes.md" ]; then
    old="$cwd/task/notes.$(date +%Y%m%d-%H%M%S).md"
    mv "$cwd/task/notes.md" "$old" && echo "ds-claude: 舊的 task/notes.md 已改名為 ${old}" >&2
  fi
  env $envpart "$dcq" ask "$cwd" "$2" "$tier"
else
  env $envpart "$dcq" contract "$cwd" "$tier"
fi
