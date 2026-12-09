# 20261028_维护脚本

创建时间：20261028 18:13:39 Asia/Shanghai

最后修订时间：20261209 09:32:39 Asia/Shanghai

本目录用于检查和更新仓库中的固定版本，以及维护 Clash 镜像。需要 Bash 3.2+，以下命令均从**仓库根目录**执行。

[检查版本](#检查当前固定值与上游最新值) · [更新固定值](#更新仓库固定值) · [Clash 镜像](#维护-clash-镜像) · [验证与排错](#验证与排错)

| 脚本 | 主要职责 | 影响范围 |
| --- | --- | --- |
| [update-pins.sh](update-pins.sh) | 比较固定值与上游最新值，更新 Zellij、Powerlevel10k、Antidote、gh、eza 和默认插件 pin | 检查只读，更新写入对应仓库文件 |
| [update-clash.sh](update-clash.sh) | 同步源码镜像、发布组件归档、更新 Clash 固定值 | 会修改 GitHub/Gitee 镜像及相关仓库文件 |

两者都不升级当前已安装的工具，也不自动提交本地变更。日常环境更新由原包管理器或上游工具负责，用户的插件清单需自行同步。

## 检查当前固定值与上游最新值

```bash
# 检查全部固定仓库；省略 all 的 check 命令作用相同
bash scripts/update-pins.sh check all

# 只检查一个组件
bash scripts/update-pins.sh check zellij
bash scripts/update-pins.sh check powerlevel10k
bash scripts/update-pins.sh check clash

# 只检查默认清单中的一个插件
bash scripts/update-pins.sh check plugin zsh-users/zsh-syntax-highlighting
```

检查需要 Git、curl 和 jq，可在有未提交修改的工作区执行。它只读取当前仓库中的固定值并查询上游。

### 检查范围与“最新”的含义

| 检查对象 | 上游仓库 | 比较目标 |
| --- | --- | --- |
| Zellij | `zellij-org/zellij` | 官方最新稳定 Release |
| Antidote | `mattmc3/antidote` | 官方最新稳定 Release 及对应 commit |
| Powerlevel10k | `romkatv/powerlevel10k` | 默认分支 HEAD 的 commit |
| gitstatus | `romkatv/gitstatus` | 官方最新稳定 Release，仅供参考 |
| gh | `cli/cli` | 官方最新稳定 Release |
| eza | `eza-community/eza` | 官方最新稳定 Release |
| 默认插件 | [插件清单](../config/zsh/zsh_plugins.txt)中的仓库 | 各自默认分支 HEAD 的 commit |
| clashctl | `nelvko/clashctl` | 默认分支 HEAD 的 commit |
| Mihomo | `MetaCubeX/mihomo` | 官方最新稳定 Release |
| yq | `mikefarah/yq` | 官方最新稳定 Release |

默认清单有 5 个插件，因此 `check all` 共检查 14 个仓库。`check powerlevel10k` 同时展示主题和 gitstatus。`check clash` 展示 clashctl、Mihomo 和 yq。

Powerlevel10k 和插件采用默认分支作为明确的跟踪目标；Release 名称不一定反映这些仓库当前维护的代码。检查显示的 Git SHA 会缩短，比较时使用完整值。

gitstatus 的最新 Release 与主题要求的版本可能不同。真正更新时始终依据所选主题的 `gitstatus/install.info` 配套核对，不能根据单独的最新 Release 升级 gitstatus。

### 如何理解结果

| 状态 | 含义 |
| --- | --- |
| 相同 | 当前固定值与选定的上游目标一致 |
| 不同 | 两者不一致，需进一步审阅；不代表已经验证版本先后或兼容性 |
| 查询失败 | 无法取得或解析上游信息，本行不能用于判断是否需要更新 |
| 读取失败 | 无法从本地文件读取唯一的固定值，需检查 `config/pins.env` 或插件清单 |

批量检查遇到单个仓库失败后会继续检查其他仓库。读取和查询全部成功时退出码为 `0`，即使存在不同项；任一项失败时最终返回非零。

## 更新仓库固定值

更新需要 Git、curl、jq、tar 和 shasum。所有涉及的目标文件必须没有未提交修改，避免与当前编辑混写。

### 单项、批量与全部更新

更新必须显式使用 `update`。组件后可跟指定版本或 Git 引用，省略版本时按上表策略自动发现最新目标。多个组件按顺序列出，可以混用指定版本和自动发现：

```bash
# 单项：最新稳定 Release 或默认分支 HEAD
bash scripts/update-pins.sh update zellij

# 多项：均采用最新目标
bash scripts/update-pins.sh update zellij powerlevel10k

# 多项：Zellij 使用指定版本，Powerlevel10k 使用最新提交
bash scripts/update-pins.sh update zellij v0.45.1 powerlevel10k

# 插件也可以与其他工具一起更新
bash scripts/update-pins.sh update antidote v2.3.0 plugin zsh-users/zsh-syntax-highlighting 0.8.0

# 全部本地可直接维护的组件：采用最新目标，展示计划后统一确认
bash scripts/update-pins.sh update all
```

组件名 `zellij`、`powerlevel10k`、`antidote`、`gh`、`eza`、`plugin` 表示下一项开始。若 Git 分支恰好与组件或命令同名，使用完整引用（如 `refs/heads/zellij`）。

`update all` 包含 Zellij、Powerlevel10k（含配套 gitstatus）、Antidote、gh、eza 和默认清单中的全部插件。Clash 镜像发布使用 [update-clash.sh](update-clash.sh)。全部更新固定使用 `update all`，指定版本时需显式列出各项。重复组件或重复插件会在查询上游前报错。

### 指定非最新版本

可指定历史版本用于逐步升级或回退。Zellij、Antidote、gh 和 eza 使用 `vX.Y.Z`，Powerlevel10k 和插件接受 commit、tag 或分支。

```bash
bash scripts/update-pins.sh update zellij v0.45.1
bash scripts/update-pins.sh update antidote v2.3.0
bash scripts/update-pins.sh update gh v2.106.1 eza v0.23.5
bash scripts/update-pins.sh update powerlevel10k master
bash scripts/update-pins.sh update plugin zsh-users/zsh-syntax-highlighting 0.8.0
```

实际固定值见 [config/pins.env](../config/pins.env) 和[插件清单](../config/zsh/zsh_plugins.txt)。历史版本也须符合安装接口和校验要求，例如 Zellij 的目标必须是提供有效官方资产摘要的稳定 Release。

### 计划与确认

脚本先解析全部参数，检查所有目标文件，再逐项拉取来源、核对摘要和安装接口，在临时目录准备完整结果。任一项准备失败，都不会写入目标文件。

准备完成后统一列出各项的当前固定值、实际目标和变化状态；Powerlevel10k 还会列出主题要求的 gitstatus 版本。Git 引用已解析为真实 commit，确认后不会再次查询浮动分支来改变目标。

“内容变化”表示固定值相同，但摘要等组件文件内容不同；gitstatus 行标记为“随主题”，表示配套核对。

存在文件变化时提示 `是否写入以上更新？[y/N]`，输入 `y` 或 `yes` 才会写入，大小写均可。回车、其他回答或输入结束均取消并返回非零；内容全部相同时直接结束，无需确认。单项更新也采用相同流程。

### 校验与写入

| 命令 | 写入目标 | 写入前核对 |
| --- | --- | --- |
| `update zellij [TAG]` | [config/pins.env](../config/pins.env) | 稳定 Release、四个平台资产的官方摘要及归档成员 |
| `update powerlevel10k [REF]` | `config/pins.env` | 实际 commit、主题接口、配套 gitstatus 版本及四个平台归档 |
| `update antidote [TAG]` | `config/pins.env` | 稳定 tag 对应的实际 commit 和安装接口 |
| `update gh [TAG]` | `config/pins.env` | 稳定 Release、两个 Linux 架构的官方摘要及归档成员 |
| `update eza [TAG]` | `config/pins.env` | 稳定 Release、两个 Linux 架构的官方摘要及归档成员 |
| `update plugin OWNER/REPO [REF]` | [默认插件清单](../config/zsh/zsh_plugins.txt) | 清单中唯一存在的仓库及可检出的 commit |

Powerlevel10k、Antidote 和插件的 Git 引用都经过实际拉取、解析 `^{commit}` 并检出，annotated tag 会归一化为对应 commit。二进制按预期 SHA-256 下载核对，归档中须包含安装器要求的文件。Powerlevel10k 对应四个平台的 gitstatus 版本需一致，否则脚本会要求人工调整安装模块。

同一目标文件的变更累积到同一份临时文件。确认后再次核对目标文件的状态，为变化的文件准备替换副本，再逐个原子替换并保留权限。

每个文件的替换是原子的，多个文件不构成整批事务；写入期间发生磁盘故障或中断时，需检查 `git diff` 后继续维护。

### 更新后的操作

1. 审阅 `git diff` 和上游变更，核对安装接口、个人主题覆盖及相关文档。
2. 运行[本地检查](../README.md#本地检查与-ci)，在隔离环境验证安装和重复执行。
3. 提交确认后的变更。已部署环境按模块规则复用已有工具，不会因此自动升级。

默认插件清单更新后，需要手动同步 `${ZDOTDIR:-$HOME}/.zsh_plugins.txt` 中对应的 pin，再运行 `exec zsh`；脚本不会替换用户清单。

## 维护 Clash 镜像

Clash 的源码和二进制发布需要独立的镜像流程。`update-pins.sh check clash` 可只读查看上游差异；实际同步和发布使用 `update-clash.sh`。

### 前提条件

- Git、gh、官方 gitee CLI、jq、curl、shasum、tar 和 gzip。
- `gh` 登录 `PercyWei`，gitee CLI 登录 `back_door`。
- `source`、`packages` 要求 [config/pins.env](../config/pins.env)、根 [README.md](../README.md) 和 [config/default.conf](../config/default.conf) 没有未提交修改。

| 环境变量 | 用途 | 默认值 |
| --- | --- | --- |
| `GITEE_BIN` | gitee CLI 的可执行路径 | `gitee` |
| `CLASHCTL_REPO_DIR` | 本地镜像克隆目录 | 本项目同级的 `clashctl` |

### 命令与影响范围

| 命令 | 实际操作 |
| --- | --- |
| `sync` | 将上游 `nelvko/clashctl` 的 master 同步到 `PercyWei/clashctl`，再推送到 `back_door/clashctl`；不改变安装固定值 |
| `source COMMIT` | 先同步镜像，再核对已审阅的 40 位 commit 属于同步后的 master；检查安装接口，更新源码 pin 与归档摘要 |
| `packages MIHOMO_VERSION YQ_VERSION` | 核对官方资产摘要，创建或复用 Gitee Release，上传缺失附件并匿名下载比对，最后更新本地固定值；不先同步源码 |

```bash
bash scripts/update-clash.sh sync
bash scripts/update-clash.sh source e38d643725594c38c3fb02f355a2c89eba9c296c
bash scripts/update-clash.sh packages v1.19.33 v4.54.1
```

示例值只说明参数格式。Mihomo 使用 `vX.Y.Z`，yq 使用 `v4.X.Y`；源码提交应先审阅，再传入完整 commit。

Gitee Release 包含 Linux 组件归档、摘要、许可证及对应的 Mihomo 源码。同名附件内容相同则复用，内容不同则报错。`packages` 也会下载 GitHub 上两个 macOS 架构的 yq 归档并验证官方 SHA-256 和归档成员，将摘要写入 `config/pins.env`。

`source` 更新 `config/pins.env` 和根 README，`packages` 同时更新 `config/default.conf` 中的版本说明。

## 验证与排错

- **检查显示不同**：先查看上游变更；它只表示固定值不同，不是自动升级决定。
- **查询失败**：检查 GitHub 网络访问和 API 限流信息。失败项会明确显示，批量检查仍继续处理剩余仓库。
- **目标文件有修改**：检查仍可运行；更新前需先提交或妥善保存对应文件的修改。
- **发布包缺少摘要或格式变化**：停止更新，核实上游发布和安装接口；不要用刚下载文件的自算摘要代替官方预期值。
- **出现部分本地更新**：批量更新和 Clash 维护可能涉及多个本地文件。写入期间失败后需审阅全部差异，脚本不负责整批回滚或提交。

这两个脚本的目标是维护仓库中的安装依据。安装方式、配置归属和用户环境更新规则见[项目 README](../README.md)。
