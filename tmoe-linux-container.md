# 修复 tmoe-linux-container 中 script 命令参数错误及终端控制异常

## 适用范围与前提

- **容器类型**：本修复仅针对 **chroot 类型** 的容器（例如通过 `debian` 命令启动的 Debian bookworm 容器）。  
- **典型文件路径**（以 Debian bookworm arm64 为例）：  
```

$HOME/.local/share/tmoe-linux/containers/chroot/debian-bookworm_arm64/usr/local/etc/tmoe-linux/container/tmoe-linux-container

```
  其中 `debian-bookworm_arm64` 是你的容器名称，请根据实际情况替换。
- **必要条件**：  
  **你启动的容器必须chroot模式下的**
  **你必须在拥有真实 root 权限（已授权 root）的情况下才需要执行本修复**。如果你的环境未曾获得最高权限，或当前并不需要使用 root 进入容器，则可以忽略本文。

---

## 问题现象
执行 `debian` 或其他启动容器的命令后，报错并无法正常进入伪终端：

即便忽略该错误强行进入，仍会出现 `bash: no job control in this shell` 等警告，随后 `Ctrl+C`、后台任务等作业控制功能完全失效。

## 根本原因
1. **底层 root 提权工具不提供伪终端**  
   您所使用的root工具例如magisk 的 `su` 在切换到 root 用户时，仅 fork 一个新进程并执行 shell，**不会为新 shell 分配独立的伪终端 (pseudo‑terminal, pty)**。缺少 pty 的 shell 无法拥有完整的作业控制能力，因此无法响应 `SIGINT` (Ctrl+C)、管理后台进程等。  
2. **Tmoe 脚本原先直接运行 shell**  
   `tmoe-linux-container` 脚本原本在启动容器时，会直接执行 `${TMOE_SHELL}` 或带上 `-l` 参数，形如 `"${TMOE_SHELL}" "${LOGIN_SHELL_ARG}"`。如果此时上层 shell 没有 pty，启动的子 shell 也就没有 pty，导致上述问题。  

## 修复原理
使用 **`script` 命令手工创建一个伪终端**来包裹 shell，即：
```bash
script -q -c "/bin/bash" /dev/null
```

· -q 静默模式，不输出启动信息
· -c 指定要执行的命令（这里是我们真正想运行的 shell，如果需要登录模式则加入 -l，但必须作为 shell 的参数，而非 script 的选项）
· /dev/null 将终端录制的日志丢弃

这样，即使外围环境没有 pty，script 也会临时分配一对伪终端设备，使内部的 shell 获得完整的作业控制能力，从而解决 Ctrl+C 失灵、后台任务无法调度等问题。

需修复的代码位置

根据你的容器类型，找到对应的 tmoe-linux-container 脚本，例如：

```
$HOME/.local/share/tmoe-linux/containers/chroot/debian-bookworm_arm64/usr/local/etc/tmoe-linux/container/tmoe-linux-container
```

在脚本中找到类似如下的代码块（原逻辑）：

```bash
    if [[ ${CHROOT_USER} = root || ! -f ${ROOTFS_DIR}/usr/bin/sudo ]]; then
        case "${LOGIN_SHELL_ARG}" in
        "") set -- "${@}" "${TMOE_SHELL}" ;;
        *) set -- "${@}" "${TMOE_SHELL}" "${LOGIN_SHELL_ARG}" ;;
        esac
    else
        set -- "${@}" "/usr/bin/sudo" "-Eu" "${CHROOT_USER}"
        case "${LOGIN_SHELL_ARG}" in
        "") set -- "${@}" "${TMOE_SHELL}" ;;
        *) set -- "${@}" "${TMOE_SHELL}" "${LOGIN_SHELL_ARG}" ;;
        esac
    fi
```

修复方法

方法一：手动修改（推荐，可明确理解改动）

将上述代码块替换为：

