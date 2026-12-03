#include "../kernel/sched/x2util_math.h"

#include <stdio.h>
#include <stdbool.h>
#include <limits.h>

static int golden_failures;
static int hispeed_failures;
static int rate_failures;
static int overflow_failures;
static int iowait_failures;

static unsigned int old_raw_next(unsigned int ref_freq, unsigned int margin,
				 unsigned long util, unsigned long max)
{
	unsigned int freq = (unsigned int)x2util_mult_frac(ref_freq, margin, 100);

	return (unsigned int)(((u64)freq * util) / max);
}

static void test_golden(void)
{
	unsigned int fmax_values[] = {1785600, 2419200, 2956800};
	unsigned int caps[] = {256, 404, 800, 1024};
	unsigned int i;

	for (i = 0; i < sizeof(fmax_values) / sizeof(fmax_values[0]); i++) {
		unsigned int f;

		for (f = 0; f < sizeof(caps) / sizeof(caps[0]); f++) {
			unsigned int margin;

			for (margin = 100; margin <= 200; margin++) {
				unsigned long util;

				for (util = 0; util <= caps[f] * 2; util++) {
					unsigned int got = x2util_raw_next_freq(
						fmax_values[i], margin, util,
						caps[f]);
					unsigned int want = old_raw_next(
						fmax_values[i], margin, util,
						caps[f]);

					if (got != want)
						golden_failures++;
				}
			}
		}
	}
}

static void test_hispeed_identity(void)
{
	unsigned int fmax_values[] = {1785600, 2419200, 2956800};
	unsigned int caps[] = {256, 404, 800, 1024};
	unsigned int hispeed_values[] = {1209600, 1612800, 1804800};
	unsigned int i;

	for (i = 0; i < sizeof(fmax_values) / sizeof(fmax_values[0]); i++) {
		unsigned int h;

		for (h = 0; h < sizeof(hispeed_values) / sizeof(hispeed_values[0]); h++) {
			unsigned int margin;

			for (margin = 100; margin <= 200; margin++) {
				unsigned int c;

				for (c = 0; c < sizeof(caps) / sizeof(caps[0]); c++) {
					unsigned long hs_util =
						x2util_hispeed_util(
							caps[c],
							hispeed_values[h],
							fmax_values[i],
							margin);
					unsigned int request =
						x2util_raw_next_freq(
							fmax_values[i], margin,
							hs_util, caps[c]);
					u64 quantum =
						((u64)fmax_values[i] * margin /
						 100 / caps[c]) + 1;
					unsigned int hispeed = hispeed_values[h];
					long delta = (long)request -
						     (long)hispeed;

					if (delta < 0)
						delta = -delta;
					if ((u64)delta > quantum)
						hispeed_failures++;
				}
			}
		}
	}
}

static void test_rate_limit(void)
{
	struct {
		unsigned int prev;
		unsigned int next;
		u64 delta;
		u64 up;
		u64 down;
		bool want;
	} cases[] = {
		{1000, 1100, 400, 500, 1000, true},
		{1000, 1100, 500, 500, 1000, false},
		{1000, 900, 900, 500, 1000, true},
		{1000, 900, 1000, 500, 1000, false},
		{1000, 1000, 0, 500, 1000, false},
		{UINT_MAX, 1100, 0, 500, 1000, false},
	};
	unsigned int i;

	for (i = 0; i < sizeof(cases) / sizeof(cases[0]); i++) {
		bool got = x2util_rate_limited(
			cases[i].prev, cases[i].next, cases[i].delta,
			cases[i].up, cases[i].down);

		if (got != cases[i].want)
			rate_failures++;
	}
}

static void test_overflow(void)
{
	unsigned int cap = 1024;
	unsigned int previous = 0;
	unsigned long util;

	for (util = 0; util <= 2 * cap; util++) {
		unsigned int got = x2util_raw_next_freq(
			2956800, 200, util, cap);

		if (got < previous)
			overflow_failures++;
		previous = got;
	}
}

static void test_iowait_ceiling(void)
{
	unsigned int fmax_values[] = {1785600, 2419200, 2956800};
	unsigned int caps[] = {256, 404, 800, 1024};
	unsigned int hispeed_values[] = {1209600, 1612800, 1804800};
	unsigned int i;

	for (i = 0; i < sizeof(fmax_values) / sizeof(fmax_values[0]); i++) {
		unsigned int h;

		for (h = 0; h < sizeof(hispeed_values) / sizeof(hispeed_values[0]); h++) {
			unsigned int margin;

			for (margin = 100; margin <= 200; margin++) {
				unsigned int c;

				for (c = 0; c < sizeof(caps) / sizeof(caps[0]); c++) {
					unsigned int ceiling =
						(unsigned int)(
							x2util_mult_frac(
								hispeed_values[h],
								margin, 100));
					unsigned int request =
						x2util_raw_next_freq(
							fmax_values[i], margin,
							hispeed_values[h],
							fmax_values[i]);
					u64 quantum =
						((u64)fmax_values[i] * margin /
						 100 / caps[c]) + 1;
					long delta =
						(long)request - (long)ceiling;

					if (delta < 0)
						delta = -delta;
					if ((u64)delta > quantum)
						iowait_failures++;
				}
			}
		}
	}
}

int main(void)
{
	test_golden();
	test_hispeed_identity();
	test_rate_limit();
	test_overflow();
	test_iowait_ceiling();

	printf("Golden: %d failures\n", golden_failures);
	printf("Test H: %d failures\n", hispeed_failures);
	printf("Test R: %d failures\n", rate_failures);
	printf("Test O: %d failures\n", overflow_failures);
	printf("Test I: %d failures\n", iowait_failures);

	if (golden_failures || hispeed_failures || rate_failures ||
	    overflow_failures || iowait_failures)
		return 1;

	return 0;
}
