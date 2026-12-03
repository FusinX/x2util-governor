#!/usr/bin/env bash
set -euo pipefail

if [[ $# -ne 1 ]]; then
    printf 'Usage: %s /path/to/kernel/source\n' "$0" >&2
    exit 2
fi

kernel_src=$(realpath "$1")
repo_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
patch_file="$repo_dir/patches/0001-cpufreq-wire-x2util-governor.patch"

if [[ ! -f "$kernel_src/Makefile" ]]; then
    printf 'Error: %s/Makefile does not exist\n' "$kernel_src" >&2
    exit 1
fi

if [[ ! -d "$kernel_src/kernel/sched" ]]; then
    printf 'Error: %s/kernel/sched does not exist\n' "$kernel_src" >&2
    exit 1
fi

cp "$repo_dir/kernel/sched/cpufreq_x2util.c" \
    "$kernel_src/kernel/sched/cpufreq_x2util.c"
cp "$repo_dir"/kernel/sched/x2util_*.h \
    "$kernel_src/kernel/sched/"

if git -C "$kernel_src" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    if git -C "$kernel_src" apply --check "$patch_file"; then
        git -C "$kernel_src" apply "$patch_file"
        printf 'Applied governor wiring patch with git.\n'
    else
        printf 'Git patch check failed; inspect and apply manually with:\n' >&2
        printf '  cd %q && patch -p1 --fuzz=3 -i %q\n' \
            "$kernel_src" "$patch_file" >&2
    fi
else
    if patch -d "$kernel_src" -p1 --dry-run -i "$patch_file"; then
        patch -d "$kernel_src" -p1 -i "$patch_file"
        printf 'Applied governor wiring patch with patch.\n'
    else
        printf 'Patch dry run failed; wiring patch was not applied.\n' >&2
        exit 1
    fi
fi

printf '\nMerge the configuration fragment with:\n'
printf '  cd %q && scripts/kconfig/merge_config.sh -m .config %q\n' \
    "$kernel_src" "$repo_dir/configs/x2util.config"
