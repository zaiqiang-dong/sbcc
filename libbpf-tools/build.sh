#!/usr/bin/env bash
#
# build.sh — libbpf-tools 构建入口（默认构建 + 生成 compile_commands.json）
#
# 用法: ./build.sh [目标] [KEY=VALUE ...] [make 选项 ...]
#
# 目标:
#   (默认)   全量构建并生成 compile_commands.json (即 make compile-commands)
#   all      只构建工具, 不生成 compile_commands.json (增量, 不重编对象)
#   clean    清理构建产物 (含 compile_commands.json)
#   其他     原样作为 make 目标, 如 ./build.sh sigsnoop  ./build.sh bootstrap
#
# 常用透传参数:
#   V=1                                    详细输出
#   -j8                                    并行编译 (默认自动 -j$(nproc))
#   ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu-   交叉编译, 建议配 all 目标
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

# 默认: 构建并生成 compile_commands.json
# 第一个"裸词"参数作为 make 目标 (任意顺序, KEY=VALUE/-j 等自动跳过继续透传)
target=compile-commands
seen_target=0
new_args=()
for arg in "$@"; do
	if [ "$seen_target" -eq 0 ]; then
		case "$arg" in
		ccdb)           seen_target=1 ;;             # 与默认一致, 显式写法
		all)            target=all; seen_target=1 ;; # 只构建, 不生成 DB
		clean)          target=clean; seen_target=1 ;;
		help|-h|--help) usage ;;
		-*|*=*)         new_args+=("$arg") ;;        # make 选项 / KEY=VALUE, 透传
		*)              target="$arg"; seen_target=1 ;;
		esac
	else
		new_args+=("$arg")
	fi
done
set -- ${new_args[@]+"${new_args[@]}"}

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

# 默认并行; 用户已传 -j / --jobs 则不注入
if ! [[ "$*" =~ (-j|--jobs) ]]; then
	MAKE_ARGS+=("-j$(nproc)")
fi

if [ "${DRY_RUN:-0}" = 1 ]; then
	printf 'make'
	printf ' %q' "${MAKE_ARGS[@]}" "$@" "$target"
	echo
	exit 0
fi

exec make "${MAKE_ARGS[@]}" "$@" "$target"
