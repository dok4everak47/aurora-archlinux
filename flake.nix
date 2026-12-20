{
  description = "dok4ever 的 Nix 环境（Arch/Omarchy；无 NixOS、无 home-manager）";

  inputs = {
    # 25.11：给 fcitx5-rime 用。锁在具体 rev 上，避免跟着频道漂移触发重编
    nixpkgs.url = "github:NixOS/nixpkgs/b6018f87da91d19d0ab4cf979885689b469cdd41";

    # 26.11：dsh 只存在于这个频道。用 tarball 而不是 github:，
    # 因为本机未登录 GitHub，github: 会撞 API 限流（HTTP 403）
    nixpkgs-dsh.url = "https://channels.nixos.org/nixos-26.11/nixexprs.tar.zst";
  };

  outputs = { self, nixpkgs, nixpkgs-dsh }:
    let
      systems = [ "aarch64-linux" "x86_64-linux" ];
      forAllSystems = nixpkgs.lib.genAttrs systems;
    in {
      packages = forAllSystems (system:
        let
          pkgs = nixpkgs.legacyPackages.${system};
          pkgsDsh = nixpkgs-dsh.legacyPackages.${system};
        in {
          # 一次装齐：dsh（26.11）+ fcitx5-rime（25.11）+ 日常工具
          default = pkgs.symlinkJoin {
            name = "dok4ever-env";
            paths = [
              pkgsDsh.deepseek-harness
              # fcitx5-rime 留在 25.11：换 26.11 会从源码重编整条链
              pkgs.fcitx5-rime
              # sheldon 两个频道同为 0.8.5，留 25.11 省一次 Rust 构建
              pkgs.sheldon
              # 其余工具统一用 26.11，版本最接近 Arch 系统包
              pkgsDsh.git
              pkgsDsh.zsh
              pkgsDsh.yazi
              pkgsDsh.starship
              pkgsDsh.direnv
              pkgsDsh.atuin
              pkgsDsh.fzf
              # 补全兜底：zsh 没有补全的命令（kubectl/gh/cargo…）交给 carapace
              pkgsDsh.carapace
              pkgsDsh.zoxide
              pkgsDsh.mise
              pkgsDsh.eza
              pkgsDsh.bat
              pkgsDsh.fd
              pkgsDsh.ripgrep
              # Wayland 原生（Hyprland 下比 gtk3 版更合适）
              pkgsDsh.emacs-pgtk
              # tree-sitter 语法包：Emacs 自带 treesit 但**不带**语法库，缺了
              # c-ts-mode / python-ts-mode 会静默不启用（treesit-language-available-p
              # 返回 nil）。装上后 init.el 把它们加进 treesit-extra-load-path。
              (pkgsDsh.emacsPackages.treesit-grammars.with-grammars (p: [
                p.tree-sitter-c
                p.tree-sitter-cpp
                p.tree-sitter-python
                p.tree-sitter-bash
                p.tree-sitter-json
                p.tree-sitter-yaml
                p.tree-sitter-markdown
                p.tree-sitter-cmake
                p.tree-sitter-toml
                p.tree-sitter-javascript
                p.tree-sitter-typescript
                p.tree-sitter-dockerfile
              ]))

              # --- emacs-config 用到的工具链（原 macOS 系统包 / Homebrew 的位置）---
              # C 与 ARM64 汇编：clangd 喂 eglot，clang-format 给保存即格式化
              pkgsDsh.clang-tools
              # Markdown 公式预览：pandoc 出 AST，latex 出 dvi，dvisvgm 转 SVG。
              # 必须用 texlive.combine 把两者并成一棵树：单独装 texlive.bin.dvisvgm
              # 是另一个 closure，找不到 texmf.cnf / tex.pro，跑起来直接报
              # "PostScript error: undefined in TeXDict"（踩过）。scheme-basic 带
              # article/amsmath/amssymb/color，够 md-math.py 那份 preamble。
              pkgsDsh.pandoc
              (pkgsDsh.texlive.combine {
                inherit (pkgsDsh.texlive) scheme-basic dvisvgm;
              })
              # Python 的 LSP（init.el 里写的是 pyright-langserver）
              pkgsDsh.pyright
              # 邮箱：mu 给 mu4e 读，mbsync(isync) 同步 Maildir，msmtp 留作 SMTP 兜底
              # mu 钉在 25.11（1.12.13）：仓库里 vendor 的 mu4e elisp 就是 1.12.13，
              # 26.11 的 mu 已经 1.14.4，版本对不上 mu4e 会拒绝启动
              pkgs.mu
              pkgsDsh.isync
              pkgsDsh.msmtp
            ];
          };

          deepseek-harness = pkgsDsh.deepseek-harness;
          fcitx5-rime = pkgs.fcitx5-rime;

          # 系统 nix.conf 的真值（带镜像块），用来 diff / 审阅
          nix-conf = pkgs.writeText "nix.conf" (builtins.readFile ./nix/nix.conf);

          # 把版本库里的 nix.conf 装到 /etc/nix/nix.conf
          apply-nix-conf = pkgs.writeShellScriptBin "apply-nix-conf" ''
            set -eu
            if [ "$(id -u)" -ne 0 ]; then
              printf '需要 root：sudo %s\n' "$0" >&2
              exit 1
            fi
            install -Dm644 ${./nix/nix.conf} /etc/nix/nix.conf
            if systemctl is-active --quiet nix-daemon; then
              systemctl restart nix-daemon
            fi
            printf '已安装 /etc/nix/nix.conf 并重启 nix-daemon\n'
            grep -E '^(substituters|trusted-substituters) ' /etc/nix/nix.conf || true
          '';

          # 把 emacs 装成 systemd 用户服务并启动（不需要 root）
          enable-emacs-daemon = pkgs.writeShellScriptBin "enable-emacs-daemon" ''
            exec ${pkgs.bash}/bin/bash ${./scripts/enable-emacs-daemon.sh} "$@"
          '';

          # 把 home/ 下的点文件链接到 $HOME（不需要 root）
          link-dotfiles = pkgs.writeShellScriptBin "link-dotfiles" ''
            # 用当前目录里的 home/（可变、跟着 git），不用 store 副本
            src="$PWD/home"
            [ -d "$src" ] || src="${./home}"
            exec ${pkgs.bash}/bin/bash ${./scripts/link-dotfiles.sh} --source "$src" "$@"
          '';

          # 把 flake 装的 zsh 设为默认登录 shell（需要 root；会自动补 /etc/shells）
          set-default-shell = pkgs.writeShellScriptBin "set-default-shell" ''
            exec ${pkgs.bash}/bin/bash ${./scripts/set-default-shell.sh} "$@"
          '';

          # 仓库内脚本的 store 版本，方便 `nix run`
          switch-nix-mirror = pkgs.writeShellScriptBin "switch-nix-mirror" ''
            exec ${pkgs.bash}/bin/bash ${./scripts/switch-nix-mirror.sh} "$@"
          '';
        });

      apps = forAllSystems (system: {
        switch-nix-mirror = {
          type = "app";
          program = "${self.packages.${system}.switch-nix-mirror}/bin/switch-nix-mirror";
        };
        apply-nix-conf = {
          type = "app";
          program = "${self.packages.${system}.apply-nix-conf}/bin/apply-nix-conf";
        };
        set-default-shell = {
          type = "app";
          program = "${self.packages.${system}.set-default-shell}/bin/set-default-shell";
        };
        link-dotfiles = {
          type = "app";
          program = "${self.packages.${system}.link-dotfiles}/bin/link-dotfiles";
        };
        enable-emacs-daemon = {
          type = "app";
          program = "${self.packages.${system}.enable-emacs-daemon}/bin/enable-emacs-daemon";
        };
      });
    };
}
