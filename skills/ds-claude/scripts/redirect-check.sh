#!/usr/bin/env bash
# 檢查 redirect 設定本身是否健全（斷言全由設定檔推導，不手列清單）。
# 用法：redirect-check.sh [設定檔]   預設 ~/.config/ds-claude/redirect.json
#   1) 是合法 JSON
#   2) 每條 rules.<key>.cmd 指到的 .sh 存在且可執行（{skill} 換成本 skill 目錄）
#   3) 每個 rules key 餵一筆 hook 輸入，都回 deny 且理由含該條 cmd
#   4) rules 的 key 不得多於同目錄的 redirect.default.json；刻意保留的列進設定檔的 extra_rules 陣列
# exit 0 全過；1 有失敗（逐條印出）。
set -u
here="$(cd "$(dirname "$(readlink -f "$0" 2>/dev/null || echo "$0")")" && pwd)"
skill="$(dirname "$here")"
cfg="${1:-$HOME/.config/ds-claude/redirect.json}"
fails=0
bad() { echo "FAIL: $*"; fails=$((fails+1)); }
command -v jq >/dev/null 2>&1 || { echo "FAIL: 沒有 jq"; exit 1; }
[ -f "$cfg" ] || { echo "FAIL: 找不到設定檔 ${cfg}"; exit 1; }
jq -e . "$cfg" >/dev/null 2>&1 || { echo "FAIL: ${cfg} 不是合法 JSON"; exit 1; }

T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
printf 'agent.cc=on\n' > "$T/policy.conf"   # 避免本機 agent.cc=off 讓 hook 放行而誤判

for key in $(jq -r '.rules | keys[]' "$cfg"); do
  cmd="$(jq -r --arg k "$key" '.rules[$k].cmd' "$cfg" | sed "s#{skill}#${skill}#g")"
  for tok in $cmd; do
    case "$tok" in *.sh) [ -x "$tok" ] || bad "rules.${key}.cmd 的腳本不存在或不可執行：${tok}" ;; esac
  done
  if [ "$key" = default ]; then in='{"tool_input":{"prompt":"x"}}'
  else in="{\"tool_input\":{\"model\":\"${key}\",\"prompt\":\"x\"}}"; fi
  out="$(printf '%s' "$in" | HOME="$T" DS_POLICY="$T/policy.conf" DS_REDIRECT_CONFIG="$cfg" bash "$here/subagent-redirect.sh" 2>&1)"
  [ "$(printf '%s' "$out" | jq -r '.hookSpecificOutput.permissionDecision' 2>/dev/null)" = deny ] || bad "rules.${key} 沒回 deny：${out}"
  printf '%s' "$out" | grep -qF -- "$cmd" || bad "rules.${key} 的 deny 理由不含 cmd：${cmd}"
done
# 4) 覆寫檔多出預設範本沒有的 rules key：可能是上游已放行該模型、本機沒跟上。刻意保留就列進 extra_rules。
def="$here/redirect.default.json"
if [ -f "$def" ] && ! [ "$cfg" -ef "$def" ]; then
  for key in $(jq -r --slurpfile d "$def" '((.rules | keys) - ($d[0].rules | keys) - (.extra_rules // []))[]' "$cfg"); do
    bad "rules.${key} 不在預設範本 redirect.default.json（上游可能已放行這個模型）；刻意保留就加進 extra_rules"
  done
fi
[ "$fails" -eq 0 ] && echo "PASS redirect-check（${cfg}）" || exit 1
