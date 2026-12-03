#!/usr/bin/env bash
set -euo pipefail

usage() {
	cat <<'EOF'
Usage: ab-capture.sh [--repetitions N] [--package PKG] \
                     <label> <workload-command> <out-dir>
Example:
  tools/ab-capture.sh --repetitions 10 A 'somebench --duration 30' captures/A

Captures CPUFreq, thermal, battery, and optional gfxinfo samples on-device.
EOF
}

repetitions=10
package=""
while (($#)); do
	case "$1" in
	--repetitions)
		repetitions=$2
		shift 2
		;;
	--package)
		package=$2
		shift 2
		;;
	--help|-h)
		usage
		exit 0
		;;
	*)
		break
		;;
	esac
done

if (($# != 3)); then
	usage >&2
	exit 1
fi

label=$1
workload=$2
out=$3
mkdir -p "$out"

adb shell uname -a >"$out/kernel.txt"
adb shell 'for z in /sys/class/thermal/thermal_zone*; do
  test -e "$z/temp" && printf "%s=" "$z"; cat "$z/temp"; done' \
	>"$out/thermal-baseline.txt"

for rep in $(seq 1 "$repetitions"); do
	repdir="$out/repetition-$rep"
	mkdir -p "$repdir"
	printf 'label=%s\nrepetition=%s\n' "$label" "$rep" >"$repdir/meta.txt"

	for _ in $(seq 1 60); do
		adb shell 'for z in /sys/class/thermal/thermal_zone*; do
			test -e "$z/temp" && printf "%s=" "$z"; cat "$z/temp"; done' \
			>"$repdir/thermal.wait" 2>/dev/null || true
		if awk '
			NR==FNR {
				n=split($0,a,"=");
				if (n==2)
					base[a[1]]=a[2]+0
				next
			}
			{
				n=split($0,a,"=");
				if (n==2 && (a[1] in base) &&
				    ((a[2]-base[a[1]] > 100) ||
				     (base[a[1]]-a[2] > 100)))
					bad=1
			}
			END { exit bad }
		' "$out/thermal-baseline.txt" "$repdir/thermal.wait"; then
			break
		fi
		sleep 1
	done

	for policy in 0 4 7; do
		base="/sys/devices/system/cpu/cpufreq/policy${policy}"
		adb shell "cat $base/stats/time_in_state" \
			>"$repdir/policy${policy}.time_in_state.before" 2>/dev/null || true
	done

	if [[ -n "$package" ]]; then
		adb shell "dumpsys gfxinfo $package framestats" \
			>"$repdir/gfxinfo.before" 2>/dev/null || true
	fi

	(
		while true; do
			for policy in 0 4 7; do
				base="/sys/devices/system/cpu/cpufreq/policy${policy}"
				cur=$(adb shell "cat $base/scaling_cur_freq" 2>/dev/null || true)
				printf '%s,%s,%s\n' \
					"$(date +%s%N)" "$policy" "$cur"
			done
			sleep 0.05
		done
	) >"$repdir/cpufreq.csv" &
	sampler=$!

	adb shell "sh -c $(printf '%q' "$workload")"

	kill "$sampler" >/dev/null 2>&1 || true
	wait "$sampler" 2>/dev/null || true

	adb shell 'for z in /sys/class/thermal/thermal_zone*; do
	  test -e "$z/temp" && printf "%s=" "$z"; cat "$z/temp"; done' \
		>"$repdir/thermal.txt"
	adb shell 'cat /sys/class/power_supply/battery/current_now 2>/dev/null;
		cat /sys/class/power_supply/battery/voltage_now 2>/dev/null' \
		>"$repdir/battery.txt"

	for policy in 0 4 7; do
		base="/sys/devices/system/cpu/cpufreq/policy${policy}"
		adb shell "cat $base/stats/time_in_state" \
			>"$repdir/policy${policy}.time_in_state.after" 2>/dev/null || true
	done
done

printf 'Captured %d repetitions for label %s in %s\n' \
	"$repetitions" "$label" "$out"
