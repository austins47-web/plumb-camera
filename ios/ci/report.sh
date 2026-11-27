#!/bin/bash
# Writes this run's status, logs and simulator screenshots to the "ci" branch, so they can be read
# with a plain git fetch.
set -u
STAGE="${1:-final}"
REMOTE="https://x-access-token:${GH_TOKEN}@github.com/${GITHUB_REPOSITORY}.git"
OUT=$(mktemp -d "$RUNNER_TEMP/ci.XXXXXX")
if ! git clone --quiet --depth 1 --branch ci "$REMOTE" "$OUT" 2>/dev/null; then
  git init --quiet "$OUT"
  git -C "$OUT" checkout --quiet -b ci
  git -C "$OUT" remote add origin "$REMOTE"
fi
cd "$OUT" || exit 0
if [ "$STAGE" = "compile" ]; then git rm --quiet --ignore-unmatch -- '*.png' 'tail*.txt' 'tests.txt' 'shots.txt' >/dev/null 2>&1; fi
{
  echo "run: ${GITHUB_RUN_NUMBER}"
  echo "branch: ${GITHUB_REF_NAME}"
  echo "commit: ${GITHUB_SHA}"
  echo "stage: ${STAGE}"
  echo "status: ${JOB_STATUS:-unknown}"
  echo "when: $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  cat "$RUNNER_TEMP/xcode.txt" 2>/dev/null
} > status.txt
for f in tests shots; do
  if [ -f "$RUNNER_TEMP/$f.log" ]; then tail -c 20000 "$RUNNER_TEMP/$f.log" > "$f.txt"; fi
done
: > errors.txt
for f in build device; do
  if [ -f "$RUNNER_TEMP/$f.log" ]; then
    {
      echo "== $f"
      grep -E "error:|warning: |BUILD (SUCCEEDED|FAILED)|^\*\* " "$RUNNER_TEMP/$f.log" | sort -u | tail -150
    } >> errors.txt
    tail -c 30000 "$RUNNER_TEMP/$f.log" > "tail-$f.txt"
  fi
done
if ls "$RUNNER_TEMP"/shots/*.png >/dev/null 2>&1; then cp "$RUNNER_TEMP"/shots/*.png .; fi
git config user.name "plumb-ci"
git config user.email "plumb-ci@users.noreply.github.com"
git add -A
git commit --quiet -m "run ${GITHUB_RUN_NUMBER} (${GITHUB_REF_NAME}) ${STAGE}: ${JOB_STATUS:-unknown}" || exit 0
git push --quiet origin ci || true
