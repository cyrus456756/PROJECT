#!/usr/bin/env bash
# newfinding.sh <host> <class> — create an evidence dir and the contract files.
# The agent fills them; verify.py refuses an incomplete dir.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
HOST="${1:?host}"; CLASS="${2:?class}"
DIR="$ROOT/artifacts/$HOST"
mkdir -p "$DIR"
ID="$(printf 'f-%04d' $(( $(ls -1d "$DIR"/f-* 2>/dev/null | wc -l) + 1 )))"
A="$DIR/$ID"
mkdir -p "$A"

cat > "$A/README.md" <<EOF
finding: $ID
host:    $HOST
class:   $CLASS
state:   open        # open | verified | killed
EOF

cat > "$A/cmd.txt" <<'EOF'
== cmd: <exact command, no abbreviation>
== rc=0
EOF

: > "$A/out.txt"
: > "$A/negative.txt"
cat > "$A/repro.txt" <<'EOF'
# Steps a stranger can run with the same creds. Numbered. One command per step.
# 1.
EOF

echo "$A"
{
  echo "fill cmd.txt/out.txt, then: scripts/verify.py --host $HOST --finding $ID --class $CLASS ..."
  echo "hash: (cd $A && sha256sum out.txt > out.sha256)"
} >&2
