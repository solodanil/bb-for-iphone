#!/usr/bin/env bash
# bb удаляет рабочую папку через пять минут после архивации треда, даже если в ней есть незакоммиченное.
# Перед этим сохраняем всё в refs/saved/<ветка>-<время>: ссылка общая для всех папок репозитория и остаётся после удаления.
# Посмотреть: git for-each-ref refs/saved. Вернуть: git switch -c <новая ветка> <ссылка>.
set -euo pipefail

branch=$(git symbolic-ref --quiet --short HEAD || echo detached)
index=$(mktemp)
trap 'rm -f "$index"' EXIT
cp "$(git rev-parse --git-path index)" "$index"
export GIT_INDEX_FILE="$index"
git add -A

if git diff --cached --quiet HEAD; then
  # Незакоммиченного нет, но коммиты могли никуда не уйти.
  [ -z "$(git rev-list -1 HEAD --not --remotes)" ] && exit 0
  commit=$(git rev-parse HEAD)
else
  commit=$(git -c user.name=bb -c user.email=bb@localhost commit-tree "$(git write-tree)" -p HEAD -m "Незакоммиченное из $branch")
fi

ref="refs/saved/$branch-$(date +%Y%m%d-%H%M%S)"
git update-ref "$ref" "$commit"
echo "Сохранено в $ref"
