{
  description = "dok4ever 的 Nix 环境（Arch/Omarchy；无 NixOS、无 home-manager）";

  inputs = {
    # 与本机 fcitx5-rime 的锁一致，保证复用 store 里已有的构建结果
    nixpkgs.url = "github:NixOS/nixpkgs/b6018f87da91d19d0ab4cf979885689b469cdd41";

    # 两个本地 flake。dsh 不 follows，保留它自己的 nixpkgs 26.11，避免用 25.11 重编
    deepseek-harness.url = "path:/home/dok4ever/nix/deepseek-harness";

    fcitx5-rime = {
      url = "path:/home/dok4ever/nix/fcitx5-rime";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs = { self, nixpkgs, deepseek-harness, fcitx5-rime }:
    let
      systems = [ "aarch64-linux" "x86_64-linux" ];
      forAllSystems = nixpkgs.lib.genAttrs systems;
    in {
      packages = forAllSystems (system:
        let
          pkgs = nixpkgs.legacyPackages.${system};
        in {
          # 一次性复现当前 `nix profile` 里的两个包：dsh + fcitx5-rime
          default = pkgs.symlinkJoin {
            name = "dok4ever-env";
            paths = [
              deepseek-harness.packages.${system}.default
              fcitx5-rime.packages.${system}.default
            ];
          };

          deepseek-harness = deepseek-harness.packages.${system}.deepseek-harness;
          fcitx5-rime = fcitx5-rime.packages.${system}.fcitx5-rime;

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
      });
    };
}
