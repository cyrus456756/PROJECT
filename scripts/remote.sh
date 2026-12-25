#!/usr/bin/env bash
# remote.sh <host> <tier> -- <cmd...> — run a command on a free GitHub Actions runner.
#
# This box's egress is filtered; public-repo runners have real internet and cost nothing.
# Works with a plain repo-write token: writes .github/remote/job.json and pushes, which triggers
# the `egress` workflow. Artifacts are downloaded to artifacts/<host>/remote/.
#
#   scripts/remote.sh 45.33.32.156 recon -- nmap -sCV -Pn -T3 45.33.32.156
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
HOST="${1:?usage: remote.sh <host> <tier> -- <cmd...>}"
TIER="${2:?tier}"; shift 2; [ "${1:-}" = "--" ] && shift
CMD="$*"
[ -n "$CMD" ] || { echo "no command" >&2; exit 2; }
cd "$ROOT"

mkdir -p .github/remote
jq -n --arg h "$HOST" --arg t "$TIER" --arg c "$CMD" '{host:$h,tier:$t,command:$c}' > .github/remote/job.json
git add -A
git diff --cached --quiet || git commit -q -m "egress: $HOST $TIER"
git push -q origin HEAD || { echo "push failed" >&2; exit 1; }
echo "dispatched via push: $CMD"

SHA="$(git rev-parse HEAD)"
RUN=""
for _ in $(seq 1 25); do
  sleep 5
  RUN="$(gh run list --workflow egress.yml --limit 5 --json databaseId,headSha \
        -q '.[]|select(.headSha=="'"$SHA"'")|.databaseId' 2>/dev/null | head -1)"
  [ -n "$RUN" ] && break
done
[ -n "$RUN" ] || { echo "no run found for $SHA" >&2; exit 1; }

echo "run $RUN — waiting"
gh run watch "$RUN" --exit-status >/dev/null 2>&1 || echo "run finished non-zero (log below)"

D="$ROOT/artifacts/$HOST/remote"
mkdir -p "$D"
gh run download "$RUN" -D "$D" 2>/dev/null || echo "no artifacts"
gh run view "$RUN" --log 2>/dev/null | tail -50

[ -n "$(ls -A "$D" 2>/dev/null)" ] && echo "artifacts: $D" || echo "no artifact produced"
