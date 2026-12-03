#!/usr/bin/env bash
set -euo pipefail

adb_cmd() {
	local result
	if result=$(adb shell "$*" 2>/dev/null); then
		printf '%s\n' "$result"
	else
		printf 'UNAVAILABLE\n'
	fi
}

printf 'kernel_version='
adb_cmd uname -a

for policy in 0 4 7; do
	base="/sys/devices/system/cpu/cpufreq/policy${policy}"
	printf '\n[policy%s]\n' "$policy"
	for node in scaling_governor scaling_available_frequencies scaling_min_freq \
		    scaling_max_freq scaling_cur_freq; do
		if adb shell "test -r $base/$node" >/dev/null 2>&1; then
			printf '%s=' "$node"
			adb_cmd "cat $base/$node"
		else
			printf '%s=UNAVAILABLE\n' "$node"
		fi
	done
	if adb shell "test -d $base/x2util" >/dev/null 2>&1; then
		for node in up_rate_limit_us down_rate_limit_us margin_pct hispeed_freq \
			    hispeed_load iowait_boost_enable pl; do
			if adb shell "test -r $base/x2util/$node" >/dev/null 2>&1; then
				printf '%s=' "$node"
				adb_cmd "cat $base/x2util/$node"
			else
				printf '%s=UNAVAILABLE\n' "$node"
			fi
		done
	else
		printf 'x2util=UNAVAILABLE\n'
	fi
done

for sysfs in \
	/sys/devices/system/cpu/cpu0/core_ctl \
	/sys/kernel/walt \
	/proc/sys/kernel/sched_upmigrate \
	/proc/sys/kernel/sched_downmigrate \
	/proc/sys/kernel/sched_group_upmigrate \
	/proc/sys/kernel/sched_group_downmigrate \
	/proc/sys/kernel/sched_boost \
	/proc/sys/kernel/sched_ravg_window_nr_ticks; do
	if adb shell "test -e $sysfs" >/dev/null 2>&1; then
		printf '\n[%s]\n' "$sysfs"
		adb_cmd "find $sysfs -maxdepth 2 -type f 2>/dev/null |
			while read -r f; do printf '%s=' \"\$f\"; cat \"\$f\" 2>/dev/null; done"
	else
		printf '\n%s=UNAVAILABLE\n' "$sysfs"
	fi
done

printf '\n[thermal-zones]\n'
adb_cmd 'for z in /sys/class/thermal/thermal_zone*; do
	test -e "$z/type" && printf "%s-type=" "$z"; cat "$z/type";
	test -e "$z/temp" && printf "%s-temp=" "$z"; cat "$z/temp";
done'

printf '\n[devfreq]\n'
adb_cmd 'for d in /sys/class/devfreq/*; do
	test -e "$d" || continue
	printf "%s=" "$d"
	for n in governor min_freq max_freq cur_freq; do
		test -e "$d/$n" && printf "%s:" "$n"; cat "$d/$n";
	done
done'

printf '\n[stune]\n'
adb_cmd 'for f in /dev/stune/*/schedtune.boost /dev/stune/schedtune.boost; do
	test -e "$f" && printf "%s=" "$f"; cat "$f" 2>/dev/null; done'

printf '\n[matching-processes]\n'
adb_cmd 'ps -A | grep -E "perf|hypnus|power|thermal" | grep -v grep || true'
