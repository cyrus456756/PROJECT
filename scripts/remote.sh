#!/usr/bin/env bash
# remote.sh <host> <tier> -- <cmd...> — run a command on a free GitHub Actions runner.
#
# This box's egress is filtered; Actions runners have full internet and are free on public repos.
# Artifacts come back as a workflow artifact and are unpacked into artifacts/<host>/remote/.
#
#   scripts/remote.sh 45.33.32.156 recon -- nmap -sCV -Pn -T3 45.33.32.156
#
# Needs: gh auth (already), an `egress` workflow, and scope.yaml in the repo.
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
HOST="${1:?usage: remote.sh <host> <tier> -- <cmd...>}"
TIER="${2:?tier}"; shift 2; [ "${1:-}" = "--" ] && shift
CMD="$*"
[ -n "$CMD" ] || { echo "no command" >&2; exit 2; }

cd "$ROOT"
git add -A >/dev/null 2>&1
git diff --cached --quiet || { echo "commit first: git commit -am ..." >&2; exit 1; }
git push -q origin HEAD || { echo "push failed" >&2; exit 1; }

echo "dispatching: $CMD"
gh workflow run egress.yml -f host="$HOST" -f tier="$TIER" -f command="$CMD" || exit 1

RUN=""
for _ in $(seq 1 20); do
  sleep 6
  RUN="$(gh run list --workflow egress.yml --limit 1 --json databaseId,status,headSha \
        -q '.[]|select(.headSha=="'"$(git rev-parse HEAD)"'")|.databaseId' 2>/dev/null | head -1)"
  [ -n "$RUN" ] && break
done
[ -n "$RUN" ] || { echo "could not find run" >&2; exit 1; }

echo "run $RUN — waiting"
gh run watch "$RUN" --exit-status >/dev/null 2>&1 || echo "run ended non-zero (see log)"

D="$ROOT/artifacts/$HOST/remote"
mkdir -p "$D"
gh run download "$RUN" -D "$D" 2>/dev/null || echo "no artifacts"
gh run view "$RUN" --log 2>/dev/null | tail -60

[ -n "$(ls -A "$D" 2>/dev/null)" ] && echo "artifacts: $D" || echo "no artifact produced"
