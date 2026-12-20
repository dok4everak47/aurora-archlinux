#!/usr/bin/env bash
# link-dotfiles.sh — 把仓库 home/ 下的点文件链接到 $HOME
#
#   home/zshrc            → ~/.zshrc
#   home/zshenv           → ~/.zshenv
#   home/<目录>/…         → ~/.config/<目录>/…（整目录链接）
#
# 已存在的普通文件/目录会先备份成 <目标>.bak.<时间戳>，已有符号链接则原地更新。
# 链接指向仓库里的可编辑文件（不是 store 副本），所以改完立即生效。不需要 root。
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
    -h|--help) sed -n '2,10p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) printf '错误: 未知参数 %s\n' "$1" >&2; exit 2 ;;
  esac
done

[ -n "$SRC" ] && src="$SRC"
[ -d "$src" ] || { printf '错误: 找不到 %s\n' "$src" >&2; exit 1; }

link_one() { # $1=源 $2=目标
  local source="$1" dest="$2"

  if [ -L "$dest" ] && [ "$(readlink -- "$dest")" = "$source" ]; then
    printf '已是最新: %s -> %s\n' "$dest" "$source"
    return 0
  fi
  if [ "$dry" -eq 1 ]; then
    printf '[dry-run] 会链接 %s -> %s\n' "$dest" "$source"
    return 0
  fi
  if [ -e "$dest" ] && [ ! -L "$dest" ]; then
    local backup="$dest.bak.$(date +%Y%m%d-%H%M%S)"
    mv -- "$dest" "$backup"
    printf '已备份: %s\n' "$backup"
  fi
  mkdir -p -- "$(dirname -- "$dest")"
  ln -sfn -- "$source" "$dest"
  printf '已链接: %s -> %s\n' "$dest" "$source"
}

shopt -s nullglob
for entry in "$src"/*; do
  name="$(basename -- "$entry")"
  if [ -d "$entry" ]; then
    # 目录按 XDG 习惯放到 ~/.config 下
    link_one "$entry" "$target_home/.config/$name"
  elif [ -f "$entry" ]; then
    link_one "$entry" "$target_home/.$name"
  fi
done

# sheldon 默认把 lock 放在数据目录；单独链接回仓库，才能进 git
sheldon_lock="$src/sheldon/plugins.lock"
if [ -f "$sheldon_lock" ]; then
  link_one "$sheldon_lock" "${XDG_DATA_HOME:-$target_home/.local/share}/sheldon/plugins.lock"
fi