```bash
    if [[ ${CHROOT_USER} = root || ! -f ${ROOTFS_DIR}/usr/bin/sudo ]]; then
        case "${LOGIN_SHELL_ARG}" in
        "")
            # 无登录参数：用 script 分配伪终端
            set -- "${@}" "script" "-q" "-c" "${TMOE_SHELL}" "/dev/null"
            ;;
        *)
            # 有登录参数（如 -l）：将 shell 和参数合并为一个命令字符串
            set -- "${@}" "script" "-q" "-c" "\"${TMOE_SHELL} ${LOGIN_SHELL_ARG}\"" "/dev/null"
            ;;
        esac
    else
        set -- "${@}" "/usr/bin/sudo" "-Eu" "${CHROOT_USER}"
        case "${LOGIN_SHELL_ARG}" in
        "")
            set -- "${@}" "script" "-q" "-c" "${TMOE_SHELL}" "/dev/null"
            ;;
        *)
            set -- "${@}" "script" "-q" "-c" "\"${TMOE_SHELL} ${LOGIN_SHELL_ARG}\"" "/dev/null"
            ;;
        esac
    fi
```

注意：当使用 sudo 时，script 也需跟随在 sudo 参数之后，确保在容器内同样获得 pty。-l（登录 shell 参数）始终被正确合并到传递给 script -c 的命令字符串中，而不会错误地作为 script 自身的选项。

方法二：使用 sed 批量替换

```bash
# 备份原文件
cp tmoe-linux-container tmoe-linux-container.backup.$(date +%Y%m%d_%H%M%S)

# 执行替换（适用于 GNU sed）
sed -i.bak '
/^[[:space:]]*if \[\[ \${CHROOT_USER} = root \|\| ! -f \${ROOTFS_DIR}\/usr\/bin\/sudo \]\]; then/,/^[[:space:]]*fi/ {
    /^[[:space:]]*if \[\[ \${CHROOT_USER} = root \|\| ! -f \${ROOTFS_DIR}\/usr\/bin\/sudo \]\]; then/ {
        n
        n
        n
        c\
        "")\
            # 无登录参数：拆分 script 选项，确保格式正确\
            set -- "${@}" "script" "-q" "-c" "${TMOE_SHELL}" "/dev/null"\
            ;;\
        *)\
            # 有登录参数：将 shell 和 -l 合并为一个命令字符串，用引号包裹\
            set -- "${@}" "script" "-q" "-c" "\"${TMOE_SHELL} ${LOGIN_SHELL_ARG}\"" "/dev/null"\
            ;;
    }
}' tmoe-linux-container
```

方法三：运行独立修复脚本

如果已准备好修复脚本 fix-tmoe-script-args.sh，进入脚本所在目录后执行：

```bash
./fix-tmoe-script-args.sh
```

验证修复

1. 重新启动容器（例如 debian）：
   ```bash
   debian
   ```
2. 检查是否还有 “不适用的选项 -- l” 错误，并查看是否可以正常获得 root 权限。
3. 进入容器后测试作业控制：
   · ping gitee.com → 按 Ctrl+C 应该立即中断，不再残留输出。
   · ls & → jobs 能显示后台任务。
   · 执行 sleep 10 & 后 fg 可正常调回前台。

备份与恢复

修复脚本会自动创建备份文件（格式 tmoe-linux-container.backup.YYYYMMDD_HHMMSS）。如需回退：

```bash
cp tmoe-linux-container.backup.xxxxxx tmoe-linux-container
```

总结

本修复的实质是 绕过有缺陷的 su 提权机制，通过 script 为容器内的 shell 手工提供一个伪终端，从而恢复完整的终端作业控制。同时纠正了可能存在的 script -l 错误用法，确保登录参数正确地传递给 shell 而非 script 命令。该方案专门针对 Android 下部分 root 工具不分配 pty 的问题，与之前修复 tsu 的思路一脉相承。

