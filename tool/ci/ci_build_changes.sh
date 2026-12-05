#!/usr/bin/env bash
# Check whether changed inputs affect tooling, packaging, native, or test config.
set -euo pipefail

base=''
head=HEAD
head_given=false
worktree=false
usage='Usage: bash tool/ci/ci_build_changes.sh [--base COMMIT] [--head COMMIT | --worktree]'
while (($#)); do
  case "$1" in
    --base|--head)
      (($# >= 2)) || { echo "Missing value for $1" >&2; exit 2; }
      if [[ "$1" == --base ]]; then base=$2; else head=$2; head_given=true; fi
      shift 2
      ;;
    --worktree) worktree=true; shift ;;
    *) echo "$usage" >&2; exit 2 ;;
  esac
done
if [[ $worktree == true && $head_given == true ]]; then
  echo "$usage" >&2
  exit 2
fi

tooling=true
if [[ -n "$base" ]]; then
  paths=$(mktemp)
  trap 'rm -f "$paths"' EXIT
  # Include both sides of renames, including files moved into documentation.
  if [[ $worktree == true ]]; then
    git diff --name-only --no-renames -z "$base" -- >"$paths"
    git ls-files --others --exclude-standard -z >>"$paths"
  else
    git diff --name-only --no-renames -z "$base" "$head" -- >"$paths"
  fi
  tooling=false
  while IFS= read -r -d '' path; do
    case "$path" in
      .githooks/*|.github/*|tool/*|test/tool/*|test/support/*|test/fixtures/*|test/helpers/*|test/flutter_test_config.dart|flutter_test_config.dart|packaging/*|control/*|linux/*|flake.nix|flake.lock|pubspec.yaml|pubspec.lock|dart_test.yaml|analysis_options.yaml|LICENSE|THIRD_PARTY_NOTICES.md)
        tooling=true
        break
        ;;
    esac
  done <"$paths"
fi

printf 'tooling=%s\n' "$tooling"
if [[ -n "${GITHUB_OUTPUT:-}" ]]; then
  printf 'tooling=%s\n' "$tooling" >>"$GITHUB_OUTPUT"
fi
