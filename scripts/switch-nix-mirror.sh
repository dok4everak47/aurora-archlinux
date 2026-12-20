#!/usr/bin/env bash
# switch-nix-mirror.sh — 把 Nix 的二进制缓存（substituters）与可选的 nixpkgs channel
# 切换到 CERNET / MirrorZ 镜像（https://help.mirrors.cernet.edu.cn/nix-channels/）。
#
# 多用户安装改 /etc/nix/nix.conf（需要 sudo），单用户安装改 ~/.config/nix/nix.conf。
# 脚本是幂等的：重复执行只会把管理块更新为同一内容。
#
# 用法：
#   sudo ./switch-nix-mirror.sh                      # 默认 CERNET 镜像 + cache.nixos.org 兜底
#   sudo ./switch-nix-mirror.sh --mirror https://mirrors.tuna.tsinghua.edu.cn/nix-channels/store
#   sudo ./switch-nix-mirror.sh --no-fallback        # 只走镜像，不保留官方源
#   sudo ./switch-nix-mirror.sh --channels           # 同时把 root 的 nixpkgs channel 指向镜像
#   ./switch-nix-mirror.sh --dry-run                 # 只打印将要写入的内容
set -euo pipefail

MIRROR="${NIX_MIRROR:-https://mirrors.cernet.edu.cn/nix-channels/store}"
MIRROR="${MIRROR%/}"
KEEP_OFFICIAL=1
WITH_CHANNELS=0
DRY_RUN=0
CONF=""
BEGIN_MARK="# >>> nix-mirror-managed >>>"
END_MARK="# <<< nix-mirror-managed <<<"

die() { printf '错误: %s\n' "$*" >&2; exit 1; }
info() { printf '\033[1;32m==>\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m警告:\033[0m %s\n' "$*" >&2; }

usage() {
  sed -n '2,13p' "$0" | sed 's/^# \{0,1\}//'
}

while (($#)); do
  case "$1" in
    --mirror)    MIRROR="${2:?--mirror 需要一个 URL}"; shift 2 ;;
    --mirror=*)  MIRROR="${1#*=}"; shift ;;
    --no-fallback) KEEP_OFFICIAL=0; shift ;;
    --channels)  WITH_CHANNELS=1; shift ;;
    --dry-run)   DRY_RUN=1; shift ;;
    --conf)      CONF="${2:?--conf 需要一个路径}"; shift 2 ;;
    -h|--help)   usage; exit 0 ;;
    *)           die "未知参数: $1（--help 查看用法）" ;;
  esac
done
MIRROR="${MIRROR%/}"

# ---------------------------------------------------------------- 目标配置文件
multi_user() {
  [[ -S /nix/var/nix/daemon-socket/socket ]] && return 0
  grep -qs '^[[:space:]]*build-users-group' /etc/nix/nix.conf
}

if [[ -z "$CONF" ]]; then
  if [[ -n "${NIX_MIRROR_CONF:-}" ]]; then
    CONF="$NIX_MIRROR_CONF"
  elif multi_user; then
    CONF=/etc/nix/nix.conf
  else
    CONF="${XDG_CONFIG_HOME:-$HOME/.config}/nix/nix.conf"
  fi
fi

# ---------------------------------------------------------------- 生成新配置
build_conf() { # $1=原文件内容 -> stdout 新文件内容
  local conf="$1"
  MIRROR="$MIRROR" KEEP_OFFICIAL="$KEEP_OFFICIAL" \
  BEGIN_MARK="$BEGIN_MARK" END_MARK="$END_MARK" awk '
    BEGIN { skip = 0; b = ENVIRON["BEGIN_MARK"]; e = ENVIRON["END_MARK"] }
    {
      if ($0 == b) { skip = 1; next }
      if ($0 == e) { skip = 0; next }
      if (skip) next
      # 丢弃旧的 substituter 相关设置（保留其他一切设置和注释）
      if ($0 ~ /^[[:space:]]*(substituters|trusted-substituters|extra-substituters)[[:space:]]*=/) next
      print
      last = $0
    }
    END {
      mirror = ENVIRON["MIRROR"]
      keep = ENVIRON["KEEP_OFFICIAL"] + 0
      if (NR > 0 && last != "") print ""
      print ENVIRON["BEGIN_MARK"]
      print "# 由 switch-nix-mirror.sh 管理；重新运行脚本会整体替换本块"
      if (keep) print "substituters = " mirror " https://cache.nixos.org/"
      else      print "substituters = " mirror
      print "trusted-substituters = " mirror
      print ENVIRON["END_MARK"]
    }
  ' <<<"$conf"
}

