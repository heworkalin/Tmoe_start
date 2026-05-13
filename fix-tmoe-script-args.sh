#!/bin/bash

# 修复脚本：修复 tmoe-linux-container 中 script 命令参数格式错误
# 原版 vs 修改版对比：
# 原版: 直接执行 "${TMOE_SHELL}" "${LOGIN_SHELL_ARG}"
# 修改版: 改为 script -q -c "${TMOE_SHELL} ${LOGIN_SHELL_ARG}" /dev/null

TARGET_FILE="tmoe-linux-container"
BACKUP_FILE="${TARGET_FILE}.backup.$(date +%Y%m%d_%H%M%S)"

# 检查文件是否存在
if [[ ! -f "$TARGET_FILE" ]]; then
    echo "错误: 目标文件 $TARGET_FILE 不存在"
    exit 1
fi

# 备份原文件
echo "正在备份原文件到 $BACKUP_FILE..."
cp "$TARGET_FILE" "$BACKUP_FILE"

# 定义原版代码块（用于匹配）
OLD_BLOCK='    if [[ ${CHROOT_USER} = root || ! -f ${ROOTFS_DIR}/usr/bin/sudo ]]; then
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
    fi'

# 定义新版代码块
NEW_BLOCK='    if [[ ${CHROOT_USER} = root || ! -f ${ROOTFS_DIR}/usr/bin/sudo ]]; then
        case "${LOGIN_SHELL_ARG}" in
        "")
            # 无登录参数：拆分 script 选项，确保格式正确
            set -- "${@}" "script" "-q" "-c" "${TMOE_SHELL}" "/dev/null"
            ;;
        *)
            # 有登录参数：将 shell 和 -l 合并为一个命令字符串，用引号包裹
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
    fi'

# 检查原版代码块是否存在
if grep -q 'if \[\[ \${CHROOT_USER} = root || ! -f \${ROOTFS_DIR}/usr/bin/sudo \]\]; then' "$TARGET_FILE"; then
    echo "找到目标代码块，开始替换..."
else
    echo "警告: 未找到原版代码块模式，可能已修改或格式不同"
    echo "尝试使用备用方法..."
fi

# 使用临时文件进行替换
TEMP_FILE="${TARGET_FILE}.tmp"

# 使用 awk 进行多行替换
awk '
# 定义标志变量
BEGIN { in_block = 0; skip_lines = 0; }

# 匹配开始行
/^[[:space:]]*if \[\[ \${CHROOT_USER} = root \|\| ! -f \${ROOTFS_DIR}\/usr\/bin\/sudo \]\]; then/ {
    in_block = 1
    skip_lines = 13  # 原版代码块总行数
    print "    if [[ ${CHROOT_USER} = root || ! -f ${ROOTFS_DIR}/usr/bin/sudo ]]; then"
    print "        case \"${LOGIN_SHELL_ARG}\" in"
    print "        \"\")"
    print "            # 无登录参数：拆分 script 选项，确保格式正确"
    print "            set -- \"${@}\" \"script\" \"-q\" \"-c\" \"${TMOE_SHELL}\" \"/dev/null\""
    print "            ;;"
    print "        *)"
    print "            # 有登录参数：将 shell 和 -l 合并为一个命令字符串，用引号包裹"
    print "            set -- \"${@}\" \"script\" \"-q\" \"-c\" \"\\\"${TMOE_SHELL} ${LOGIN_SHELL_ARG}\\\"\" \"/dev/null\""
    print "            ;;"
    print "        esac"
    print "    else"
    print "        set -- \"${@}\" \"/usr/bin/sudo\" \"-Eu\" \"${CHROOT_USER}\""
    print "        case \"${LOGIN_SHELL_ARG}\" in"
    print "        \"\")"
    print "            set -- \"${@}\" \"script\" \"-q\" \"-c\" \"${TMOE_SHELL}\" \"/dev/null\""
    print "            ;;"
    print "        *)"
    print "            set -- \"${@}\" \"script\" \"-q\" \"-c\" \"\\\"${TMOE_SHELL} ${LOGIN_SHELL_ARG}\\\"\" \"/dev/null\""
    print "            ;;"
    print "        esac"
    print "    fi"
    next
}

# 跳过原版代码块的其他行
in_block && skip_lines > 0 {
    skip_lines--
    if (skip_lines == 0) {
        in_block = 0
    }
    next
}

# 打印其他所有行
{ print }
' "$TARGET_FILE" > "$TEMP_FILE"

# 检查替换是否成功
if diff -q "$BACKUP_FILE" "$TEMP_FILE" > /dev/null; then
    echo "错误: 替换未生效，文件内容未改变"
    echo "可能原因："
    echo "1. 代码块格式与原版不同"
    echo "2. 缩进不一致"
    echo "3. 文件已被修改过"
    rm "$TEMP_FILE"
    exit 1
else
    # 替换成功，覆盖原文件
    mv "$TEMP_FILE" "$TARGET_FILE"
    echo "✅ 替换成功完成！"
    echo ""
    echo "修改内容对比："
    echo "────────────────────────────────────────────"
    echo "原版："
    echo "  set -- \"\${@}\" \"\${TMOE_SHELL}\" \"\${LOGIN_SHELL_ARG}\""
    echo ""
    echo "新版："
    echo "  set -- \"\${@}\" \"script\" \"-q\" \"-c\" \"\\\"\${TMOE_SHELL} \${LOGIN_SHELL_ARG}\\\"\" \"/dev/null\""
    echo "────────────────────────────────────────────"
    echo ""
    echo "验证命令格式："
    echo "  • 普通用户（带 sudo + -l 参数）: sudo -Eu user script -q -c \"/bin/bash -l\" /dev/null"
    echo "  • root用户（无 sudo）: script -q -c \"/bin/bash\" /dev/null"
    echo ""
    echo "备份文件: $BACKUP_FILE"
fi