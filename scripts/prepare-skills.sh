#!/bin/sh
set -eu

repo_root=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
cd "$repo_root"

git submodule update --init --checkout -- skills/ncu-report-skill skills/KernelWiki

pending=''
for skill in ncu-report-skill KernelWiki; do
    patch="$repo_root/skills/patches/$skill.patch"
    if git -C "skills/$skill" apply --reverse --check -- "$patch" 2>/dev/null; then
        continue
    fi
    git -C "skills/$skill" apply --check -- "$patch"
    pending="$pending $skill"
done

for skill in $pending; do
    git -C "skills/$skill" apply -- "$repo_root/skills/patches/$skill.patch"
done
