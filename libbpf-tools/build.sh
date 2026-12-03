#!/usr/bin/env bash
#
# build.sh — libbpf-tools 构建入口（自动补齐常用 make 变量）
#
# 用法: ./build.sh [目标] [KEY=VALUE ...] [make 选项 ...]
#
# 目标:
#   all      (默认) 构建全部工具
#   ccdb     生成 compile_commands.json (即 make compile-commands)
#   clean    清理构建产物 (含 compile_commands.json)
#   其他     原样作为 make 目标, 如 ./build.sh sigsnoop  ./build.sh bootstrap
#
# 常用透传参数:
#   V=1                                    详细输出
#   -j8                                    并行编译
#   ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu-   交叉编译 (arm64 为静态链接)
#   USE_BLAZESYM=1                         启用 blazesym 符号化 (memleak/opensnoop, 需 cargo+网络)
#
# 自动注入 (未被显式覆盖时):
#   LLVM_STRIP   PATH 中没有 llvm-strip 时, 自动定位 /usr/lib/llvm-*/bin/llvm-strip
#   USE_BLAZESYM=0   默认关闭, 避免离线时 cargo 拉取失败
#
# 调试: DRY_RUN=1 ./build.sh ... 只打印将执行的 make 命令, 不真正构建

set -euo pipefail

cd "$(dirname "$0")"

usage() {
	sed -n '3,23p' "$0" | sed 's/^# \{0,1\}//'
	exit 0
}

target=all
if [ $# -gt 0 ]; then
	case "$1" in
	ccdb)           target=compile-commands; shift ;;
	clean|all)      target=$1; shift ;;
	help|-h|--help) usage ;;
	-*)             : ;;                 # make 选项 (-j8 等), 全部透传
	*=*)            : ;;                 # KEY=VALUE, 全部透传
	*)              target=$1; shift ;;   # 其余一律当 make 目标
	esac
fi

# 判断用户是否已显式传入 KEY=VALUE
has_arg() { [[ " $* " == *" $1="* ]]; }

MAKE_ARGS=()

# PATH 没有 llvm-strip 时自动定位 (bpf 对象 strip 必需, 缺了必失败, 快速报错)
if ! command -v llvm-strip >/dev/null 2>&1 && ! has_arg LLVM_STRIP "$@"; then
	found=""
	for d in /usr/lib/llvm-*/bin; do
		[ -x "$d/llvm-strip" ] && found="$d/llvm-strip"   # glob 升序, 留下最高版本
	done
	if [ -n "$found" ]; then
		MAKE_ARGS+=("LLVM_STRIP=$found")
	else
		echo "error: 找不到 llvm-strip (PATH 和 /usr/lib/llvm-*/bin 均无)" >&2
		echo "  解决: sudo apt install llvm  或显式传入 LLVM_STRIP=<path>" >&2
		exit 1
	fi
fi

# 默认关闭 blazesym (cargo 拉取需网络); 需要符号化时显式 USE_BLAZESYM=1
if ! has_arg USE_BLAZESYM "$@"; then
	MAKE_ARGS+=(USE_BLAZESYM=0)
fi

if [ "${DRY_RUN:-0}" = 1 ]; then
	printf 'make'
	printf ' %q' "${MAKE_ARGS[@]}" "$@" "$target"
	echo
	exit 0
fi

exec make "${MAKE_ARGS[@]}" "$@" "$target"
