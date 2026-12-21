# nixfiles

dok4ever 的 Nix 环境版本库（Arch / Omarchy，**不用 NixOS、不用 home-manager**）。
只做两件事：用 flake 固定「装了什么」，用 git 记住「改了什么」。

> 目录叫 `~/nix/nixfiles`，远端仓库叫 [aurora-archlinux](https://github.com/dok4everak47/aurora-archlinux)（`git@github.com:dok4everak47/aurora-archlinux.git`，分支 `master`）——仓库名跟的是这台机器的名字，不是目录名。

## 结构

```
flake.nix                 输入：nixpkgs(25.11) + nixpkgs-dsh(26.11) + nixpkgs-unstable(zed 用)；输出：包 / 应用
flake.lock                锁定的 rev 与 narHash
nix/nix.conf              系统 /etc/nix/nix.conf 的真值（含镜像块）
scripts/switch-nix-mirror.sh   切换镜像（幂等、带备份、自校验）
```

## 日常命令

```bash
# 构建当前声明的整套环境（dsh + fcitx5-rime + zed + 日常工具）
nix build .#default && ls result/bin

# 用它替换 ~/.nix-profile 里的手装条目（先 remove 旧的，避免重复）
nix profile remove deepseek-harness fcitx5-rime
nix profile install path:~/nix/nixfiles

# 把仓库里的 nix.conf 装到系统（需要 root，会重启 nix-daemon）
sudo nix run .#apply-nix-conf

# 换镜像（同样需要 root）
sudo nix run .#switch-nix-mirror -- --mirror https://mirrors.tuna.tsinghua.edu.cn/nix-channels/store

# 升级锁文件（dsh 自己的 nixpkgs 26.11 是独立输入，会不会跟着变取决于它的 flake）
nix flake update
```

## 为什么这样写

- **没有 home-manager**：不接管 `~/.nix-profile`，不碰 dotfiles；`nix profile install <这个 flake>` 得到一个条目，`nix profile rollback` 可回滚。
- **`packages.default` 用 `symlinkJoin`**：把 dsh 和 fcitx5-rime 合成一个 profile 条目，`bin/`、`lib/`、`share/` 都可用（fcitx5 认 `share/fcitx5/addon` 和 `lib/fcitx5`）。
- **三个输入版本不同是故意的**：dsh 需要它自己的 nixpkgs 26.11；`fcitx5-rime` 的 `nixpkgs.follows = "nixpkgs"` 复用 25.11。把 dsh 也 follows 成 25.11 会导致**从源码重编**，不要改。反过来，fcitx5-rime 为什么不能跟 26.11，见下一节。第三个 `nixpkgs-unstable` 只给 zed 用，见「zed」一节。
- **输入用绝对 `path:`**：纯求值模式下 `path:../deepseek-harness` 会被解析到 `/nix/store/deepseek-harness`（不存在）。所以写死 `/home/dok4ever/nix/...`；换机器/换目录时要一起改。
- **`/etc/nixos` 不存在也不用建**：那是 NixOS 的东西。这里的系统配置只有 `/etc/nix/nix.conf`，已由 `nix/nix.conf` 托管。

## fcitx5-rime 为什么卡在 25.11（2026-12-21 实测）

一句话：**不是编译问题，是 glibc 版本问题**。换 26.11 能纯下载装好，但加载失败。

25.11 已于 2026-06-30 EOL（分支冻在 `cd648d6`，2026-07-06），而 26.11 里 fcitx5-rime 是
5.1.16（librime 1.17.0，rime-data 2026-10-08）。实际试了一遍：

1. `pkgsDsh.fcitx5-rime` **完全命中缓存**：`nix build` 只下载 8 个路径（30 MiB），一次编译都没有。
   旧注释里"换 26.11 会从源码重编整条链"已经不成立。
2. `nix profile upgrade nixfiles` 正常，profile 换到新 env，`rime.conf` 里 `Version=5.1.16`。
3. 重启 fcitx5 后 rime 直接消失（输入法回落 `keyboard-us`，`fcitx5-remote -s rime` 无效），
   journal 里：

   ```
   Failed to load library for addon rime on "/home/dok4ever/.nix-profile/lib/fcitx5/librime.so".
   Error: /usr/lib/libm.so.6: version `GLIBC_2.44' not found
          (required by /nix/store/…-lua-5.2.4/lib/liblua.so.5.2)
   ```

原因：这个 rime 插件是 **dlopen 进 Arch 自己的 fcitx5 进程**的，进程里已经加载了 Arch 的
libm/libc（soname 相同），nix 那套 glibc 会被跳过。26.11 的 nixpkgs 用 **glibc 2.44** 构建，
本机 Arch 是 **2.43**，于是符号版本缺失。25.11 的 5.1.12 只用 2.43 里已有的符号，所以能跑。

**不影响其他包**：dsh、git、emacs 都是独立进程，用自己的 RPATH 加载 nix glibc，不共享 Arch
进程的符号表。只有"作为插件加载进系统程序"这一类才有这个问题（fcitx5 插件、GTK/Qt
immodule、在系统进程里 dlopen 的库）。

其他可行但都不划算的路线：

- **nixos-26.05**：glibc 2.42、fcitx5-rime 5.1.13 —— 能跑，但只比 5.1.12 多一个 patch，
  还要为它多挂第三个 nixpkgs 输入。
- **把 fcitx5 本体也换成 nix 的 26.11**：整条链自洽，但要接管 Omarchy 的
  `omarchy-fcitx5.service` 和 immodule，收益不值这些麻烦。
- **patchelf 硬改符号版本**：不安全，不做。

解除条件：Arch 的 glibc ≥ 2.44 之后，把 `flake.nix` 里那行改成 `pkgsDsh.fcitx5-rime`
即可（缓存已就绪，不需要编译）。检查：

```bash
getconf GNU_LIBC_VERSION                      # 本机，当前 2.43
nix eval --raw --impure --expr '(builtins.getFlake "/home/dok4ever/nix/nixfiles").inputs.nixpkgs-dsh.legacyPackages.aarch64-linux.glibc.version'   # 26.11 要求，当前 2.44
```

两个版本比一下，本机 ≥ 26.11 的才能换。

出事时的回滚（本次已经用过）：

```bash
nix profile rollback
systemctl --user restart omarchy-fcitx5
journalctl --user -u omarchy-fcitx5 -n 30 --no-pager | grep -i rime   # 应看到 Loaded addon rime
```

升级前记得备份 `~/.local/share/fcitx5/rime`（本次留了 `rime-backup-20261221.tar.zst`，46M，
确认不需要后删）。

## zed（nixpkgs unstable，2026-12-21 实测）

`nixpkgs-unstable` 是独立输入（频道 tarball，`unstable` 分支，锁在
`1e69be93f906` = 27.05pre1144026，2026-12-17），只有 zed 用它；25.11/26.11 两条
输入不动，所以 fcitx5-rime 的 glibc 结论不受影响。

```bash
nix flake update nixpkgs-unstable    # 只动这一条输入
nix build .#zed                      # 只编 zed
nix profile upgrade nixfiles         # 换进 profile
```

`~/.nix-profile/bin` 里最终有三个名字：

| 命令 | 是什么 |
| --- | --- |
| `zed` | 图形入口（`zed <文件>`，加了一层 LD_LIBRARY_PATH，见下） |
| `zeditor` | 同上，desktop 文件里的 `Exec=zeditor` 走这条，所以启动器里能开 |
| `zed-cli` | nixpkgs 原来的 CLI 前端，`--version` / `--help` / CLI 模式用它 |

版本注意：unstable 里 zed 是 **1.32.0**，Arch `omarchy` 仓库的 `zed` 已经是 1.33.0。
要更新就跟上面的 `nix flake update` 走；想让它和系统包同版本只能等 nixpkgs 合并。

**为什么要包一层、而且最后跑 GL。** nix 的 zed 是 nix glibc 链接的，图片栈全是
dlopen，但 nix 的 glibc 进程不看 Arch 的 `/etc/ld.so.cache`，默认 `LD_LIBRARY_PATH`
里只有 `$out/lib` + glibc + gcc，于是：

1. EGL 起不来 → wgpu 的 GL 后端 `Failed to get default display`；
2. Vulkan ICD（`/usr/lib/libvulkan_aurora.so`）缺 `libdrm` → `Failed to create
   surface ... {}`；
3. 补上系统库之后 Vulkan 仍然不行：Mesa 的 Asahi Vulkan 驱动（Borealis）
   `conformance_version` 是 0，wgpu 判定 `Adapter is not Vulkan compliant, hiding
   adapter`，把唯一的 adapter 隐藏掉 → `No GPU adapters found`。

所以 flake 里那个 `zed` 包绕开 nixpkgs 的 C wrapper，直接跑
`libexec/.zed-editor-wrapped`，并把它的 RUNPATH 当 `LD_LIBRARY_PATH` 前缀、
`/usr/lib` 追加在末尾（nix 的库优先，系统库只在 nix 没有时兜底）。这样 wgpu
自动落到 GL 后端（`Selected GPU adapter: "Apple M4 Pro (G16S B1)" (Gl)`），窗口
正常打开。等驱动合规或 wgpu 放宽后，这里不用改，wgpu 会自己优先选回 Vulkan。

排查用的命令（下次再出问题先看这两处）：

```bash
grep -iE 'Selected GPU|not Vulkan compliant|Failed to create surface' ~/.local/share/zed/logs/Zed.log
LD_LIBRARY_PATH="$(patchelf --print-rpath $(readlink -f ~/.nix-profile/bin/zed))/usr/lib" \
  ~/.nix-profile/bin/zed-cli --version
```

另外，被 `kill -9` 打掉的 zed 会留下 `~/.local/share/zed/zed-stable.sock`，之后所有
启动都静默退出（日志一行不写）。删掉这个 socket 再启动即可。

## dsh-tui（TUI 入口）

`@deepseek-harness-tui/dsh-tui` 的入口并进了 `packages.default`，所以 `~/.nix-profile/bin`
下同时有 `dsh-tui` 和短别名 `dst`，**不需要 `npm install -g`**。

结构上它本来就是「瘦壳 + 委托」：

```
~/.nix-profile/bin/dsh-tui（nix 提供，本仓库的脚本）
  └─ $DSH_HOME/profiles/dsh-tui/node_modules/@deepseek-harness-tui/dsh-tui/bin/dsh-tui.js
       └─ exec dsh --profile dsh-tui
```

- **首次运行**：flake 里的入口发现 profile 里没有副本，就用 dsh 自带的 pnpm
  （11.27.0，随 dsh 一起装）执行
  `dsh plugin --profile dsh-tui add -w @deepseek-harness-tui/dsh-tui@<版本>`，
  包装进 `~/.dsh/profiles/dsh-tui`，之后每次直接委托。
- **可变状态在 profile 里**：会话、登录、设置、插件都在 `$DSH_HOME/profiles/dsh-tui`，
  不进 `/nix/store`。`dsh --profile dsh-tui` 与 `dsh-tui` 等价（后者多了
  `doctor` / `version` / `safe` 等启动器命令）。
- **版本对齐**：`dshTuiVersion` 写在 `flake.nix` 里（当前 0.21.3）。升 TUI：
  改版本号 → `nix build .#default` → `nix profile upgrade nixfiles`；
  再跑一次 `dsh-tui version` 让它按新版本重装 profile。或者绕过 flake 直接
  `dsh plugin --profile dsh-tui add -w @deepseek-harness-tui/dsh-tui@<版本>`。
- **node 用 26.11 的 `nodejs_24`（24.22.3）**：与 dsh 自带的 node 同版本，满足
  `^24.22.3 || >=26.13.1`；入口脚本用绝对路径的 node 跑副本，不依赖 PATH 里的 mise node。
- **想彻底隔离**：`DSH_HOME=~/…/dsh-tui-home dsh-tui`，会话、登录、设置全独立
  （要重新 `/auth` 或 `/provider`）。
- **不做 `buildNpmPackage`**：这个包把 `@dsh-std/*` 以 `bundledDependencies` 塞在
  tarball 的 `node_modules` 里，而 `0.1.0` 这些版本**没发到 npm**（registry 上只有
  `0.1.0-rc1`/`rc2`）；自己 `npm ci` 会拿到不存在的可选依赖，装出来的依赖树和发布者
  实跑的不是同一棵。peer 依赖还有 30+ 个 `@deepseek-ai/dsh-*`、optional 里带 `sharp`
  原生模块，每次 rc 升级都要重算 `npmDepsHash`。所以 store 只管运行时和入口，包留在 profile。
- **已知 skew**：`dsh --profile dsh-tui --dump-config` 会警告 `tool-ralph`、
  `tool-subagent-list-agents` 两个 patch 条目找不到——它们是 0.3.0 才有的工具行，
  0.2.2-rc.3 里不存在，跳过即可，TUI 照常启动。
- **`doctor` 里 pnpm 那行可能是 ✗**：dsh 自带 pnpm 11.27.0，但只在它自己的进程 PATH
  里；启动器探测的是外层 PATH。所以裸 shell 下 `doctor` 会报 `pnpm: not found`，
  实际不影响：装/升 profile 走的是 `dsh plugin`（用它自带的 pnpm），我测过 PATH 里
  没有 pnpm 也能 bootstrap。只有 `/update` 迁移「全局启动器」那一步才真需要外层 pnpm
  ——而我们本来就没装全局启动器。

日常命令补充：

```bash
nix run .#dsh-tui                # 不装 profile 也能用（内部会 bootstrap）
dsh-tui doctor                   # dsh / pnpm / profile / 凭据 自检
dsh-tui version                  # 启动器与 profile 版本
dsh plugin --profile dsh-tui add -w @deepseek-harness-tui/dsh-tui@0.21.3
```

## 迁移记录（2026-12-20）

原来 `~/.nix-profile` 里是两条手装条目，现在合并成一条：

```
改造前: deepseek-harness + fcitx5-rime（各自 path/git+file 安装）
改造后: nixfiles → /nix/store/…-dok4ever-env（bin/dsh、lib/fcitx5/librime.so、share/fcitx5/addon/rime.conf 都在）
```

踩过的坑：**不能先装新条目再删旧的**。两条都提供 `bin/dsh` 时，`nix profile install` 会报文件冲突并提示 `--priority`；此时若顺手 `profile remove` 旧条目，profile 会变空（`dsh: command not found`）。正确顺序是先删旧条目再 `nix profile add`，或者用 `--priority` 明确让新的赢。

回滚：

```bash
nix profile rollback          # 回到上一个 profile 代（历史见 nix profile history）
nix profile list              # 确认条目
```

改完配置后重新应用：

```bash
nix profile upgrade nixfiles              # 重建并替换同名条目
```

`nix profile install` 对已存在的条目只会报 `'nixfiles' is already added` 然后什么都不做，
要更新得用 `upgrade`（2026-12 实测）。另外 `path:~/nix/nixfiles` 里的 `~` 不会被展开，
要写 `path:$HOME/nix/nixfiles` 或绝对路径。

注意 flake 在 git 仓库里时，**未提交的改动不会进入构建**（`nix build` 只看已跟踪文件），所以改完先 commit 再 install/switch。

## 镜像选择（本机 2026-12-20 实测）

`--dry-run` 不需要 root，正式写入才需要 sudo：

```bash
nix run .#switch-nix-mirror -- --dry-run
sudo nix run .#switch-nix-mirror -- --mirror https://mirrors.tuna.tsinghua.edu.cn/nix-channels/store
```

| 镜像 | narinfo 命中率* | 单 nar 下载速度 | `nix-cache-info` 延迟 |
| --- | --- | --- | --- |
| TUNA | 34.5% | 9.3 MB/s | 0.17 s |
| NJU | 32.8% | — | 0.18 s |
| CERNET | 8.6% | 4.1 MB/s | 0.26 s |
| USTC | 8.6% | — | 0.16 s |
| cache.nixos.org | 100%（基准） | 1.5 MB/s | 0.31 s |

\* 从 58 个官方缓存里确实存在的 aarch64 store path 抽样。镜像对大版本新包（nixpkgs 27.05pre）同步滞后，所以配置里保留 `https://cache.nixos.org/` 兜底。

## 杂项

- `nix build -L` 无输出 = 缓存命中，`exit 0` 即成功；想看路径加 `--print-out-paths`。
- `/etc/nixos` 是 NixOS 的东西，这台机器没有也不需要。
- 本仓库只管「装了什么 + 系统 nix.conf」；dotfiles 和 Omarchy 的系统配置不在范围内。

## 为什么不依赖 ~/nix 下另外两个目录

`~/nix/deepseek-harness` 和 `~/nix/fcitx5-rime` 是早先为 `nix profile install` 建的**薄壳 flake**（目录里只有 flake.nix / flake.lock / README，没有源码）。现在两者已经内联进本仓库：

- dsh 来自 `nixpkgs-dsh`（nixos-26.11 tarball 输入）里的 `pkgs.deepseek-harness`
- fcitx5-rime 来自 `nixpkgs`（25.11）里的 `pkgs.fcitx5-rime`

内联后构建结果**逐字节相同**（`/nix/store/lj0jkvd…-dok4ever-env`、`dsh` 仍是 `/nix/store/q0f4…-deepseek-harness-0.2.2-rc.3`），没有触发任何重编。所以那两个目录对构建已无用处，确认不需要后可以直接删除：

```bash
rm -rf ~/nix/deepseek-harness ~/nix/fcitx5-rime   # 只丢掉两个壳 flake 的 2 个 commit
```

注意：`github:` 形式的 nixpkgs 输入在本机可能撞 GitHub API 限流（HTTP 403），所以 dsh 那条用 tarball URL。

## 工具与默认 shell（2026-12-20）

`packages.default` 现在包含：`dsh`、`fcitx5-rime`、`git`、`zsh`、`yazi`。

- **git**：`~/.nix-profile/bin` 在 `PATH` 里位于 `/usr/bin` 之前，所以 `git` 默认就是 flake 装的版本（`type -a git` 可以看到两条，第二条是系统的）。`sudo git` 仍用 `/usr/bin/git`，这是正常的。
- **zsh**：配置在 `~/.zshenv`（所有 zsh 都读，负责把 Omarchy 环境和 Nix profile 补进 `PATH`）和 `~/.zshrc`（补全、历史、别名、`y` 包装函数）。
- **默认登录 shell** 需要 root（`chsh` + `/etc/shells`），在终端里执行一次：

  ```bash
  nix run ~/nix/nixfiles#set-default-shell     # 非 root 会自动 exec sudo，指纹/密码在终端里认证
  # 等价写法：sudo bash /home/dok4ever/nix/nixfiles/scripts/set-default-shell.sh
  ```

  脚本自己会在需要时提权，所以**不要用 `sudo nix run ...`**：`sudo` 会重置 `PATH`（`secure_path` 里没有 `/nix`），会报 `sudo: nix: command not found`；即使写全路径，root 的 `/etc/nix/nix.conf` 也没开 `experimental-features`。所以这一步做成纯 bash 脚本。

  它会：把 `/home/dok4ever/.nix-profile/bin/zsh` 追加进 `/etc/shells`（已存在则跳过）→ `chsh -s` 该路径。先预览：`bash scripts/set-default-shell.sh --dry-run`（不需要 root）。验证：

  ```bash
  getent passwd dok4ever | cut -d: -f7      # 应输出 /home/dok4ever/.nix-profile/bin/zsh
  zsh -l -c 'command -v git zsh yazi'       # 三个都应指向 ~/.nix-profile/bin
  ```

  想改回：`chsh -s /bin/bash`。

## 点文件与 starship

`home/` 下是受管的点文件，`scripts/link-dotfiles.sh` 把它们符号链接到 `$HOME`（已存在的普通文件会先备份成 `*.bak.<时间戳>`）：

```
home/zshenv  →  ~/.zshenv          所有 zsh 都读：Omarchy 环境 + Nix profile 优先
home/zshrc   →  ~/.zshrc           交互式：补全、历史、别名、starship、yazi 的 y()
home/kitty/  →  ~/.config/kitty/   kitty 的字体与快捷键等（目录整体链接）
```

用法（在仓库目录里执行，链接的是仓库里的**可变文件**，不是 store 副本，所以改完立即生效）：

```bash
cd ~/nix/nixfiles
nix run .#link-dotfiles          # 加 -- --dry-run 预览
```

之后的改法就是「直接编辑」：`~/.zshrc` 本身就是仓库里的 `home/zshrc`，改完 `git diff` / `git commit` 即可，不用重新 install。

**kitty（字体大小等）**：`~/.config/kitty` 现在是指向 `home/kitty/` 的符号链接，`kitty.conf` 里：

```conf
include ~/.local/state/omarchy/current/theme/kitty.conf   # Omarchy 主题（只管颜色），必须最前
font_family OpenMono Nerd
font_size 12.0                                            # 值随你改
map --allow-fallback=shifted,ascii kitty_mod+t new_tab_with_cwd
```

`new_tab_with_cwd` 一行让新 tab 落在当前 tab 的目录里。kitty 默认的 `new_tab` 不带 `--cwd`，新 tab 会回 home / 启动目录，所以必须换成 `new_tab_with_cwd`；它依赖 shell integration 上报的 OSC 7（Omarchy 的 `shell_integration no-cursor` 只是不改光标形状，上报仍然开着），拿不到上报时才退回启动目录。

改大小就是改 `home/kitty/kitty.conf` 这一行 → 存盘即生效（kitty 的 `auto_reload_config` 默认 0.1s 去抖自动重读，也可以 `ctrl+shift+f5`）。改完提交，之后换机器 `nix run .#link-dotfiles` 就带过去了。

不装 home-manager 的原因：本机是 Arch + pacman 的 kitty，`programs.kitty.font.size` 是 home-manager 模块（NixOS 那套），要引得单独引一个 home-manager 来接管 `~/.config`，跟这里 `home/` + 链接的做法重复且互相打架。kitty 的配置本来就是纯文本，让 flake 管「文件在哪」，比让 Nix 生成「文件内容」更省事——还能直接编辑、即时生效。优先级（kitty 是「后读到的赢」）：`/etc/xdg/kitty/kitty.conf`（Omarchy 默认 `font_size 9.0`）→ `~/.config/kitty/kitty.conf`（即本文件）→ 命令行 `kitty -o key=value`。前两层里本文件必赢，`include` 是就地展开的，所以主题的色值只会被写在它后面的行覆盖；只有 `-o` 能压过它，而 Omarchy 启动 kitty 只传 `--working-directory`，没有 `-o`，所以本文件实际就是最高。
一个坑：`omarchy-refresh-config kitty/kitty.conf` 会 `cp -f` 写穿这个符号链接，把 Omarchy 模板塞进仓库文件；真按了就用 `git checkout -- home/kitty/kitty.conf` 还原。临时改大小用 `ctrl+shift+plus` / `ctrl+shift+minus`，不必动配置。

**starship**：来自 `pkgsDsh.starship`（nixpkgs 26.11，1.28.0）——用 26.11 是因为 25.11 里还是 1.24.2，和你原来的系统版 1.28.1 差得远。它在 `~/.nix-profile/bin`，优先于 `/usr/bin/starship`（pacman 装的 1.28.1，可以留着也可以 `sudo pacman -Rns starship`）。`~/.config/starship.toml` 保持原样，不受影响。

`~/.zshrc` 里对 `TERM=dumb` 做了保护：那种终端下回退到内置提示符，避免 starship 刷 `[ERROR] Under a 'dumb' terminal`。

## 补全

zsh 来自 flake，编译进二进制的 `fpath` 只有它自己的 functions 目录，**不含** Arch 的
`/usr/share/zsh/site-functions`（pacman/yay/systemctl/docker/podman/uv/tldr 都在这儿），
也不含 `~/.nix-profile/share/zsh/site-functions`（mise/atuin/starship/bat/fd…）。
所以 `~/.zshrc` 在 `compinit` 之前手动补了四条：

| 路径 | 提供什么 |
| --- | --- |
| `~/.nix-profile/share/zsh/site-functions` | flake 装的工具自带补全 |
| `/usr/share/zsh/site-functions` | Arch 包（pacman/systemd/docker/podman/uv/tldr…） |
| `$(dirname $(dirname $(command -v nix)))/share/zsh/site-functions` | `nix` 本体（在 store 里，不在 profile） |
| `~/.local/share/sheldon/repos/.../zsh-completions/src` | sheldon 的 zsh-completions 仓库 |

补上后 `_comps` 从 1724 → 2205。在这之上再加两层：

- **fzf-tab**：Tab 不再刷老式列表，而是弹 fzf 菜单（按分组显示、模糊过滤、`<`/`>` 切组，
  `cd` 用 eza 预览、普通文件用 bat 预览）。它要求 `compinit` 先跑，所以 `.zshrc` 里
  compinit 排在 sheldon 之前，zsh-completions 的 fpath 由上面第四条手动补。
- **carapace**：zsh 没有补全的命令（kubectl/helm/gh/cargo/rustup/bun/terraform/aws…）由它兜底。
  它的 zsh 桥会把几百个命令全 `compdef` 一遍，所以 `.zshrc` 先快照 `_comps`、源完再还原，
  保证 `_git`/`_pacman`/`_systemctl` 这些更强的实现不被盖掉。`_comps` 因此到 2882，
  启动多约 15ms（整机仍在 100ms 内）。

一个坑：`fzf --zsh` 会把 `^I` 绑成 `fzf-completion`，把 fzf-tab 顶掉。`.zshrc` 里
source 完 fzf 之后又显式 `bindkey '^I' fzf-tab-complete` 抢了回来。

## zsh 插件（sheldon）

- 二进制：`pkgs.sheldon` 0.8.5（flake 里），`~/.nix-profile/bin/sheldon`
- 清单：`home/sheldon/plugins.toml` → `~/.config/sheldon/plugins.toml`（目录级符号链接）
- 锁定：`home/sheldon/plugins.lock` → `~/.local/share/sheldon/plugins.lock`（sheldon 默认把 lock 放数据目录，这里链接回仓库才能进 git）
- 启用：`~/.zshrc` 里 `eval "$(sheldon source)"`，放在 starship 之前

当前三个插件（顺序即加载顺序）：`zsh-completions` → `zsh-autosuggestions` → `zsh-syntax-highlighting`（高亮必须最后）。

加/改插件：

```bash
$EDITOR ~/.config/sheldon/plugins.toml    # 就是仓库里的 home/sheldon/plugins.toml
sheldon lock --update                      # 拉取并更新 plugins.lock
cd ~/nix/nixfiles && git add -A && git commit -m 'sheldon: 加 xxx 插件'
```

插件源码克隆在 `~/.local/share/sheldon/repos/`（不进 git，`sheldon lock --update` 会重建）。

验证：`zsh -ilc 'typeset -f _zsh_highlight >/dev/null && echo ok'`。

## zsh 里的工具集成（不属于 sheldon 插件，但缺了会明显别扭）

`~/.zshrc` 后半段的顺序是：**compinit → sheldon（fzf-tab/高亮）→ carapace → zoxide → mise → 键位 → starship**。

| 集成 | 作用 |
| --- | --- |
| `zoxide init zsh` | `z <关键字>` 跳目录、`zi` 交互选择（bash 里 Omarchy 已带，zsh 需自己接） |
| `mise activate zsh` | 按目录切换工具版本；`MISE_SHELL=zsh` 可验证 |
| `history-substring-search` 键位 | `↑`/`↓` 按已输入前缀搜历史；emacs 下 `Ctrl-P/N`，vicmd 下 `k/j` |
| `you-should-use` | 敲完整命令时提示「你有这个别名」 |
| `direnv hook zsh` | 进入目录自动加载 `.envrc`（配合 `direnv allow`） |
| `atuin init zsh` | 历史数据库，`Ctrl-R` 变成 atuin 搜索（`↑` 仍是 substring search） |
| `fzf --zsh` | `^T` 用 fd 选文件并带 bat 预览、`Alt-C` 跳目录；`^R` 显式重绑回 atuin |
| `fzf-tab` | Tab 弹 fzf 菜单（分组、模糊、预览），并把 `^I` 从 fzf 的 `fzf-completion` 抢回来 |
| `carapace` | 给 zsh 没有补全的命令兜底（kubectl/helm/gh/cargo…），不覆盖已有的补全 |

sheldon 当前插件（顺序即加载顺序）：`zsh-completions` → `zsh-autosuggestions` → `zsh-history-substring-search` → `zsh-you-should-use` → `fzf-tab` → `zsh-syntax-highlighting`。

**顺序是关键**：`fzf-tab` 必须在 `compinit` 之后加载，所以 `~/.zshrc` 先手动把 zsh-completions
的 `src` 和几处 site-functions 补进 `fpath`，再 `compinit`，最后才 `sheldon source`；
`zsh-syntax-highlighting` 仍是最后一个。想临时关掉 fzf-tab：注释掉 `plugins.toml` 里那一节
再 `sheldon lock`（`^I` 会退回 fzf 的 `fzf-completion`）。

## 安装原则

**所有命令行工具都来自 flake，不用 pacman / yay。** `~/.nix-profile/bin` 在 `PATH` 里先于 `/usr/bin`，同名系统包即使还在也不受影响。

flake 提供的：`dsh`、`fcitx5-rime`、`git`、`zsh`、`yazi`、`emacs`(31.1 pgtk)、`starship`、`sheldon`、`direnv`、`atuin`、`fzf`、`carapace`、`zoxide`、`mise`、`eza`、`bat`、`fd`、`rg`，外加 **emacs-config 的工具链**：`clang-tools`(clangd/clang-format/clang-tidy)、`pandoc`、`texlive`(scheme-basic + dvisvgm，合并成一棵树)、`pyright`、`mu`(1.12.13)、`isync`(mbsync)、`msmtp`，以及 **treesit 语法库**（c/cpp/python/bash/json/yaml/markdown/cmake/toml/js/ts/dockerfile，落在 `~/.nix-profile/lib/libtree-sitter-*.so`）。

版本选择：除 `fcitx5-rime`（留 25.11，换频道会重编整条链）和 `sheldon`（两频道同为 0.8.5，省一次 Rust 构建）外，其余都取 **26.11** 频道，最接近 Arch 系统包。少数包 nixpkgs 略滞后于 Arch（如 `zoxide` 0.10.0 vs 0.11.0、`rg` 15.2.0 vs 16.0.0、`bat` 0.26.1 vs 0.27.0、`mise` 2026.10 vs 2026.12），需要更新的可以加 overlay 或直接用上游 flake。


## Emacs

`pkgsDsh.emacs-pgtk` 31.1（Wayland 原生，Hyprland 下比 gtk3 版更合适）。`emacs` / `emacsclient` 都在 `~/.nix-profile/bin`，`~/.nix-profile/share/applications/emacs.desktop` 让它出现在应用启动器里。

**守护进程已启用**（2026-12-20）：`emacs.service` 被 enable 到 `default.target`，登录即启动，开机自启；实测常驻内存约 36 MB。

```bash
nix run .#enable-emacs-daemon      # 幂等：链接单元 → daemon-reload → enable --now
systemctl --user status emacs      # 看状态
systemctl --user disable --now emacs   # 不想要了
```

用的时候：`emacsclient -c -a emacs 文件`（`-a emacs` 表示守护进程没起时自动拉起）。改完 `init.el` 用 `M-x restart-emacs` 或 `systemctl --user restart emacs` 生效。

配置目录是 `~/.config/emacs`（emacs-config 仓库），但 **Emacs 只要看到 `~/.emacs.d` 存在就优先用它**（31.1 实测：两个都在时 `user-emacs-directory` 是 `~/.emacs.d`）。所以：`~/.emacs.d` 别留，脚本还会写一份 drop-in 把 daemon 的 `--init-directory` 钉死：

```bash
cat ~/.config/systemd/user/emacs.service.d/10-init-directory.conf
# [Service]
# ExecStart=
# ExecStart=%h/.nix-profile/bin/emacs --init-directory=%h/.config/emacs --fg-daemon
```

注意：单元文件是指向 `~/.nix-profile/share/systemd/user/emacs.service` 的符号链接，`nix profile upgrade` 换了 emacs 版本后要 `systemctl --user daemon-reload` 一次。
