#!/usr/bin/env bash
set -euo pipefail

phase="${PHASE:-}"

case "$phase" in
  install)
    fallback=(npm ci)
    ;;
  lint)
    fallback=(npm run lint)
    ;;
  format-check)
    fallback=(npm run format:check)
    ;;
  build)
    fallback=(npm run build)
    ;;
  test)
    fallback=(npm test)
    ;;
  *)
    echo "ci-phase: unsupported phase: '${phase}' (expected: install, lint, format-check, build, test)" >&2
    exit 1
    ;;
esac

if [ -z "${GITHUB_WORKSPACE:-}" ]; then
  echo "ci-phase: GITHUB_WORKSPACE is not set" >&2
  exit 1
fi

cd "$GITHUB_WORKSPACE"

if [ -f ".github/ci/${phase}.sh" ]; then
  bash ".github/ci/${phase}.sh"
else
  "${fallback[@]}"
fi
