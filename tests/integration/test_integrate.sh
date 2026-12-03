#!/usr/bin/env bash
set -euo pipefail

repo_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)
integrate="$repo_dir/scripts/integrate.sh"
fixture="$repo_dir/tests/fixtures"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

make_fixture() {
	local dst=$1

	cp -a "$fixture/Makefile" "$dst/Makefile"
	mkdir -p "$dst/drivers/cpufreq" "$dst/kernel/sched"
	cp "$fixture/drivers/cpufreq/Kconfig" "$dst/drivers/cpufreq/Kconfig"
	cp "$fixture/kernel/sched/Makefile" "$dst/kernel/sched/Makefile"
	cp "$fixture/kernel/sched/cpufreq_schedutil.c" \
		"$dst/kernel/sched/cpufreq_schedutil.c"
	cp "$fixture/kernel/sched/sched.h" "$dst/kernel/sched/sched.h"
}

assert_count_one() {
	local file=$1
	local text=$2

	test "$(grep -Fc "$text" "$file")" -eq 1
}

clean=$(mktemp -d "$tmp/clean.XXXXXX")
make_fixture "$clean"
"$integrate" "$clean" >/dev/null
assert_count_one "$clean/drivers/cpufreq/Kconfig" \
	"config CPU_FREQ_GOV_X2UTIL"
assert_count_one "$clean/drivers/cpufreq/Kconfig" \
	"config CPU_FREQ_DEFAULT_GOV_X2UTIL"
assert_count_one "$clean/kernel/sched/Makefile" \
	"obj-\$(CONFIG_CPU_FREQ_GOV_X2UTIL)"

"$integrate" "$clean" >/dev/null
grep -q 'already integrated' <("$integrate" "$clean")

git_tree=$(mktemp -d "$tmp/git.XXXXXX")
make_fixture "$git_tree"
git -C "$git_tree" init -q
git -C "$git_tree" add .
git -C "$git_tree" -c user.name='Test' \
	-c user.email='test@example.com' commit -qm fixture
"$integrate" "$git_tree" >/dev/null
"$integrate" "$git_tree" >/dev/null
assert_count_one "$git_tree/drivers/cpufreq/Kconfig" \
	"config CPU_FREQ_GOV_X2UTIL"

mismatch=$(mktemp -d "$tmp/mismatch.XXXXXX")
make_fixture "$mismatch"
mismatch_line="config CPU_FREQ_DEFAULT_GOV_INTERACTIVE"
sed -i "s/${mismatch_line}/config CPU_FREQ_WRONG_INTERACTIVE/" \
	"$mismatch/drivers/cpufreq/Kconfig"
before=$(find "$mismatch" -type f -exec sha256sum {} + | sort)
if "$integrate" "$mismatch" >/dev/null 2>&1; then
	exit 1
fi
after=$(find "$mismatch" -type f -exec sha256sum {} + | sort)
test "$before" = "$after"

strict_fixture=$(mktemp -d "$tmp/strict.XXXXXX")
make_fixture "$strict_fixture"
sed -i '/SCHED_CPUFREQ_CONTINUE/d' \
	"$strict_fixture/kernel/sched/cpufreq_schedutil.c"
if "$integrate" --strict "$strict_fixture" >/dev/null 2>&1; then
	exit 1
fi
if ! "$integrate" --strict "$strict_fixture" >/dev/null 2>&1; then
	:
fi

config_fixture=$(mktemp -d "$tmp/config.XXXXXX")
make_fixture "$config_fixture"
mkdir -p "$config_fixture/out"
printf 'CONFIG_CPU_FREQ_GOV_X2UTIL=y\n' >"$config_fixture/out/.config"
if "$integrate" --verify-config "$config_fixture/out" \
	"$config_fixture" >/dev/null 2>&1; then
	exit 1
fi

printf 'Phase 2 integration fixture tests passed\n'
