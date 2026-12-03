#!/usr/bin/env bash
set -euo pipefail

usage() {
	cat <<'EOF'
Usage: integrate.sh [--dry-run] [--strict] [--verify-config OUT_DIR]
                    /path/to/kernel/source

Options:
  --dry-run          Check integration without changing the kernel tree.
  --strict           Treat missing preflight symbols as errors.
  --verify-config D  Require D/.config to enable both x2util Kconfig symbols.
  --help             Show this help.

Exit codes:
  0  Integrated, already integrated, or dry-run check succeeded.
  1  Invalid arguments or missing required files.
  2  Patch integration or post-check failed.
  3  Kernel configuration verification failed.
EOF
}

dry_run=false
strict=false
verify_config=""
kernel_src=""

while (($#)); do
	case "$1" in
	--dry-run)
		dry_run=true
		shift
		;;
	--strict)
		strict=true
		shift
		;;
	--verify-config)
		if (($# < 2)); then
			printf 'Error: --verify-config requires OUT_DIR\n' >&2
			exit 1
		fi
		verify_config=$2
		shift 2
		;;
	--help|-h)
		usage
		exit 0
		;;
	--)
		shift
		break
		;;
	-*)
		printf 'Error: unknown option: %s\n' "$1" >&2
		usage >&2
		exit 1
		;;
	*)
		if [[ -n "$kernel_src" ]]; then
			printf 'Error: only one kernel source path is accepted\n' >&2
			exit 1
		fi
		kernel_src=$1
		shift
		;;
	esac
done

if [[ -n "${1:-}" ]]; then
	printf 'Error: unexpected argument: %s\n' "$1" >&2
	exit 1
fi

if [[ -z "$kernel_src" ]]; then
	usage >&2
	exit 1
fi

kernel_src=$(realpath "$kernel_src")
repo_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
patch_file="$repo_dir/patches/0001-cpufreq-wire-x2util-governor.patch"

required_files=(
	"$kernel_src/Makefile"
	"$kernel_src/drivers/cpufreq/Kconfig"
	"$kernel_src/kernel/sched/Makefile"
	"$kernel_src/kernel/sched/cpufreq_schedutil.c"
	"$kernel_src/kernel/sched/sched.h"
)

for file in "${required_files[@]}"; do
	if [[ ! -f "$file" ]]; then
		printf 'Error: missing required file: %s\n' "$file" >&2
		exit 1
	fi
done

missing_symbols=()
symbol_file="$kernel_src/kernel/sched/cpufreq_schedutil.c"
symbols=(
	boosted_cpu_util
	sched_ktime_clock
	sched_ravg_window
	sysctl_sched_use_walt_cpu_util
	walt_disabled
	sysctl_sched_conservative_pl
	cpufreq_policy_apply_limits_fast
	trace_sugov_next_freq
	trace_sugov_util_update
	SCHED_CPUFREQ_INTERCLUSTER_MIG
	SCHED_CPUFREQ_PL
	SCHED_CPUFREQ_CONTINUE
)
for symbol in "${symbols[@]}"; do
	if ! grep -Fq "$symbol" "$symbol_file"; then
		missing_symbols+=("$symbol")
		printf 'WARN: missing target symbol: %s\n' "$symbol" >&2
	fi
done
if $strict && ((${#missing_symbols[@]})); then
	exit 2
fi

is_git=false
if git -C "$kernel_src" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
	is_git=true
fi

if $is_git; then
	if git -C "$kernel_src" apply --reverse --check "$patch_file" >/dev/null 2>&1; then
		printf 'already integrated\n'
		status_only=true
	else
		status_only=false
	fi
else
	if patch -R -p1 -F0 --dry-run -d "$kernel_src" \
		-i "$patch_file" >/dev/null 2>&1; then
		printf 'already integrated\n'
		status_only=true
	else
		status_only=false
	fi
fi

if $status_only; then
	post_ok=true
else
	if $is_git; then
		if ! git -C "$kernel_src" apply --check "$patch_file" >/dev/null 2>&1; then
			printf 'Error: patch does not apply cleanly\n' >&2
			exit 2
		fi
		if ! $dry_run; then
			before=$(git -C "$kernel_src" status --porcelain=v1)
			if ! git -C "$kernel_src" apply "$patch_file"; then
				printf 'Error: patch application failed\n' >&2
				exit 2
			fi
		fi
	else
		if ! patch -p1 -F0 --dry-run -d "$kernel_src" \
			-i "$patch_file" >/dev/null 2>&1; then
			printf 'Error: patch does not apply cleanly\n' >&2
			exit 2
		fi
		if ! $dry_run; then
			before=$(git -C "$kernel_src" status --porcelain=v1 2>/dev/null || true)
			if ! patch -p1 -F0 -d "$kernel_src" -i "$patch_file"; then
				printf 'Error: patch application failed\n' >&2
				exit 2
			fi
		fi
	fi

	post_ok=true
	if ! $dry_run; then
		cp "$repo_dir/kernel/sched/cpufreq_x2util.c" \
			"$kernel_src/kernel/sched/cpufreq_x2util.c"
		cp "$repo_dir"/kernel/sched/x2util_*.h \
			"$kernel_src/kernel/sched/"
	fi
fi

if $dry_run; then
	printf 'dry-run check succeeded\n'
elif $status_only; then
	printf 'already integrated\n'
else
	printf 'Applied governor wiring patch and copied governor sources.\n'
fi

if ! $dry_run; then
	makefile="$kernel_src/kernel/sched/Makefile"
	kconfig="$kernel_src/drivers/cpufreq/Kconfig"
	if [[ "$(grep -Fc 'obj-$(CONFIG_CPU_FREQ_GOV_X2UTIL)' "$makefile")" -ne 1 ]]; then
		printf 'Error: x2util Makefile entry count is not exactly one\n' >&2
		post_ok=false
	fi
	for symbol in CPU_FREQ_GOV_X2UTIL CPU_FREQ_DEFAULT_GOV_X2UTIL; do
		if [[ "$(grep -Fc "config $symbol" "$kconfig")" -ne 1 ]]; then
			printf 'Error: Kconfig symbol %s count is not exactly one\n' \
				"$symbol" >&2
			post_ok=false
		fi
	done
	if ! $post_ok; then
		exit 2
	fi
fi

if [[ -n "$verify_config" ]]; then
	config_file="$verify_config/.config"
	if [[ ! -f "$config_file" ]]; then
		printf 'Error: missing verified config: %s\n' "$config_file" >&2
		exit 3
	fi
	if ! grep -Fxq 'CONFIG_CPU_FREQ_GOV_X2UTIL=y' "$config_file" ||
	   ! grep -Fxq 'CONFIG_CPU_FREQ_DEFAULT_GOV_X2UTIL=y' "$config_file"; then
		printf 'Error: verified config lacks required x2util symbols\n' >&2
		exit 3
	fi
fi

printf '\nNext steps:\n'
printf '  cd %q\n' "$kernel_src"
printf '  scripts/kconfig/merge_config.sh -O <out> <out>/.config %q\n' \
	"$repo_dir/configs/x2util.config"
printf '  make O=<out> olddefconfig\n'
