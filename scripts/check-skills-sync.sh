#!/usr/bin/env bash
# The skills here are copies of the ones in akita-protocol/skills, which checks them
# against the published SDK. This fails when a skill that is in both repositories differs:
# a copy that was edited here, or one that missed a fix there.
#
#   scripts/check-skills-sync.sh                  compare against main of akita-protocol/skills
#   scripts/check-skills-sync.sh ../skills        compare against a checkout you already have
set -euo pipefail

cd "$(dirname "$0")/.."

if [ $# -ge 1 ]; then
  upstream=$1
else
  upstream=$(mktemp -d)
  trap 'rm -rf "$upstream"' EXIT
  git clone --quiet --depth 1 https://github.com/akita-protocol/skills.git "$upstream"
fi

status=0
compared=0
for dir in skills/*/; do
  name=$(basename "$dir")
  if [ -d "$upstream/skills/$name" ]; then
    compared=$((compared + 1))
    diff -r "$upstream/skills/$name" "skills/$name" || status=1
  fi
done

if [ "$compared" -eq 0 ]; then
  echo "No skill here is also in $upstream/skills: is that a checkout of akita-protocol/skills?"
  exit 1
fi
if [ "$status" -ne 0 ]; then
  echo
  echo "Copy the skill from akita-protocol/skills (cp -r <skills>/skills/<name>/. skills/<name>/), or make the change there first."
  exit 1
fi
echo "All $compared shared skills match."
