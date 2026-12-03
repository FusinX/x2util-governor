#!/usr/bin/env bash
set -euo pipefail

repo_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
profile=${1:-"$repo_dir/profiles/balanced.conf"}
init_file="$repo_dir/init/init.x2util.rc"

if [[ ! -f "$profile" ]]; then
	printf 'Missing profile: %s\n' "$profile" >&2
	exit 1
fi

declare -A values
while IFS='=' read -r key value; do
	[[ -z "$key" || "$key" == \#* ]] && continue
	values["$key"]=$value
done <"$profile"

generate_policy() {
	local policy=$1
	local cluster=$2
	cat <<EOF
    write /sys/devices/system/cpu/cpufreq/policy${policy}/scaling_governor x2util
    write /sys/devices/system/cpu/cpufreq/policy${policy}/x2util/up_rate_limit_us ${values[${cluster}.up_rate_limit_us]}
    write /sys/devices/system/cpu/cpufreq/policy${policy}/x2util/down_rate_limit_us ${values[${cluster}.down_rate_limit_us]}
    write /sys/devices/system/cpu/cpufreq/policy${policy}/x2util/margin_pct ${values[${cluster}.margin_pct]}
    write /sys/devices/system/cpu/cpufreq/policy${policy}/x2util/hispeed_freq ${values[${cluster}.hispeed_freq]}
    write /sys/devices/system/cpu/cpufreq/policy${policy}/x2util/hispeed_load ${values[${cluster}.hispeed_load]}
    write /sys/devices/system/cpu/cpufreq/policy${policy}/x2util/iowait_boost_enable ${values[${cluster}.iowait_boost_enable]}
EOF
}

{
	printf 'on property:sys.boot_completed=1\n'
	generate_policy 0 policy0
	printf '\n'
	generate_policy 4 policy4
	printf '\n'
	generate_policy 7 policy7
} >"$init_file"

python3 - "$repo_dir/README.md" "$profile" <<'PY'
import pathlib
import sys

readme = pathlib.Path(sys.argv[1])
profile = pathlib.Path(sys.argv[2])
values = {}
for line in profile.read_text().splitlines():
    if not line or line.startswith("#"):
        continue
    key, value = line.split("=", 1)
    values[key] = value

def row(policy, name):
    p = "policy" + policy
    return (
        f"| {name} / `{p}` "
        f"| {values[p+'.up_rate_limit_us']} / "
        f"{values[p+'.down_rate_limit_us']} µs "
        f"| {values[p+'.margin_pct']}% "
        f"| {values[p+'.hispeed_freq']} kHz / "
        f"{values[p+'.hispeed_load']}% "
        f"| {'Enabled' if values[p+'.iowait_boost_enable'] == '1' else 'Disabled'} |"
    )

table = "\n".join([
    "| Cluster / policy | Up / down delay | Margin | Hispeed frequency / load | I/O-wait boost |",
    "| --- | --- | --- | --- | --- |",
    row("0", "Silver"),
    row("4", "Gold"),
    row("7", "Prime"),
])

text = readme.read_text()
start_marker = "<!-- x2util-profile:start -->"
end_marker = "<!-- x2util-profile:end -->"
if start_marker not in text or end_marker not in text:
    raise SystemExit("README profile markers not found")
before, remainder = text.split(start_marker, 1)
_, after = remainder.split(end_marker, 1)
readme.write_text(
    before + start_marker + "\n" + table + "\n" + end_marker + after
)
PY

printf 'Generated %s from %s\n' "$init_file" "$profile"
