#!/usr/bin/env bash

# SUR CI diagnostics: capture output, re-emit redacted tail as annotation on failure (logs 403 unauthenticated)
if [ -z "${SUR_CI_WRAPPED:-}" ]; then
  export SUR_CI_WRAPPED=1; LOG=$(mktemp); set +e; bash "$0" "$@" >"$LOG" 2>&1; rc=$?; cat "$LOG"
  if [ $rc -ne 0 ]; then K=error; else K=notice; fi
  python3 sur/tools/ci-annotate.py "$LOG" $K 2>/dev/null || python sur/tools/ci-annotate.py "$LOG" $K 2>/dev/null || true
  exit $rc
fi
set -euo pipefail
cd "$(dirname "$0")/.."
node --version
node --test sur/tests/sur.test.mjs
rm -rf sur/dist && mkdir -p sur/dist/bundle sur/dist/interface
# Secret-free Vite build: abort if a Gemini key is even present; never set GITHUB_PAGES (base must stay ./)
if [ -n "${GEMINI_API_KEY:-}" ] || [ -n "${VITE_GEMINI_API_KEY:-}" ]; then echo "REFUSING: GEMINI_API_KEY present in CI env - it would embed in the bundle"; exit 1; fi
unset GITHUB_PAGES
if [ -f package-lock.json ]; then npm ci --no-audit --no-fund; else npm install --no-audit --no-fund; fi
env -u GEMINI_API_KEY -u VITE_GEMINI_API_KEY -u GITHUB_PAGES npm run build:web
test -s dist/index.html; rm -f dist/server.cjs
cp -R dist/. sur/dist/interface/
rm -f sur/dist/interface/sw.js sur/dist/interface/service-worker.js sur/dist/interface/server.cjs
find sur/dist/interface -name '*.map' -delete
python3 sur/tools/secret-scan.py sur/dist/interface .
node sur/tools/build-bundle.mjs --src sur/dist/interface --out sur/dist/bundle --version 1.0.0 --build "${GITHUB_RUN_NUMBER:-1}" --created "$(date -u +%FT%TZ)" --blob-base https://marcusdhaynes.github.io/Starborn/sur/objects/
python3 sur/tools/verify-artifact.py bundle sur/dist/bundle
tar -czf sur/dist/sur-bundle.tar.gz -C sur/dist bundle interface
tar -tzf sur/dist/sur-bundle.tar.gz | sort
ls -l sur/dist/sur-bundle.tar.gz && cat sur/dist/bundle/bundled-release.json
