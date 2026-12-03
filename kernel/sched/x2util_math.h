/* SPDX-License-Identifier: GPL-2.0 */
#ifndef _KERNEL_SCHED_X2UTIL_MATH_H
#define _KERNEL_SCHED_X2UTIL_MATH_H

#ifdef __KERNEL__
#include <linux/kernel.h>
#include <linux/types.h>
#else
#include <stdint.h>
#include <limits.h>
#include <stdbool.h>

typedef uint64_t u64;
typedef uint32_t u32;

static inline u64 x2util_mult_frac(u64 x, u64 numer, u64 denom)
{
	u64 quot = x / denom;
	u64 rem = x % denom;

	return (quot * numer) + ((rem * numer) / denom);
}
#endif

#ifndef __KERNEL__
#define mult_frac(x, numer, denom) x2util_mult_frac((x), (numer), (denom))
#endif

static inline unsigned long x2util_freq_to_util(unsigned long max,
						unsigned int freq,
						unsigned int cpuinfo_max_freq)
{
	return mult_frac(max, freq, cpuinfo_max_freq);
}

static inline unsigned int x2util_raw_next_freq(unsigned int ref_freq,
						unsigned int margin_pct,
						unsigned long util,
						unsigned long max)
{
	unsigned int freq;

	freq = mult_frac(ref_freq, margin_pct, 100);
	return (unsigned int)(((u64)freq * util) / max);
}

static inline unsigned long x2util_hispeed_util(unsigned long max,
						unsigned int hispeed_freq,
						unsigned int cpuinfo_max_freq,
						unsigned int margin_pct)
{
	u64 numerator;
	u64 denominator;

	numerator = (u64)max * hispeed_freq * 100;
	denominator = (u64)cpuinfo_max_freq * margin_pct;
	return (unsigned long)(numerator / denominator);
}

static inline bool x2util_rate_limited(unsigned int prev_next_freq,
				       unsigned int next_freq,
				       u64 delta_ns,
				       u64 up_ns,
				       u64 down_ns)
{
	if (prev_next_freq == UINT_MAX)
		return false;

	if (next_freq > prev_next_freq && delta_ns < up_ns)
		return true;

	if (next_freq < prev_next_freq && delta_ns < down_ns)
		return true;

	return false;
}

#endif /* _KERNEL_SCHED_X2UTIL_MATH_H */
