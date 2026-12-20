#!/usr/bin/env bash
# link-dotfiles.sh — 把仓库 home/ 下的文件符号链接到 $HOME
#
# 只处理点文件：home/zshrc → ~/.zshrc，home/zshenv → ~/.zshenv
# 已存在的普通文件会先备份成 <文件>.bak.<时间戳>，符号链接则原地更新。
# 不需要 root。
set -euo pipefail

repo="$(cd -- "$(dirname -- "$0")/.." && pwd)"
src="$repo/home"
target_home="${TARGET_HOME:-$HOME}"
dry=0
SRC=""


while [ $# -gt 0 ]; do
  case "$1" in
    --dry-run) dry=1; shift ;;
    --source) SRC="${2:?--source 需要目录}"; shift 2 ;;
    --source=*) SRC="${1#*=}"; shift ;;
    -h|--help) sed -n '2,9p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) printf '错误: 未知参数 %s\n' "$1" >&2; exit 2 ;;
  esac
done

[ -n "$SRC" ] && src="$SRC"

[ -d "$src" ] || { printf '错误: 找不到 %s\n' "$src" >&2; exit 1; }

shopt -s nullglob
for file in "$src"/*; do
  [ -f "$file" ] || continue
  name="$(basename "$file")"
  dest="$target_home/.$name"

  if [ -L "$dest" ] && [ "$(readlink -- "$dest")" = "$file" ]; then
    printf '已是最新: %s -> %s\n' "$dest" "$file"
    continue
  fi

  if [ "$dry" -eq 1 ]; then
    printf '[dry-run] 会链接 %s -> %s\n' "$dest" "$file"
    continue
  fi

  if [ -e "$dest" ] && [ ! -L "$dest" ]; then
    backup="$dest.bak.$(date +%Y%m%d-%H%M%S)"
    mv -- "$dest" "$backup"
    printf '已备份: %s\n' "$backup"
  fi
  ln -sfn -- "$file" "$dest"
  printf '已链接: %s -> %s\n' "$dest" "$file"
done
