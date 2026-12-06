#!/usr/bin/env bash
# Offline checks for the supervise scripts. No real Devin or dcq job is started.
set -u
D="$(cd "$(dirname "$0")" && pwd)"
T=$(mktemp -d "${TMPDIR:-/tmp}/ds-supervise-test.XXXXXX")
T=$(cd "$T" && pwd)
apid=""; wavepid=""; AWT=""
cleanup() {
  [ -n "$apid" ] && kill "$apid" 2>/dev/null
  [ -n "$wavepid" ] && kill "$wavepid" 2>/dev/null
  [ -n "$AWT" ] && pkill -f "wave.sh $AWT" 2>/dev/null
  rm -rf "$T"
}
trap cleanup EXIT
fail() { echo "supervise-test: $*" >&2; exit 1; }

# watch-guard.sh: four cases in a temporary git repo.
GWT="$T/guard-repo"
mkdir -p "$GWT/task"
git init -q "$GWT" || fail "git init failed"
cat > "$GWT/task/verify.sh" <<'EOF'
#!/usr/bin/env bash
true
EOF
git -C "$GWT" add task/verify.sh
git -C "$GWT" -c user.name=test -c user.email=test@example.invalid commit -q -m init || fail "git commit failed"
pre="$T/verify.pre"
cp "$GWT/task/verify.sh" "$pre"

bash "$D/watch-guard.sh" "$GWT" "$pre" >/dev/null 2>&1 && fail "guard accepted unchanged verify.sh"

printf '\n# added but still passing\ntrue\n' >> "$GWT/task/verify.sh"
bash "$D/watch-guard.sh" "$GWT" "$pre" >/dev/null 2>&1 && fail "guard accepted an added assertion that still passes"

cp "$pre" "$GWT/task/verify.sh"
grep -v '^true$' "$pre" > "$GWT/task/verify.sh"
bash "$D/watch-guard.sh" "$GWT" "$pre" >/dev/null 2>&1 && fail "guard accepted a deleted verify.sh line"

cp "$pre" "$GWT/task/verify.sh"
cat >> "$GWT/task/verify.sh" <<'EOF'
echo "missing acceptance" >&2
exit 1
EOF
bash "$D/watch-guard.sh" "$GWT" "$pre" >/dev/null 2>&1 || fail "guard rejected a new failing assertion"

# assist.sh: fake wave process, fake dcq, and fake devin-exec.
AWT="$T/assist-repo"
n=$(basename "$AWT")
STATE="$T/state"
mkdir -p "$AWT/task" "$STATE" "$T/bin"
git init -q "$AWT" || fail "git init failed"
cat > "$AWT/task/SPEC.md" <<'EOF'
# fake spec
EOF
cat > "$AWT/task/verify.sh" <<'EOF'
#!/usr/bin/env bash
echo "verify: still missing implementation" >&2
exit 1
EOF
cat > "$AWT/task/wave.log" <<'EOF'
00:00:00 round 1/2 開始
EOF
: > "$AWT/task/dispatch.out"
git -C "$AWT" add task/SPEC.md task/verify.sh task/wave.log task/dispatch.out
git -C "$AWT" -c user.name=test -c user.email=test@example.invalid commit -q -m init || fail "git commit failed"

cat > "$T/bin/dcq" <<'EOF'
#!/usr/bin/env bash
case "${1:-}" in
  status) echo "running 0" ;;
  cancel) exit 0 ;;
esac
exit 0
EOF
chmod +x "$T/bin/dcq"

cat > "$T/devin-exec" <<EOF
#!/usr/bin/env bash
pwd > "$T/diag.pwd"
printf '%s\n' '1. edit the missing file, then run bash task/verify.sh' > "$STATE/assist/$n/hint.1.md"
EOF
chmod +x "$T/devin-exec"

ADIR="$T/supervise-copy"
mkdir -p "$ADIR"
cp "$D/assist.sh" "$ADIR/assist.sh"
cat > "$ADIR/wave.sh" <<'EOF'
#!/usr/bin/env bash
while :; do sleep 60; done
EOF
chmod +x "$ADIR/wave.sh"

bash -c 'exec -a "wave.sh $0" sleep 30' "$AWT" &
wavepid=$!
env PATH="$T/bin:$PATH" SUPERVISE_STATE="$STATE" DEVIN_EXEC="$T/devin-exec" WARN_S=2 STALL_S=6 POLL=1 MAX_HINT=1 bash "$ADIR/assist.sh" "$AWT" >"$T/assist.out" 2>&1 &
apid=$!

ok=0
for _ in $(seq 1 15); do
  if [ -s "$T/diag.pwd" ] && grep -q 'L1 停滯' "$STATE/assist/$n/assist.log" 2>/dev/null; then
    ok=1
    break
  fi
  sleep 1
done
kill "$apid" 2>/dev/null
wait "$apid" 2>/dev/null
kill "$wavepid" 2>/dev/null
pkill -f "wave.sh $AWT" 2>/dev/null
apid=""; wavepid=""

[ "$ok" = 1 ] || { cat "$T/assist.out" >&2; fail "assist.sh did not reach L1 stagnation diagnosis"; }
grep -q 'L1 停滯' "$STATE/assist/$n/assist.log" || fail "assist log lacks L1 停滯"
got=$(cat "$T/diag.pwd")
[ "$got" = "$STATE/assist/$n/ctx.1" ] || fail "diagnostician ran in $got, not the ctx.1 copy"
[ "$got" != "$AWT" ] || fail "diagnostician ran in the worktree"

echo PASS
exit 0
