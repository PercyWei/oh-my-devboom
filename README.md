# oh-my-devboom

面向 Linux 服务器、Docker 容器和 macOS 的个人开发环境初始化工具。

使用 Bash 编写，无需预装 Python 或 Node.js。支持按需安装、重复执行和配置备份；配置以普通文件部署，安装后可独立于源码仓库使用。

[快速开始](#快速开始) · [安装内容](#安装内容) · [按需安装](#按需安装) · [配置与更新](#配置与更新) · [网络与代理](#网络与代理) · [常见问题](#常见问题) · [项目维护](#项目维护)

## 快速开始

需要 **Bash 3.2+ 和 Git**。macOS 请先运行 `xcode-select --install`，完成 Command Line Tools 安装。

**1. 获取仓库，准备个人安装配置。**

```bash
git clone https://github.com/PercyWei/oh-my-devboom.git
cd oh-my-devboom
cp config/default.conf config/local.conf
```

编辑 `config/local.conf`，选择需要的模块和工具。该文件已被 Git 忽略。

默认使用当前网络，已有的 `https_proxy` 等环境变量会沿用。Linux 和 macOS 都可以使用自己的代理。Linux 也可以选择由安装入口托管的 Clash。详见[网络与代理](#网络与代理)。

**2. 运行安装，查看结果摘要。**

```bash
bash bootstrap.sh --config config/local.conf
```

安装器读取配置文件并应用命令行选项，检测环境后展示安装计划。交互终端的全屏首页支持核对清单、调整选择和确认上游下载授权。需要提权时，确认计划后会尝试验证 sudo。

支持全屏显示的终端会按模块分页展示进度、检查项和最近的命令输出。安装结束后回到普通终端并显示摘要和日志路径。退出码为 `0` 时仍可能有未完成项，请查看摘要。

请以实际使用环境的账户运行；`sudo bash bootstrap.sh` 会配置 root 账户。

**3. 加载 Zsh 配置。**

```bash
exec zsh
```

`shell` 模块修改的默认登录 Shell 在重新登录后生效。Powerlevel10k 图标需要终端使用 Nerd Font v3，例如 [MesloLGS NF](https://github.com/romkatv/powerlevel10k#fonts)。

## 安装内容

默认启用下表中除 Clash 外的模块及全部工具，可逐项调整。[默认配置](config/default.conf)

| 模块 | 职责 |
| --- | --- |
| `clash` | 可选。安装或复用 clashctl、Mihomo 和 yq，在 Linux 安装期间提供代理 |
| `base` | 安装 git、curl、wget、vim、unzip、zsh |
| `homebrew` | 安装或复用 Homebrew，准备命令搜索路径 |
| `antidote` | 安装插件管理器，初始化清单并预下载插件 |
| `powerlevel10k` | 安装主题和配套 gitstatusd |
| `tools` | 安装所选开发工具 |
| `dotfiles` | 部署所选 Shell/Git 配置及已就绪组件的接入片段 |
| `shell` | 将当前账户的默认登录 Shell 设为 Zsh，可选 SSH 登录兜底 |

| 工具选择名 | 命令 | 用途 |
| --- | --- | --- |
| `uv` | `uv` | Python 环境与依赖管理 |
| `fzf` | `fzf` | 模糊查找、补全及 Ctrl-R / Ctrl-T / Alt-C 快捷键 |
| `rg` | `rg` | ripgrep 内容搜索 |
| `bat` | `bat` | 文件预览与语法高亮 |
| `eza` | `eza`、`ll`、`la` | 增强文件列表 |
| `tree` | `tree` | 树状显示目录结构 |
| `zoxide` | `zoxide`、`z`、`zi` | 按使用记录跳转目录 |
| `zellij` | `zellij`、`zj` | 终端分屏、标签页与持久会话 |
| `nvtop` | `nvtop` | GPU 监控，需驱动和设备访问权限 |
| `jq` | `jq` | JSON 筛选与转换 |
| `yq` | `yq` | 使用 Mike Farah yq v4 筛选与转换 YAML |
| `fd` | `fd` | 按文件名、类型等查找文件 |
| `gh` | `gh` | GitHub 仓库、Issue 和 Pull Request 管理 |
| [`modelscope-hub`](https://github.com/modelscope/modelscope_hub) | `ms-hub`、`modelscope` | ModelScope 模型、数据集等 Hub 资源管理 |
| [`huggingface-hub`](https://huggingface.co/docs/huggingface_hub/guides/cli) | `hf` | Hugging Face 模型、数据集和仓库管理 |

工具的别名、补全和快捷键由 `dotfiles` 接入。Debian/Ubuntu 的 `batcat`、`fdfind` 会按需提供为 `bat`、`fd` 别名。启用 `bat` 配置片段时，若有 `col` 且 `MANPAGER` 为空，`man` 页面会通过 `bat` 或 `batcat` 显示并高亮。NVTOP 在容器中需要暴露 GPU，macOS 仅支持 Apple GPU。

| 环境 | 软件来源与条件 |
| --- | --- |
| Linux | 支持 `apt-get`、`dnf`、`yum`、`pacman`、`zypper`、`apk`；系统包安装需要 root 或 sudo |
| macOS | 使用 Homebrew；需要普通用户和 Command Line Tools |

root 跳过 Homebrew，Linux 容器不新装 Homebrew。安装和 Zsh 初始化都优先使用 PATH 中的 `brew`，也会搜索标准目录和 `~/.linuxbrew`。Linux 普通用户可设置 `homebrew_user_prefix = true`，在有 glibc 和编译工具的宿主机上将 Homebrew 安装到 `~/.linuxbrew`。安装无需 sudo，保留已有路径。部分软件包可能需要从源码编译。

常规软件包按包管理器批量安装，批量安装失败时逐个重试。安装后逐项确认命令路径。`gh` 和 `eza` 在 Linux 上依次尝试系统包管理器、可用的 Homebrew 和固定发布包。发布包适用于 x86_64 和 aarch64，其中 `eza` 的 aarch64 包需要 glibc。

`yq` 优先使用可用的 Homebrew。Linux 上也可复用 Clash 已校验的 yq，或使用相同固定版本和校验值的发布包。macOS 的固定发布包随仓库中对应的 yq 版本提供。直接下载的 Zellij、yq、gh 和 eza 会在部署前校验 SHA-256，并执行 `--version` 检查。

### Hub 工具

两个 Hub 工具通过 `uv tool install` 安装到隔离环境，命令位于 `~/.local/bin`。选择任一项会自动补齐 uv；优先复用 Python ≥3.10，缺失时由 uv 下载。Python 项目使用的 SDK 仍需在项目环境中声明和安装。

完成 `dotfiles` 部署并运行 `exec zsh` 后，再按需登录：

```bash
ms-hub login
hf auth login
```

Hub 工具升级使用 `uv tool upgrade modelscope-hub huggingface-hub`。GitHub CLI 使用前运行 `gh auth login`，可通过原包管理器或上游发布包升级。安装来源见[官方说明](https://github.com/cli/cli/blob/trunk/docs/install_linux.md)。

## 按需安装

### 选择模块、工具和配置

| 参数 | 选择对象 | 使用条件 |
| --- | --- | --- |
| `--modules LIST` | 功能模块 | 覆盖配置文件中的模块选择，`none` 可从空清单开始 |
| `--tools LIST` | 开发工具 | 配合 `tools` 模块使用 |
| `--dotfiles LIST` | 配置组件 | 必须启用 `dotfiles` 模块，默认选择全部组件 |
| `--mirror-profile PROFILE` | 镜像配置 | `direct` 使用上游，`cn` 启用国内镜像 |
| `--allow-remote` / `--skip-remote` | 上游下载授权 | 覆盖配置文件的授权设置，分别允许或跳过需要授权的步骤 |
| `--proxy-mode MODE` | 安装期间的代理 | `none`（默认）、`env`、`custom`、`clash` |
| `--clash-config FILE` | Clash 配置 | 本地 YAML 的绝对路径 |
| `--proxy-url URL` | 代理地址 | 支持 `http://`、`https://`、`socks5://`、`socks5h://` |
| `--proxy-start CMD` | 自定义启动命令 | 作为一个参数传入，通常可直接选用 `custom` 模式 |
| `--proxy-stop CMD` | 自定义关闭命令 | 可选，退出或启动失败回滚时执行 |
| `--proxy-on-failure POLICY` | 代理未就绪时的行为 | `continue`（默认）继续后续模块，`fail` 停止安装并返回退出码 1 |
| `--status` | 当前状态 | 只读检查所选模块及其工具和配置 |
| `--dry-run` | 安装演练 | 根据当前环境和所选配置，只读预览安装、复用、部署和跳过等操作 |

模块、工具和配置组件接受逗号分隔的名称或 `all`。工具安装与配置部署分别选择，`dotfiles` 可接入已安装的工具。

`--status` 和 `--dry-run` 可以与 `--config` 和其他选择参数搭配使用。两种模式都不修改系统或文件，即使标准输入不是终端也无需传入 `--non-interactive`。演练会按当前模式和下载授权显示是否需要确认。

```bash
# 仅安装 jq 和 fd
bash bootstrap.sh --non-interactive --modules tools --tools jq,fd

# 安装两个 Hub 工具并接入配置
bash bootstrap.sh --non-interactive --modules tools,dotfiles --tools modelscope-hub,huggingface-hub --allow-remote

# 按个人配置非交互安装，并授权所选组件的上游下载
bash bootstrap.sh --config config/local.conf --non-interactive --allow-remote
```

Hub 示例要求已安装 Zsh；全新环境可将模块列表改为 `base,tools,dotfiles`。已有 `.zshrc` 需按冲突策略更新，才能加载对应片段。

> `--non-interactive` 仅关闭输入提示，**不代表授权远程下载**。直接上游下载需设置 `allow_remote=true` 或传入 `--allow-remote`；未授权时交互确认，非交互跳过。包管理器安装、本地配置部署和已有组件复用不受此限制。

全屏确认页会在计划涉及上游下载时显示「授权上游下载」复选框，初值来自配置文件和命令行。按空格切换授权，确认计划时生效。复选框留空时会跳过需要授权的步骤。逐行模式遇到尚未决定的下载授权时，输入 `y` 授权并继续、`s` 跳过，直接回车取消安装。

授权范围包括 clashctl 及 Mihomo/yq、Homebrew/uv 安装器、个人 Linuxbrew 仓库、Antidote 及插件清单中的插件、Powerlevel10k/gitstatusd、Zellij 和 yq 发布包，以及 Linux 的 gh/eza 备用发布包。安装清单会说明授权范围。

### 安装进度与日志

终端至少为 60 列、16 行，且标准错误连接终端时，默认启用全屏。用 `↑`、`↓` 移动高亮行，`←`、`→` 翻页，空格勾选或取消。确认页默认高亮「开始安装」，回车按当前选择开始执行。

- **安装前**，可以直接在确认页勾选模块，或移到「调整安装选项」按回车，进入工具、配置组件、镜像和冲突策略的编辑页。在子列表里可逐项勾选，也可移到「全选」或「清空」按空格批量调整。回车逐级提交，回到确认页核对。选择「查看完整计划」可阅读依赖提示和代理配置。所有修改仅对本次安装生效。
- **安装中**，当页底显示编辑提示时，输入 `e` 并回车。当前阶段结束后，可以用相同按键调整后续模块及其工具和配置组件。选择「应用后续计划」使修改生效，也可选择「放弃修改，继续原计划」恢复原来的选择。移除全部后续模块并确认后，安装器进入结果摘要。

CI、`TERM=dumb`、小终端以及 `--plain`、`--verbose` 使用逐行输出。`--non-interactive` 按传入配置直接执行。需要输入密码时，安装器暂时交还终端，完成后恢复进度。

| 参数 | 用途 |
| --- | --- |
| `-v` / `--verbose` | 使用逐行进度并实时显示命令输出 |
| `--plain` | 使用逐行安装进度 |
| `--log-file FILE` | 将安装日志写入指定文件，可与任一显示模式搭配 |

全屏安装的日志默认保存在 `${XDG_CACHE_HOME:-$HOME/.cache}/oh-my-devboom/logs/install-YYYYMMDD-HHMMSS.log`。逐行模式可通过 `--log-file` 保存安装日志。`--status` 和 `--dry-run` 始终只读。

### 安装配置文件

默认读取 `config/default.conf`，个人配置通过 `--config` 显式加载。

| 章节 | 内容 |
| --- | --- |
| `[modules]` | 模块开关，使用 `true` / `false` |
| `[tools]` | 工具开关，仅在 `tools` 模块启用时生效 |
| `[proxy]` | `mode`、`url`、`start_cmd`、`stop_cmd` 和 `on_failure` |
| `[clash]` | `config_file`：可读本地 YAML 的绝对路径 |
| `[options]` | 下载授权、冲突策略、网络来源、个人 Linuxbrew、SSH 登录兜底 |

指定配置文件会完整替代默认配置，未列出的模块和工具关闭。读取时按文本解析，值不加外层引号。命令中的 Bash 引号和变量引用保留到实际执行时。命令行参数优先于配置文件。

| `[options]` 键 | 省略时 | 作用 |
| --- | --- | --- |
| `allow_remote` | `false` | 授权直接上游下载 |
| `conflict` | `skip` | 配置冲突时保留原内容，或使用 `backup` 先备份 |
| `github_proxy` | 空 | GitHub 文件下载和 Git 请求的 HTTPS 加速前缀 |
| `git_timeout` | `600` | Git 下载超时秒数 |
| `mirror_profile` | `direct` | `cn` 为 Homebrew 选用 USTC，为 uv 选用 TUNA 和 npmmirror，为 Linux yq 发布包选用 Gitee |
| `homebrew_user_prefix` | `false` | 设为 `true` 时，Linux 普通用户可在 `~/.linuxbrew` 安装 Homebrew |
| `shell_ssh_fallback` | `false` | 设为 `true` 时，`chsh` 无法完成后尝试配置 SSH 登录兜底 |

完整参数和模块说明：

```bash
bash bootstrap.sh --help
bash bootstrap.sh --list-modules
```

## 配置与更新

### 文件归属与定向更新

配置以普通文件复制到用户目录，安装后不依赖仓库位置。

| 配置 | 默认路径 | 更新方式 |
| --- | --- | --- |
| 基础 Zsh 配置 | `~/.zshrc` | 按 `skip` / `backup` 部署 |
| Zsh 提前初始化（`zshenv`） | `~/.zshenv` | 保留原内容，在文件开头添加交互式 `skip_global_compinit` 设置 |
| 工具接入片段 | `~/.config/oh-my-devboom/zsh/` | 选中且组件就绪时部署 |
| Homebrew 镜像（`homebrew`） | `~/.config/homebrew/brew.env` | `cn` 且普通用户的 `brew` 就绪时按冲突策略部署 |
| uv 镜像（`uv`） | `~/.config/uv/uv.toml` | `cn` 且 `uv` 就绪时按冲突策略部署 |
| 个人 Zsh 覆盖 | `~/.zshrc.local` | 用户自行创建和维护 |
| Antidote 插件清单 | `~/.zsh_plugins.txt` | 缺失时初始化，已有内容保留 |
| Git 通用配置 | `~/.gitconfig` | 按 `skip` / `backup` 部署 |
| Git 个人配置 | `~/.gitconfig.local` | 用户自行创建和维护 |
| Powerlevel10k 个人配置 | `~/.p10k.zsh` | 缺失时初始化，已有内容保留 |

设置 `ZDOTDIR` 时，`.zshrc`、`.zshenv`、`.zshrc.local`、`.zsh_plugins.txt` 和 `.p10k.zsh` 跟随该目录。设置 `XDG_CONFIG_HOME` 时，表中的 `.config` 路径跟随该目录。

```bash
# 只更新两个工具的接入片段
bash bootstrap.sh --non-interactive --modules dotfiles --dotfiles homebrew,huggingface-hub --conflict backup

# 更新全部已就绪组件的项目配置
bash bootstrap.sh --non-interactive --modules dotfiles --conflict backup
```

可选配置组件包括 `zshrc`、`zshenv`、`git`、`homebrew`、`uv`、`clash`、`eza`、`bat`、`fd`、`zellij`、`huggingface-hub`、`fzf`、`zoxide`、`antidote` 和 `powerlevel10k`。其中 `antidote` 包含插件清单初始化和加载片段，`powerlevel10k` 包含个人配置初始化、即时提示和主题加载片段。

默认选择和 `--dotfiles all` 按组件就绪情况部署，仍会按下表迁移已指向普通文件的目标软链接。用 `--dotfiles LIST` 显式选择组件时，安装摘要会列出未就绪组件的跳过原因及处理建议。

已有 `.zshrc` 需要同步加载顺序时，将 `zshrc` 一并选中。

项目配置的冲突处理如下：

| 目标状态 | 处理方式 |
| --- | --- |
| 不存在 | 复制配置 |
| 普通文件内容相同 | 跳过，不产生备份 |
| 内容冲突，`skip` | 保留现有文件 |
| 内容冲突，`backup` | 备份后替换，摘要显示备份路径 |
| 软链接指向普通文件 | 保留当前内容并转换为普通文件，本次不替换为仓库预设 |
| 悬空链接或目录链接 | 按冲突策略处理 |

个人 `.zsh_plugins.txt`、`.p10k.zsh` 只在缺失且组件就绪时初始化，`backup` 也保留已有内容。有效文件软链接会转换为保留内容的普通文件，其他现有路径保持不变。

`.zshenv` 和 Bash 登录配置使用单行增补，保留已有内容并跳过不可读写文件。增补目标、SSH 登录脚本以及镜像配置的部署目标均跳过软链接和非普通文件。若 `.zshenv` 已设置 `skip_global_compinit`，沿用现有设置。新写入的设置仅作用于交互式 Zsh，补全由项目的 `.zshrc` 初始化。

`dotfiles` 不自动删除已有片段；卸载工具后需自行删除对应片段。恢复配置备份时，将摘要中列出的备份文件移回原位置。

### SSH 登录兜底

启用 `shell_ssh_fallback = true` 后，`shell` 模块先尝试 `chsh`。无法完成时，将加载行写入 Bash 会读取的第一个现有文件，按 `~/.bash_profile`、`~/.bash_login`、`~/.profile` 的顺序选择。三个文件都不存在时创建 `~/.profile`。

加载行仅为带终端的交互式 SSH Bash 登录启动 Zsh，并要求 `.zshrc` 可读。脚本使用 `exec zsh -l`，将 `SHELL` 设为该 Zsh 的绝对路径，供 Zellij 等工具继承。远程命令、非交互会话和已切换的会话会跳过该步骤。

### 个人设置与插件

个人 alias 和环境变量写入 `${ZDOTDIR:-$HOME}/.zshrc.local`，在全部工具与主题配置之后加载。影响工具初始化的路径参数应提前设置，例如放在 `.zshenv` 中。

Git 身份写入个人配置：

```bash
git config --file "$HOME/.gitconfig.local" user.name "Your Name"
git config --file "$HOME/.gitconfig.local" user.email "you@example.com"
```

Powerlevel10k 先加载固定主题自带的 lean 模板，再加载个人 `.p10k.zsh`。`p10k configure` 会写入该用户文件；如需采用[仓库的精简预设](config/powerlevel10k/p10k.zsh)，请先手动备份个人文件，再复制到用户配置位置。

Antidote 的[默认清单](config/zsh/zsh_plugins.txt)包含 use-omz、Oh My Zsh Git、补全、自动建议和语法高亮插件。Git 插件提供 `gst`、`gp`、`ga` 等别名。编辑用户 `.zsh_plugins.txt` 后运行 `exec zsh`，Antidote 会按需重建静态加载脚本。

更新未锁定的插件：

```bash
antidote update --bundles
exec zsh
```

带 `pin` 的插件会被更新命令跳过。需要采用仓库的新固定提交时，手动同步用户清单中对应的 `pin`，再运行 `exec zsh`。

<details>
<summary>目录与缓存：哪些文件需要长期保留？</summary>

| 变量 | 默认目录 | 用途 |
| --- | --- | --- |
| `XDG_CONFIG_HOME` | `~/.config` | 工具接入配置 |
| `XDG_DATA_HOME` | `~/.local/share` | 程序资源和长期数据 |
| `XDG_CACHE_HOME` | `~/.cache` | 可重建缓存、下载副本和安装临时文件 |

`$XDG_DATA_HOME/oh-my-devboom/` 保存 Antidote、插件、主题、gitstatusd、fzf 集成脚本和 Shell 历史；同级 `clashctl/` 保存代理程序与配置。`GITSTATUS_CACHE_DIR` 是上游变量名，在本项目中指向数据目录中的 `oh-my-devboom/gitstatus/`；gitstatusd 由 bootstrap 准备，Zsh 启动时不自动补装。

检测到 `hf` 时部署的片段将凭据默认放在 `$XDG_DATA_HOME/huggingface/`，包括 `token` 和 `stored_tokens`。显式 `HF_TOKEN_PATH` 优先，其次沿用显式 `HF_HOME`；模型和其他下载缓存保持上游配置。该设置对加载片段后启动的 CLI/Python 进程生效，见[环境变量说明](https://huggingface.co/docs/huggingface_hub/package_reference/environment_variables)和[认证文件路径定义](https://github.com/huggingface/huggingface_hub/blob/main/src/huggingface_hub/constants.py)。ModelScope 凭据默认位于 `~/.modelscope/credentials/`，见[官方配置说明](https://github.com/modelscope/modelscope_hub#configuration)。

本项目的 `oh-my-devboom/zcompdump`、`oh-my-devboom/plugins.zsh` 和 `p10k-instant-prompt-*.zsh` 可在后续 Zsh 启动时重建。`oh-my-devboom/installer.*` 是安装器副本；Clash、Zellij 的下载解压目录及代理环境交接文件仅在安装期间使用。可清理安装结束后的残留，安装进行中请保留。

**Zellij 的会话和授权记录需要单独保留。** 本项目保留上游行为，固定版本 v0.45.1 的会话恢复数据位于：

| 平台 | 会话恢复目录 |
| --- | --- |
| Linux | `${XDG_CACHE_HOME:-$HOME/.cache}/zellij/contract_version_1/session_info/` |
| macOS | `~/Library/Caches/org.Zellij-Contributors.Zellij/contract_version_1/session_info/` |

同一缓存根目录的 `permissions.kdl` 保存插件授权记录。删除会话数据会失去对应恢复记录，删除授权记录后需重新授权。详见[会话恢复说明](https://zellij.dev/documentation/session-resurrection.html)和[固定版本路径定义](https://github.com/zellij-org/zellij/blob/v0.45.1/zellij-utils/src/consts.rs)。

</details>

<details>
<summary>已有环境迁移：模块名、插件加载及数据目录</summary>

**旧模块名。** 将个人安装配置中 `[modules]` 下的 `zsh` 或 `zsh_plugins` 改为 `antidote`。

**切换到 Antidote 原生加载。** 更新基础配置与相关片段，再重启 Zsh；用户插件清单会保留。

```bash
bash bootstrap.sh --non-interactive --modules dotfiles --dotfiles zshrc,antidote,fzf,zoxide --conflict backup
exec zsh
```

**gitstatusd 目录。** 若已有程序位于缓存目录，重新安装到数据目录并更新加载配置：

```bash
bash bootstrap.sh --non-interactive --modules powerlevel10k,dotfiles --dotfiles zshrc,powerlevel10k --allow-remote --conflict backup
exec zsh
```

确认正常后，可自行删除旧的 `${XDG_CACHE_HOME:-$HOME/.cache}/oh-my-devboom/gitstatus/`。个人 `.p10k.zsh` 会保留。

**Hugging Face 凭据目录。** 确认 `hf` 可用，更新配置并重新登录：

```bash
bash bootstrap.sh --non-interactive --modules dotfiles --dotfiles zshrc,huggingface-hub --conflict backup
exec zsh
hf auth login
```

需要保留多个已保存凭据时，将旧目录的 `token`、`stored_tokens` 一起迁移到新目录并保留原权限。确认认证正常后再清理旧副本。

</details>

## 网络与代理

| `[proxy] mode` | 安装期间的行为 |
| --- | --- |
| `none`（默认） | 使用当前网络。若已设置大小写任一 HTTP、HTTPS 或 ALL 代理变量，则沿用该代理，并在 sudo 调用时转交已设置的代理变量。 |
| `env` | 使用 `url` 设置上述六个变量。留空时使用已有的代理环境变量。 |
| `custom` | 在子 Bash 中执行 `start_cmd`，接收上述六个变量及 `no_proxy`、`NO_PROXY` 中的非空值。八项均为空时使用 `url`。可用该模式启动现有代理或加载其 Shell 配置。 |
| `clash` | 启用 Linux 的托管 Clash 模块。macOS 跳过此模块。 |

例如，使用已有的本地代理服务可以运行 `bash bootstrap.sh --proxy-url http://127.0.0.1:7890`。需要启动服务时，可以在个人配置中填写实际命令。

```ini
[proxy]
mode = custom
url = http://127.0.0.1:7890
start_cmd = "$HOME/bin/proxy-start"
stop_cmd = "$HOME/bin/proxy-stop"
on_failure = continue
```

确认前可在完整计划中查看代理启动和关闭命令的原文。`--status` 和 `--dry-run` 仅读取配置，启动、关闭和联网探测都在实际安装时执行。`env` 和 `custom` 使用 curl 检查对 GitHub 的连通性，缺少 curl 时提示并跳过探测。

`on_failure = continue` 会在代理启动或探测失败时恢复原有环境，继续安装后续模块。仅代理准备失败时，安装可以返回 0，摘要仍列出失败项。需要强制代理时设置 `on_failure = fail`。自定义代理的 `stop_cmd` 在正常退出、可捕获的中断和启动失败回滚时执行。关闭命令失败会报告错误；留空会保持已启动的代理，摘要会提醒手动关闭。

无代理时，安装清单会列出可能需要访问海外站点的所选组件。实际下载失败的项目会附带代理建议，其他本地配置和系统包仍继续。若整轮都未使用代理，摘要会汇总下载失败项，并给出保留本次选项的重试命令。

### Linux 托管 Clash

选择 `--proxy-mode clash` 或 `--modules clash,base,tools`，并在个人配置中填写 YAML 路径。已有配置中的 `[modules] clash = true` 同样会选用 Clash，即使 `[proxy] mode` 留在默认的 `none`。显式传入 `--proxy-mode none`、`env` 或 `custom` 可以覆盖这个模块开关。配置文件中的 `clash = true` 与 `mode = env` 或 `custom` 互斥。

```ini
[clash]
config_file = /absolute/path/to/clash.yaml
```

Linux Clash 模块使用 [clashctl](https://github.com/nelvko/clashctl)，要求 Bash 4+，安装在 `${XDG_DATA_HOME:-$HOME/.local/share}/clashctl`。

安装期间的流程为：**导入本地 YAML → 启动代理并检查联网 → 执行后续安装 → 关闭内核**。报错退出或可捕获的中断也会触发关闭，程序与配置保留。

部署 Clash 配置片段后，可手动使用：

```bash
clashctl on
clashctl off --stop
clashctl status
```

| 下载对象 | 来源与固定方式 |
| --- | --- |
| clashctl 源码 | [Gitee 镜像](https://gitee.com/back_door/clashctl)，固定提交 `e38d643`，校验 SHA-256 |
| Mihomo / yq | [Gitee 组件发布包](https://gitee.com/back_door/clashctl/releases/tag/mihomo-v1.19.33-yq-v4.54.1)，固定 v1.19.33 / v4.54.1，校验 SHA-256；支持 Linux x86_64/aarch64 |
| Antidote、默认插件、主题和直接下载的发布包 | 固定版本、提交及发布包 SHA-256 见 [config/pins.env](config/pins.env)，默认插件提交见[插件清单](config/zsh/zsh_plugins.txt) |
| Homebrew / uv 安装器 | 随上游更新，执行前展示来源和下载脚本路径 |

已有完整 clashctl 安装会复用；首次安装使用已校验归档并跳过 GitHub 版本查询，系统依赖仍走发行版源。

默认配置对项目直接发起的 GitHub 文件下载和 Git 请求使用 `https://ghfast.top/`，可通过 `[options] github_proxy` 修改或置空。Git 加速需要 Git 2.31+。`env`、`custom` 或 Clash 代理就绪后，本轮停用该前缀。`astral.sh` 等非 GitHub 站点仍使用当前网络或代理。

包管理器、上游安装器和 uv 内部下载不受该前缀改写。`mirror_profile = cn`（或 `--mirror-profile cn`）为 Homebrew 使用 USTC，并为 Hub 工具安装使用 TUNA 的 PyPI 和 npmmirror 的 Python 归档。选中 `uv` 配置组件可将镜像保存到用户级 `uv.toml`，保留项目 `pyproject.toml` 中 `[tool.uv]` 的优先级。安装流程不设置 `UV_CONFIG_FILE`。切换到 `direct` 后，已部署的 `brew.env` 和 `uv.toml` 仍是对应工具的用户配置，可按需自行编辑。

日常 Antidote 下载与更新使用当时的网络环境。安装配置中的 `github_proxy`、`git_timeout` 和下载授权仅作用于 bootstrap。

## 常见问题

<details>
<summary>安装后为什么仍然是 Bash？</summary>

当前终端需要运行 `exec zsh`。默认登录 Shell 的变更在重新登录后生效；容器平台若固定启动 `bash`，还需调整终端启动命令。若配置未生效，查看摘要中 Zsh、插件、主题及 `dotfiles` 的完成情况。

</details>

<details>
<summary>可以重复执行吗？如何升级？</summary>

可以。已有工具按模块规则复用，升级使用原包管理器或上游提供的方式。更新仓库预设后，通过 `--dotfiles` 部署所需配置；个人插件清单和主题配置自行维护。仓库固定版本的调整见[项目维护](#项目维护)。

</details>

<details>
<summary>fzf 已安装，但快捷键不可用？</summary>

外部升级或更换 fzf 后，刷新集成脚本并接入配置：

```bash
bash bootstrap.sh --non-interactive --modules tools,dotfiles --tools fzf --dotfiles zshrc,fzf
```

旧 Debian/Ubuntu 的脚本从匹配版本的 APT 包提取；若软件源不再提供该版本，先升级 fzf。已有 `.zshrc` 仍按 `skip` / `backup` 处理。

</details>

<details>
<summary>下载失败或摘要中有跳过项？</summary>

按摘要中的原因处理，再使用附带的重试命令。Git 下载默认限时 600 秒，可调整 `[options] git_timeout`，并检查网络与代理。可通过 `--log-file install.log` 保存日志供排查。

</details>

## 项目维护

```text
bootstrap.sh             # 安装入口
modules/                 # 功能模块
lib/                     # 系统检测、下载、包管理、配置部署与安装进度
config/                  # 安装配置和程序配置
config/pins.env           # 固定版本、提交与发布包 SHA-256
scripts/update-pins.sh   # 固定版本维护
scripts/update-clash.sh  # Clash 镜像维护
tests/run.sh             # 运行全部或指定测试组
tests/test_*.sh          # 各测试组的独立脚本
tests/helpers.sh         # 共享断言与隔离环境
```

### 本地检查与 CI

完整检查需要 Zsh 和 ShellCheck，在仓库目录运行：

```bash
git ls-files -z '*.sh' 'config/shell/ssh-login.bash' | xargs -0 -n 1 /bin/bash -n
git ls-files -z '*.zsh' 'config/zsh/zshrc' | xargs -0 -n 1 zsh -n
git ls-files -z '*.sh' 'config/shell/ssh-login.bash' | xargs -0 -n 1 shellcheck --severity=warning
/bin/bash tests/run.sh
```

单独运行一组可用 `/bin/bash tests/run.sh <group>` 或 `/bin/bash tests/test_<group>.sh`。

CI 在 Ubuntu 与 macOS 上准备检查工具并输出实际版本，保留 macOS `/bin/bash` 的 Bash 3.2 验证。现有检查使用临时 HOME 和模拟的包管理、下载命令；Clash 完整安装、终端交互和 GPU 展示仍需在目标环境验证。

### 版本与镜像维护

只读比较固定值，或批量更新并确认计划；每个组件可指定版本，省略时自动发现最新目标：

```bash
bash scripts/update-pins.sh check all
bash scripts/update-pins.sh update zellij v0.45.1 powerlevel10k
bash scripts/update-pins.sh update all
```

检查只读。更新会先校验全部所选项，展示计划并确认后写入对应仓库文件。`update all` 覆盖 Zellij、Powerlevel10k（含配套 gitstatus）、Antidote、gh、eza 和默认插件。Clash 通过专用镜像流程维护。完整用法见 [scripts/README.md](scripts/README.md)。
