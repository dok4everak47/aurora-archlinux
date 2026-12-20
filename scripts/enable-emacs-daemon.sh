#!/usr/bin/env bash
# enable-emacs-daemon.sh — 把 flake 装的 emacs 设为 systemd 用户服务并立即启动
#
# 做的事：~/.config/systemd/user/emacs.service → ~/.nix-profile/share/systemd/user/emacs.service
#        写 drop-in 钉死 --init-directory（配置在 ~/.config/emacs）
#        daemon-reload → enable --now → 打印状态
# 之后 emacsclient -c 就能秒开；不用了：systemctl --user disable --now emacs
set -euo pipefail

unit_src="${HOME}/.nix-profile/share/systemd/user/emacs.service"
unit_dst="${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user/emacs.service"
dropin_dir="${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user/emacs.service.d"

if [ ! -e "$unit_src" ]; then
  printf '错误: 找不到 %s\n先执行：nix profile upgrade nixfiles\n' "$unit_src" >&2
  exit 1
fi

mkdir -p -- "$(dirname -- "$unit_dst")"
ln -sfn -- "$unit_src" "$unit_dst"
printf '已链接: %s -> %s\n' "$unit_dst" "$unit_src"

# Emacs 31 只要看到 ~/.emacs.d 存在就优先用它（实测：两个目录都在时 user-emacs-directory
# 是 ~/.emacs.d），而这份配置在 ~/.config/emacs。直接钉死，别再让 daemon 猜。
mkdir -p -- "$dropin_dir"
cat > "$dropin_dir/10-init-directory.conf" <<'EOF'
[Service]
ExecStart=
ExecStart=%h/.nix-profile/bin/emacs --init-directory=%h/.config/emacs --fg-daemon
EOF
printf '已写 drop-in: %s\n' "$dropin_dir/10-init-directory.conf"

systemctl --user daemon-reload
systemctl --user enable --now emacs.service
printf '\n'
systemctl --user --no-pager --lines=3 status emacs.service || true

printf '\n验证: emacsclient --eval "(emacs-version)"\n'
