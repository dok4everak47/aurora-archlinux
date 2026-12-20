#!/usr/bin/env bash
# set-default-shell.sh — 把 flake 装的 zsh 设为默认登录 shell
#
# 为什么不用 `sudo nix run`：sudo 会重置 PATH（secure_path 里没有 /nix），
# 而且 root 的 nix 配置没开 flakes，所以这里做成不依赖 nix 的纯 bash 脚本。
#
# 用法：
#   sudo bash scripts/set-default-shell.sh              # 给当前 sudo 用户设置
#   sudo bash scripts/set-default-shell.sh dok4ever     # 指定用户
#   bash scripts/set-default-shell.sh --dry-run         # 只打印要做的事（不需要 root）
set -euo pipefail

DRY_RUN=0
TARGET_USER=""
for arg in "$@"; do
  case "$arg" in
    --dry-run) DRY_RUN=1 ;;
    -h|--help) sed -n '2,12p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    -*) printf '错误: 未知参数 %s\n' "$arg" >&2; exit 2 ;;
    *) TARGET_USER="$arg" ;;
  esac
done

SHELLS_FILE="${SHELLS_FILE:-/etc/shells}"

# 非 root 且需要真正执行时，自动用 sudo 重新执行自己（指纹/密码认证在终端里完成）
if [ "$DRY_RUN" -eq 0 ] && [ "$(id -u)" -ne 0 ]; then
  if command -v sudo >/dev/null 2>&1; then
    exec sudo -- bash "$0" "$@"
  fi
  printf '需要 root：sudo bash %s\n' "$0" >&2
  exit 1
fi

TARGET_USER="${TARGET_USER:-${SUDO_USER:-$USER}}"
if [ -z "$TARGET_USER" ] || [ "$TARGET_USER" = root ]; then
  printf '错误: 无法确定目标用户（用 sudo 运行，或显式传用户名）\n' >&2
  exit 1
fi

home="$(getent passwd "$TARGET_USER" | cut -d: -f6)"
[ -n "$home" ] || { printf '错误: 找不到用户 %s\n' "$TARGET_USER" >&2; exit 1; }

shell_path="$home/.nix-profile/bin/zsh"
if [ ! -x "$shell_path" ]; then
  printf '错误: %s 不存在或不可执行。先执行：nix profile upgrade nixfiles\n' "$shell_path" >&2
  exit 1
fi

printf '目标用户: %s\n' "$TARGET_USER"
printf '目标 shell: %s\n' "$shell_path"

if grep -qxF "$shell_path" "$SHELLS_FILE" 2>/dev/null; then
  printf '%s 已在 %s 中\n' "$shell_path" "$SHELLS_FILE"
else
  if [ "$DRY_RUN" -eq 1 ]; then
    printf '[dry-run] 会追加到 %s: %s\n' "$SHELLS_FILE" "$shell_path"
  else
    printf '%s\n' "$shell_path" >>"$SHELLS_FILE"
    printf '已追加到 %s\n' "$SHELLS_FILE"
  fi
fi

if [ "$DRY_RUN" -eq 1 ]; then
  printf '[dry-run] 会执行: chsh -s %s %s\n' "$shell_path" "$TARGET_USER"
  exit 0
fi

chsh -s "$shell_path" "$TARGET_USER"
printf '\n完成。验证：\n'
getent passwd "$TARGET_USER" | cut -d: -f7
printf '改回 bash：sudo chsh -s /bin/bash %s\n' "$TARGET_USER"
