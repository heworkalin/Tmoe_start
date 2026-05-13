# 修复 Termux 中 tsu 的常见问题：找不到 su 与终端控制失效

## 背景
在 Termux 里尝试通过 `apt install sudo -y` 安装 sudo 并执行 `sudo -i` 时，可能会看到一长串关于日志等级、帮助链接和所支持 Shell 的提示信息：
```

Set log level to '>= DEBUG' to get more info when running sudo command.

Pass '--dry-run' option with log level '>= DEBUG' to see the commands
that will be run without actually executing them.

Visit https://github.com/agnostic-apollo/sudo for more help on how
sudo command works.

Supported interactive shells: bash zsh dash sh fish python ruby pry node perl lua5.2 lua5.3 lua5.4 php python2 ksh

Supported script shells: bash zsh dash sh fish python ruby node perl lua5.2 lua5.3 lua5.4 php python2 ksh

```
考虑到 **tsu** 可以直接利用系统中已有的 `su` 来提权，其要求比完整配置 sudo 简单得多，我们最终选择通过 `tsu` 来获取 root 权限。但在实际使用中，`tsu` 仍可能遇到两类典型问题，下面分别描述其现象与修复方法。

> **适用版本说明**：以下所有修复均基于 `tsu` 版本 **8.6.0** 编写并验证。若你安装的是其他版本，修复脚本可能仍然有效，也可能因代码差异而失效；请务必先通过 `tsu --version` 确认版本，再决定是否应用修改。

## 现象一：已授权 root，但 tsu 报告 “No superuser binary detected. Are you rooted?”

### 错误表现
安装 tsu 后，确认版本为 8.6.0，但执行时报错：
```bash
~ $ apt install tsu
~ $ tsu --version
tsu - 8.6.0
~ $ tsu
No superuser binary detected.
Are you rooted?
```

程序直接退出，无法进入 root 环境。

原因分析

核心原因在于 tsu 未能在其预设的搜索路径中找到可用的 su 二进制文件。相比从零开始配置 sudo 所需的权限与策略，tsu 仅需要找到系统中的 su 即可工作，但默认的查找范围可能未覆盖某些设备上 su 的实际存放位置。

解决方法（仅适用于 8.6.0）

手动修改 tsu 脚本中的 SU_BINARY_SEARCH 数组，将尽可能全的常见 su 路径加入搜索列表。执行以下命令即可完成修复：

```bash
sed -i 's/^SU_BINARY_SEARCH=.*/SU_BINARY_SEARCH=("\/system\/bin\/su" "\/debug_ramdisk\/su" "\/system\/xbin\/su" "\/sbin\/su" "\/sbin\/bin\/su" "\/system\/sbin\/su" "\/su\/xbin\/su" "\/su\/bin\/su" "\/magisk\/.core\/bin\/su")/' $(command -v tsu)
```

该命令会原地替换 /data/data/com.termux/files/usr/bin/tsu（或其他通过 command -v tsu 找到的路径）中定义搜索路径的那一行，加入 /system/bin/su、/magisk/.core/bin/su 等常见位置，使 tsu 能够成功定位 su。

现象二：提权后出现终端控制异常，Ctrl+C 失灵

错误表现

完成上一步修复后再次运行 tsu，虽然可以成功进入 root Shell，但会伴随如下警告：

```bash
~ $ tsu
bash: cannot set terminal process group (28989): Inappropriate ioctl for device
bash: no job control in this shell
.../files/home #
```

如果你在完成现象一的修复后，没有看到类似 cannot set terminal process group 的警告且 Ctrl+C 工作正常，则可以跳过本修复。

此时虽然提示符已变为 #，但作业控制严重受限，最直观的问题就是 Ctrl+C 无法中断正在运行的前台命令。例如尝试 ping 时，按下 Ctrl+C 只会显示 ^C 而 ping 继续收发数据包：

```
~ $ .../files/home # ping www.baidu.com
PING www.a.shifen.com (183.2.172.177) 56(84) bytes of data.
64 bytes from 183.2.172.177: icmp_seq=1 ttl=51 time=29.2 ms
64 bytes from 183.2.172.177: icmp_seq=2 ttl=51 time=29.6 ms
64 bytes from 183.2.172.177: icmp_seq=3 ttl=51 time=28.7 ms
64 bytes from 183.2.172.177: icmp_seq=4 ttl=51 time=28.8 ms
^C
64 bytes from 183.2.172.177: icmp_seq=5 ttl=51 time=28.7 ms
...
```

原因分析

更具体的原因在于不同设备/ROM 的 root 提权工具实现存在细微差异，其默认的 su 在拉起新的 root Shell 时，并未为其分配独立的伪终端 (pseudo‑terminal)。缺少伪终端会导致新 Shell 不具备完整的作业控制能力，从而无法正确响应终端信号（如 SIGINT）。

解决方法（仅适用于 8.6.0）

修改 tsu 脚本中的 STARTUP_SCRIPT，改为通过 script 命令包装 Shell，以此伪造一个伪终端环境。执行以下命令：

```bash
sed -i 's#STARTUP_SCRIPT="$ROOT_SHELL"#STARTUP_SCRIPT="script -qc \"$ROOT_SHELL\" /dev/null"#g' $(command -v tsu)
```

该命令将 tsu 原本直接运行 $ROOT_SHELL 的逻辑，替换为使用 script -qc 以伪终端方式启动 root Shell，标准输出丢弃到 /dev/null。再次启动 tsu 后，Ctrl+C、前台作业挂起等操作都将恢复正常。

验证

依次应用以上两项修复后，tsu 应能顺利进入 root 环境且终端行为正常。此时可以测试：

```bash
.../files/home # ping www.baidu.com
PING www.a.shifen.com (183.2.172.177) 56(84) bytes of data.
64 bytes from 183.2.172.177: icmp_seq=1 ttl=51 time=29.2 ms
^C
```

按下 Ctrl+C 后 ping 会立即终止，不再出现残留输出。

再次提醒：上述 sed 命令仅针对 tsu 8.6.0 脚本结构编写。如果未来 tsu 更新导致脚本内容变化，请谨慎使用或根据实际代码调整。
