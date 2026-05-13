# 配置 Termux 中 Tmoe 的镜像源与 DNS 修复

## 背景

在使用 Tmoe（一个在 Termux 中快速部署 Linux 容器的工具）时，常见以下问题：
- Termux 自身软件源下载缓慢或已停止维护
- Tmoe 创建的容器内（Debian/Ubuntu/ARMbian）默认镜像源失效或访问缓慢
- 容器内 DNS 配置不当导致解析失败
- 容器内使用 `tsu` 提权后可能出现作业控制异常（例如 `ping 127.0.0.1` 无法用 Ctrl+C 终止）

本文档覆盖上述所有问题，但按性质分为两类：

- **参考备忘**（第 1~5 节）：镜像源切换、DNS 覆盖等常规操作，按需使用即可
- **核心修复**（第 6~7 节）：tsu 提权与终端作业控制修复，是你遇到 root 相关问题时真正需要关注的

> **注意**：如果你需要使用 root 并启动 chroot，tsu 的修复及相关作业控制问题的解决，请放在创建容器并发现问题之后，按照第 6 节及后续指引操作，不要提前执行。

---

## 本仓库文件说明

| 文件 | 用途 |
|---|---|
| `README.md` | 本文档：镜像源与 DNS 配置指引 |
| `tsu.md` | tsu 修复（找不到 su / Ctrl+C 失效），详见第 6 节 |
| `tmoe-linux-container.md` | 容器内终端作业控制修复，详见第 7 节 |
| `fix-tmoe-script-args.sh` | 上述 `tmoe-linux-container.md` 的配套自动修复脚本 |
| `tmoe-linux-container` | 容器启动脚本实例（已修复）。每次启动容器时动态生成，此文件仅作参考 |

---

## 通用前置操作

### 1. 切换 Termux 默认源为清华镜像

Termux 软件包的默认源在国外，网络访问较慢，可切换至清华大学开源镜像站。

执行以下命令（会注释掉原有源并添加清华源，同时更新软件包列表并升级系统）：
```bash
sed -i 's@^\(deb.*stable main\)$@#\1\ndeb https://mirrors.tuna.tsinghua.edu.cn/termux/termux-packages-24 stable main@' $PREFIX/etc/apt/sources.list && apt update && apt upgrade
```

### 2. 安装 Tmoe

通过 curl 直接运行 Tmoe 安装脚本：

```bash
pkg install -y curl ; bash -c "$(curl -L gitee.com/mo2/linux/raw/2/2)"
```

---

## 参考：镜像源与 DNS 配置

以下操作用于解决容器内软件源下载慢、DNS 解析失败等问题。**按需使用，不必全部执行。**

### 3. 修复 Tmoe 容器安装脚本的默认镜像源（按需使用）

Tmoe 在创建 Debian、Ubuntu、ARMbian 等容器时，内部脚本可能硬编码了默认的下载源地址（例如 mirrors.bfsu.edu.cn），如果该源已失效或访问缓慢，会导致软件包下载失败。

但需要注意：这一替换并非对所有发行版版本都生效。

- 对于 Tmoe 脚本中明确使用 `mirrors.bfsu.edu.cn` 的发行版，执行下面的命令可直接切换为清华源。
- 对于较新或特定版本的发行版（例如新版 Debian、Ubuntu），其容器内 `/etc/apt/sources.list` 可能默认指向官方源或其它镜像，并不包含 `mirrors.bfsu.edu.cn`，此时该替换不会生效。这些情况下，需要在容器创建完成后手动修改容器内的 `sources.list`，将其改为对应的清华镜像源地址。

#### 3.1 自动替换脚本中的 bfsu 镜像（适用于旧版脚本硬编码的情况）

```bash
sed -i 's@mirrors.bfsu.edu.cn@mirrors.tuna.tsinghua.edu.cn@g' "$HOME/.local/share/tmoe-linux/git/share/old-version/share/container/install"
```

此命令会替换 Tmoe 安装脚本中所有出现的 `mirrors.bfsu.edu.cn`，使后续新建容器默认使用清华源。

#### 3.2 手动切换容器内软件源（通用方法）

若容器创建后清华源仍未生效，或你需要为特定版本指定正确的镜像，请进入容器后编辑源文件。

以 Ubuntu 为例，根据需要修改 `/etc/apt/sources.list`：

```bash
# 使用 sed 替换容器内 sources.list 中的默认源为清华源
sudo sed -i 's|http://archive.ubuntu.com/ubuntu|https://mirrors.tuna.tsinghua.edu.cn/ubuntu|g' /etc/apt/sources.list
sudo apt update
```

对于 Debian：

```bash
sudo sed -i 's|http://deb.debian.org/debian|https://mirrors.tuna.tsinghua.edu.cn/debian|g' /etc/apt/sources.list
```

ARMbian 等系统也类似，请根据实际默认源地址调整替换规则。清华源对不同发行版的适配路径可参考：https://mirrors.tuna.tsinghua.edu.cn/help/

**建议**：先尝试创建容器，如果发现下载报错或速度极慢，再按上述方法针对性处理，而不是盲目执行第一条 sed 命令。

### 4. 修复容器 DNS 配置（极端情况急救方案）

> 正常情况下 Tmoe 的 DNS 配置不会出问题。**仅当容器内出现 DNS 解析异常**（例如 `apt update` 提示域名无法解析），且确认其他环节无误时，再用此方案强制覆盖。

Tmoe 在创建 Debian/Ubuntu 等使用 APT 管理系统的容器时，会调用 `regen_dns_conf()` 函数自动生成 `/etc/resolv.conf`。如果该函数使用了已失效的 DNS 服务器或配置逻辑不当，会导致容器内域名解析失败。下面的命令会替换整个 `regen_dns_conf()` 函数体，强制使用一组可靠的公共 DNS（包括国内和 Google 的 IPv4/IPv6 地址），并忽略 Tmoe 原有的自定义 DNS 文件加载逻辑。

