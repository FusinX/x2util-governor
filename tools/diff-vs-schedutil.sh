#!/usr/bin/env bash
set -euo pipefail

if [[ $# -ne 1 ]]; then
	printf 'Usage: %s <target-tree>\n' "$0" >&2
	exit 1
fi

target=$1
source_file="$target/kernel/sched/cpufreq_schedutil.c"
repo_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
x2util_file="$repo_dir/kernel/sched/cpufreq_x2util.c"

for file in "$source_file" "$x2util_file"; do
	if [[ ! -f "$file" ]]; then
		printf 'Missing source file: %s\n' "$file" >&2
		exit 1
	fi
done

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

sed -e 's/sugov/x2gov/g' \
	-e 's/SUGOV/X2GOV/g' \
	-e 's/schedutil/x2util/g' \
	-e 's/SCHEDUTIL/X2UTIL/g' \
	"$source_file" >"$tmp/stock.c"
sed -e 's/sugov/x2gov/g' \
	-e 's/SUGOV/X2GOV/g' \
	-e 's/schedutil/x2util/g' \
	-e 's/SCHEDUTIL/X2UTIL/g' \
	"$x2util_file" >"$tmp/x2util.c"

printf 'Normalized diff summary\n'
diff -u "$tmp/stock.c" "$tmp/x2util.c" || true

printf '\nDeleted stock lines mentioning CONFIG_* or vendor headers:\n'
diff -u "$tmp/stock.c" "$tmp/x2util.c" |
	awk '/^-[^-]/ {
		line=$0
		sub(/^-/,"",line)
		if (line ~ /CONFIG_/ || line ~ /#include/)
			print line
	}'
