{
  description = "dok4ever 的 Nix 环境（Arch/Omarchy；无 NixOS、无 home-manager）";

  inputs = {
    # 25.11：fcitx5-rime 和 mu 用。锁在具体 rev 上，避免跟着频道漂移触发重编。
    # 25.11 已于 2026-06-30 EOL（分支冻在 7 月初），这条输入不会再收到更新。
    # fcitx5-rime 卡在这里的真实原因是 glibc，见下面 pkgs.fcitx5-rime 处的注释。
    nixpkgs.url = "github:NixOS/nixpkgs/b6018f87da91d19d0ab4cf979885689b469cdd41";

    # 26.11：dsh 只存在于这个频道。用 tarball 而不是 github:，
    # 因为本机未登录 GitHub，github: 会撞 API 限流（HTTP 403）
    nixpkgs-dsh.url = "https://channels.nixos.org/nixos-26.11/nixexprs.tar.zst";

    # unstable：zed 用。同样走频道 tarball（github: 会撞未登录的 API 限流）。
    # 这条输入只有 zed 用，其他包仍走上面锁定的 25.11 / 26.11，互不影响。
    nixpkgs-unstable.url = "https://channels.nixos.org/nixpkgs-unstable/nixexprs.tar.zst";
  };

  outputs = { self, nixpkgs, nixpkgs-dsh, nixpkgs-unstable }:
    let
      systems = [ "aarch64-linux" "x86_64-linux" ];
      forAllSystems = nixpkgs.lib.genAttrs systems;
    in {
      packages = forAllSystems (system:
        let
          pkgs = nixpkgs.legacyPackages.${system};
          pkgsDsh = nixpkgs-dsh.legacyPackages.${system};
          pkgsUnstable = nixpkgs-unstable.legacyPackages.${system};

          # ── dsh-tui（@deepseek-harness-tui/dsh-tui）─────────────────────
          # 不走 npm 全局安装：这个包真正跑的是 $DSH_HOME/profiles/dsh-tui 里的
          # 副本，`npm i -g` 只是瘦启动器。这里让 flake 提供 node + dsh + 入口，
          # 首次运行时由 dsh 自带的 pnpm 把包装进 profile（可写状态，不进 store）。
          #
          # 升 TUI 版本：改这里 → nix build → 再 nix profile upgrade nixfiles；
          # 之后入口会用新版本号重装 profile（或手动：
          #   dsh plugin --profile dsh-tui add -w @deepseek-harness-tui/dsh-tui@<版本>）
          dshTuiVersion = "0.21.3";
          dsh = pkgsDsh.deepseek-harness;

          # 一个名字一份脚本：dsh-tui 与短别名 dst
          mkDshTui = name: pkgsDsh.writeShellApplication {
            inherit name;
            # 24.22.3：与 dsh 自带的 node 同版本，满足 ^24.22.3 || >=26.13.1
            runtimeInputs = [ pkgsDsh.nodejs_24 ];
            text = ''
              dsh_home="''${DSH_HOME:-$HOME/.dsh}"
              profile_dir="$dsh_home/profiles/dsh-tui"
              bin="$profile_dir/node_modules/@deepseek-harness-tui/dsh-tui/bin/dsh-tui.js"

              export DSH_HOME="$dsh_home"
              # dsh 只从 $DSH_HOME/profiles 启动 profile，放在最前面；
              # 不借用任何全局安装
              export PATH="${dsh}/bin:$PATH"

              if [ ! -f "$bin" ]; then
                printf '[dsh-tui] 首次运行：把 @deepseek-harness-tui/dsh-tui@%s 装进 %s\n' \
                  "${dshTuiVersion}" "$profile_dir" >&2
                dsh plugin --profile dsh-tui add -w \
                  "@deepseek-harness-tui/dsh-tui@${dshTuiVersion}"
              fi
              if [ ! -f "$bin" ]; then
                printf '[dsh-tui] 装完仍找不到 %s\n' "$bin" >&2
                exit 1
              fi

              exec node "$bin" "$@"
            '';
          };

          dshTuiPkg = pkgsDsh.symlinkJoin {
            name = "dsh-tui";
            paths = [ (mkDshTui "dsh-tui") (mkDshTui "dst") ];
          };

          # zed-editor 装出来的二进制叫 zeditor（上游名），命令行里习惯敲 zed，
          # 这里并一层补 bin/zed 软链，desktop 文件、图标、libexec 原样保留。
          #
          # 为什么不直接跑 nixpkgs 自带的 bin/zeditor：它是个 C wrapper，会把
          # LD_LIBRARY_PATH 换成「nix 的 glibc/gcc」，系统图形栈一律 dlopen 不到
          # （nix 的 glibc 进程不看 Arch 的 /etc/ld.so.cache）：
          #   - EGL 起不来 → wgpu 的 GL 后端 "Failed to get default display"
          #   - Vulkan ICD 缺 libdrm → "Failed to create surface ... {}"
          # 所以这里绕过 C wrapper，直接跑 libexec/.zed-editor-wrapped，并把它的
          # 原 RUNPATH 当作 LD_LIBRARY_PATH 前缀、/usr/lib 追加在最后：
          # nix 的库照旧优先，Arch 的系统库只在 nix 没有时兜底（EGL/GLES 的
          # mesa vendor 库、libdrm 等）。
          #
          # 最后跑的是 wgpu 的 GL 后端而不是 Vulkan：Mesa 的 Asahi Vulkan 驱动
          # （Borealis）conformance_version 是 0，wgpu 判定 "not Vulkan compliant"
          # 会把唯一 adapter 隐藏掉（Zed.log 里能看到这句），只剩 GL 可用。
          # 等驱动合规 / wgpu 放宽后无需改这里，wgpu 会自己优先选 Vulkan。
          zed = pkgs.symlinkJoin {
            name = "zed";
            paths = [ pkgsUnstable.zed-editor ];
            nativeBuildInputs = [ pkgs.makeWrapper pkgs.patchelf ];
            postBuild = ''
              rpath=$(patchelf --print-rpath ${pkgsUnstable.zed-editor}/libexec/.zed-editor-wrapped)
              # 原 CLI 前端（bin/zeditor，带 --version / --help / CLI 模式）另存为
              # zed-cli：它再往下会走 C wrapper，环境变量会被换掉，所以只留作 CLI。
              ln -s ${pkgsUnstable.zed-editor}/bin/zeditor $out/bin/zed-cli
              rm $out/bin/zeditor
              makeWrapper ${pkgsUnstable.zed-editor}/libexec/.zed-editor-wrapped $out/bin/zeditor \
                --set LD_LIBRARY_PATH "$rpath:/usr/lib" \
                --suffix PATH : ${pkgsUnstable.nodejs}/bin:${pkgsUnstable.bubblewrap}/bin
              ln -s zeditor $out/bin/zed
            '';
          };
        in {
          # 一次装齐：dsh（26.11）+ fcitx5-rime（25.11）+ zed（unstable）+ 日常工具
          default = pkgs.symlinkJoin {
            name = "dok4ever-env";
            paths = [
              pkgsDsh.deepseek-harness
              # TUI 入口：bin/dsh-tui + bin/dst（委托 ~/.dsh/profiles/dsh-tui）
              dshTuiPkg
              # fcitx5-rime 留在 25.11（5.1.12）。**不是**因为要从源码重编 ——
              # 26.11 的 5.1.16 整条链其实都在 binary cache 里（纯下载）。真正
              # 卡住的是 glibc：它是按 glibc 2.44 构建的，本机 Arch 只有 2.43，
              # 插件 dlopen 进系统 fcitx5 时 lua 的符号版本对不上，addon 加载失败：
              #   Failed to load library for addon rime on
              #   .../lib/fcitx5/librime.so: /usr/lib/libm.so.6:
              #   version `GLIBC_2.44' not found (required by ...-lua-5.2.4/.../liblua.so.5.2)
              # 等 Arch 的 glibc ≥ 2.44 再把这行改成 pkgsDsh.fcitx5-rime，
              # 检查步骤见 README「fcitx5-rime 为什么卡在 25.11」。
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

              # --- zed 编辑器（nixpkgs unstable）---
              # 走 unstable 是因为 zed 更新快，稳定频道版本明显落后。
              # 与 Arch omarchy 仓库的 zed 包不冲突：~/.nix-profile/bin 排在
              # /usr/bin 前面，`zed` 解析到这个；升级走
              #   nix flake update nixpkgs-unstable && nix profile upgrade nixfiles
              zed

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
          # 单独 `nix build .#zed` / `nix run .#zed` 用（含 bin/zed 别名）
          inherit zed;
          # 单独 `nix build .#dsh-tui` / `nix run .#dsh-tui` 用
          dsh-tui = dshTuiPkg;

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
        dsh-tui = {
          type = "app";
          program = "${self.packages.${system}.dsh-tui}/bin/dsh-tui";
        };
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