```bash
sed -i '/regen_dns_conf() {/,/^[[:blank:]]*}/c\
\tregen_dns_conf() {\
\t[[ -e /etc/apt/sources.list ]] && apt-get autoremove --purge -y systemd-resolved 2>/dev/null\
\t\
\trm -f /etc/resolv.conf 2>/dev/null\
\tcat >/etc/resolv.conf <<-'\''EndOfFile'\''\
\t\tnameserver 114.114.114.114\
\t\tnameserver 114.114.115.115\
\t\tnameserver 8.8.8.8\
\t\tnameserver 8.8.4.4\
\t\tnameserver 240c::6666\
\t\tnameserver 240c::6644\
\t\tnameserver 2001:4860:4860::8888\
\t\tnameserver 2001:4860:4860::8844\
\t\tEndOfFile\
\t\
\t# 临时注释掉加载 TMOE 自定义 resolv.conf 逻辑\
\t#if [[ -s /tmp/resolv.conf ]]; then\
\t#    cp -f /tmp/resolv.conf /etc\
\t#elif [[ -s ${TMOE_TMP_DIR}/resolv.conf ]]; then\
\t#    chmod 644 ${TMOE_TMP_DIR}/resolv.conf\
\t#    cp -fv ${TMOE_TMP_DIR}/resolv.conf /etc\
\t#    cp -f ${TMOE_TMP_DIR}/resolv.conf /tmp\
\t#fi\
\t\
\tchmod -v 644 /etc/resolv.conf\
\t}' "$HOME/.local/share/tmoe-linux/git/share/old-version/share/container/install"
```

> **注一（为什么删除 `systemd-resolved`）**：容器通过 proot 启动时，`systemd-resolved` 会接管 DNS 配置并与 proot 的兼容性产生冲突，导致 DNS 异常。卸载此服务后直接写死 DNS 配置文件，才能保证所有进程使用统一的 DNS 解析。

> **注二（已有容器的处理）**：上述 sed 修改的是 Tmoe 的安装脚本，**仅对新创建的容器生效**。如果你的容器已经安装好、但出现 DNS 解析异常，直接进入容器手动写入 `/etc/resolv.conf` 即可——这与常规 Linux 系统修 DNS 的方式完全一致：
> ```bash
> # 进入容器后执行
> sudo cat > /etc/resolv.conf << 'EOF'
> nameserver 114.114.114.114
> nameserver 8.8.8.8
> EOF
> ```

**验证方法**：
- **新容器**：创建后运行 `cat /etc/resolv.conf`，确认输出中包含 `114.114.114.114` 等地址
- **已有容器**：手动写入后运行 `cat /etc/resolv.conf` 确认内容正确，再执行 `apt update` 验证解析是否恢复

### 5. 重新启动 Tmoe 使修改生效

完成以上修补后，重新运行 Tmoe（已安装时重新执行会进入主菜单，不会覆盖之前的修改）：

```bash
bash -c "$(curl -L gitee.com/mo2/linux/raw/2/2)"
```

之后在 Tmoe 内创建或启动容器时，便会使用清华镜像源以及修正后的 DNS 配置。

---

## 核心修复：Root 权限与终端控制

以下两个问题是你实际使用中最可能遇到的痛点。如果你不需要在容器内使用 root，或 `tsu` / 终端控制一切正常，可跳过本节。

### 6. 修复 tsu（找不到 su / 提权后终端异常）

在 Tmoe 创建的容器内如需提权，推荐使用修复后的 `tsu`，而非直接使用系统自带的 `su`。部分 ROM 提供的 `su` 二进制功能残缺（例如无法创建伪终端），导致作业控制异常、Ctrl+C 无效等问题。

详见独立文档 [tsu.md](tsu.md)，涵盖：

- **现象一**：已授权 root，但 tsu 报告 "No superuser binary detected"
- **现象二**：提权后出现 `cannot set terminal process group`，Ctrl+C 失灵

> 如果选择使用 `sudo`，也可根据 `tsu.md` 中的思路调整 sudo 配置，但推荐直接使用修复后的 tsu，其兼容性更好。

### 7. 解决容器内作业控制异常（如 ping 无法 Ctrl+C 结束）

这是与 tsu 修复**不同层面**的问题，需要注意区分：

| 场景 | 问题 | 修复文档 |
|---|---|---|
| 执行 `tsu` 提权时出现 `cannot set terminal process group` | tsu 未分配伪终端 | [tsu.md](tsu.md)（第 6 节） |
| **进入 chroot 容器后**，`ping` 等命令 Ctrl+C 无效 | 容器启动脚本未使用伪终端包裹 shell | [tmoe-linux-container.md](tmoe-linux-container.md)（本节） |

即使 tsu 已修复（提权层面不再报错），你通过 Tmoe 创建的 **chroot 容器** 启动时，其内部的启动脚本仍可能直接调用 shell 而不分配伪终端，导致容器内的作业控制异常。换言之，**tsu 修的是「进门」的问题，本节修的是「进门之后」的问题**。

修复方法详见 [tmoe-linux-container.md](tmoe-linux-container.md)，提供了三种方式：

- **方法一**：手动修改容器启动脚本
- **方法二**：使用 sed 批量替换
- **方法三**：运行配套脚本 `fix-tmoe-script-args.sh`

```bash
./fix-tmoe-script-args.sh
```

> 如果你遇到进入容器后 `ping` 无法用 `^C` 退出的情况，请务必参照 `tmoe-linux-container.md` 中的方案处理，否则后续交互式操作将极为不便。