current=""
[[ -f "$CONF" ]] && current="$(cat -- "$CONF")"
updated="$(build_conf "$current")"

if [[ "$updated" == "$current" ]]; then
  info "$CONF 已经是目标内容，无需修改"
else
  if ((DRY_RUN)); then
    info "目标文件: $CONF（--dry-run，不写入）"
    printf '%s\n' "$updated"
    exit 0
  fi

  if [[ "$CONF" == /etc/nix/* ]] && ((EUID != 0)); then
    die "多用户安装需要修改 $CONF，请用 sudo 运行本脚本（--dry-run 不需要）"
  fi

  mkdir -p "$(dirname -- "$CONF")"
  if [[ -f "$CONF" ]]; then
    backup="$CONF.bak.$(date +%Y%m%d-%H%M%S)"
    cp -a -- "$CONF" "$backup"
    info "已备份: $backup"
  fi
  tmp="$(mktemp "${CONF}.XXXXXX")"
  printf '%s\n' "$updated" >"$tmp"
  # 保留原文件权限/属主（/etc/nix/nix.conf 通常是 root:root 0644）
  if [[ -f "$CONF" ]]; then chmod --reference="$CONF" "$tmp"; chown --reference="$CONF" "$tmp"; fi
  mv -- "$tmp" "$CONF"
  info "已写入: $CONF"
fi

# ---------------------------------------------------------------- 重启守护进程
if ((EUID == 0)) && [[ "$CONF" == /etc/nix/* ]]; then
  if systemctl is-active --quiet nix-daemon; then
    info "重启 nix-daemon 使系统级配置生效"
    systemctl restart nix-daemon || warn "nix-daemon 重启失败，请手动检查: systemctl status nix-daemon"
  else
    warn "nix-daemon 当前未运行，配置将在下次启动时生效"
  fi
fi

# ---------------------------------------------------------------- 校验
if command -v nix >/dev/null 2>&1; then
  info "当前生效的 substituters:"
  nix --extra-experimental-features 'nix-command' config show 2>/dev/null \
    | grep -E '^(substituters|trusted-substituters) ' || warn "读取 nix 配置失败"
  info "探测镜像二进制缓存: $MIRROR"
  if curl -fsSL --max-time 20 "$MIRROR/nix-cache-info" 2>/dev/null | head -5; then
    :
  else
    warn "无法访问 $MIRROR/nix-cache-info，请检查网络或换用其它镜像"
  fi
fi

# ---------------------------------------------------------------- nixpkgs channel（可选）
if ((WITH_CHANNELS)); then
  base="${MIRROR%/store}"
  ch_base="$base/nixpkgs-unstable"
  info "把 nixpkgs channel 指向 $ch_base"
  if ((EUID == 0)); then
    nix-channel --add "$ch_base" nixpkgs
    nix-channel --update nixpkgs
    [[ -n "${SUDO_USER:-}" ]] && info "普通用户的 channel 请自行执行: nix-channel --add $ch_base nixpkgs && nix-channel --update"
  else
    die "--channels 需要 root 权限（root 的 channel 在 /nix/var/nix/profiles/per-user/root/channels）"
  fi
fi

info "完成。可用 'nix config show | grep substituters' 复查；回滚用备份文件覆盖即可。"
