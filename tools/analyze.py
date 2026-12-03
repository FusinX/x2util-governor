#!/usr/bin/env python3
import csv
import glob
import math
import random
import sys
from pathlib import Path

FRAME_BUDGET_NS = 11_111_111


def percentile(values, q):
    if not values:
        return None
    values = sorted(values)
    pos = (len(values) - 1) * q
    lo = int(pos)
    hi = min(lo + 1, len(values) - 1)
    return values[lo] + (values[hi] - values[lo]) * (pos - lo)


def mean(values):
    return sum(values) / len(values) if values else None


def boot_ci(a, b, iterations=1000, seed=1):
    rng = random.Random(seed)
    all_a = list(a)
    all_b = list(b)
    diffs = []
    for _ in range(iterations):
        sa = [rng.choice(all_a) for _ in all_a]
        sb = [rng.choice(all_b) for _ in all_b]
        diffs.append(mean(sa) - mean(sb))
    diffs.sort()
    lo = diffs[int(0.025 * len(diffs))]
    hi = diffs[int(0.975 * len(diffs))]
    return lo, hi


def repetitions(root):
    rows = []
    for path in sorted(glob.glob(str(Path(root) / "repetition-*"))):
        meta = Path(path, "meta.txt")
        label = "unknown"
        for line in meta.read_text().splitlines():
            if line.startswith("label="):
                label = line.split("=", 1)[1]
        freq = {}
        csv_path = Path(path, "cpufreq.csv")
        if csv_path.exists():
            for line in csv_path.read_text().splitlines():
                parts = line.split(",")
                if len(parts) == 3:
                    try:
                        freq.setdefault(parts[1], []).append(int(parts[2]))
                    except ValueError:
                        pass
        mean_freq = {
            policy: mean(samples)
            for policy, samples in freq.items()
            if samples
        }

        residency = {}
        frame_times = []

        for policy in ("0", "4", "7"):
            before = Path(path, f"policy{policy}.time_in_state.before")
            after = Path(path, f"policy{policy}.time_in_state.after")
            if before.exists() and after.exists():
                before_map = {}
                after_map = {}
                for target, result in ((before, before_map),
                                       (after, after_map)):
                    for line in target.read_text().splitlines():
                        parts = line.split()
                        if len(parts) >= 2:
                            try:
                                result[int(parts[0])] = int(parts[1])
                            except ValueError:
                                pass
                deltas = {
                    freq_khz: after_map.get(freq_khz, 0) - count
                    for freq_khz, count in before_map.items()
                }
                total = sum(v for v in deltas.values() if v > 0)
                if total > 0:
                    residency[policy] = sum(
                        freq_khz * delta
                        for freq_khz, delta in deltas.items()
                        if delta > 0
                    ) / total

        gfx = Path(path, "gfxinfo.before")
        if gfx.exists():
            lines = gfx.read_text().splitlines()
            if "---PROFILEDATA---" in lines:
                start = lines.index("---PROFILEDATA---")
                for line in lines[start + 1:]:
                    parts = line.split(",")
                    if len(parts) < 7:
                        continue
                    try:
                        frame_times.append(int(parts[6]) - int(parts[2]))
                    except (ValueError, IndexError):
                        pass

        battery = Path(path, "battery.txt")
        energy_proxy = None
        if battery.exists():
            nums = []
            for line in battery.read_text().splitlines():
                try:
                    nums.append(int(line))
                except ValueError:
                    pass
            if len(nums) >= 2:
                energy_proxy = nums[0] * nums[1]

        rows.append({
            "label": label,
            "mean_freq": mean_freq,
            "residency": residency,
            "frame_times": frame_times,
            "energy_proxy": energy_proxy,
        })
    return rows


def main():
    if len(sys.argv) != 4:
        print("Usage: analyze.py <label-A-dir> <label-B-dir> <out-dir>",
              file=sys.stderr)
        return 1
    a_root, b_root, out = sys.argv[1:]
    out_dir = Path(out)
    out_dir.mkdir(parents=True, exist_ok=True)
    a = repetitions(a_root)
    b = repetitions(b_root)

    csv_path = out_dir / "analysis.csv"
    with csv_path.open("w", newline="") as handle:
        writer = csv.writer(handle)
        writer.writerow(["metric", "A_mean", "B_mean", "delta_A_minus_B",
                         "bootstrap_ci_low", "bootstrap_ci_high",
                         "ci_excludes_zero"])
        for policy in ("0", "4", "7"):
            av = [r["mean_freq"].get(policy) for r in a
                  if r["mean_freq"].get(policy) is not None]
            bv = [r["mean_freq"].get(policy) for r in b
                  if r["mean_freq"].get(policy) is not None]
            if av and bv:
                lo, hi = boot_ci(av, bv)
                am = mean(av)
                bm = mean(bv)
                delta = am - bm
                writer.writerow(["policy" + policy + "_mean_freq",
                                 am, bm, delta, lo, hi,
                                 lo > 0 or hi < 0])

            arv = [r["residency"].get(policy) for r in a
                   if r["residency"].get(policy) is not None]
            brv = [r["residency"].get(policy) for r in b
                   if r["residency"].get(policy) is not None]
            if arv and brv:
                lo, hi = boot_ci(arv, brv)
                am = mean(arv)
                bm = mean(brv)
                delta = am - bm
                writer.writerow(["policy" + policy + "_weighted_opp_residency",
                                 am, bm, delta, lo, hi,
                                 lo > 0 or hi < 0])

        af = [t for r in a for t in r["frame_times"]]
        bf = [t for r in b for t in r["frame_times"]]
        if af and bf:
            ar = [r["frame_times"] for r in a if r["frame_times"]]
            br = [r["frame_times"] for r in b if r["frame_times"]]

            def frame_repetition_values(group, q=None, jank=False):
                result = []
                for samples in group:
                    if jank:
                        result.append(
                            100 * sum(t > FRAME_BUDGET_NS for t in samples)
                            / len(samples)
                        )
                    else:
                        result.append(percentile(samples, q))
                return result

            for name, av, bv in (
                ("frame_p50_ns", percentile(af, 0.50),
                 percentile(bf, 0.50)),
                ("frame_p95_ns", percentile(af, 0.95),
                 percentile(bf, 0.95)),
                ("frame_p99_ns", percentile(af, 0.99),
                 percentile(bf, 0.99)),
                ("jank_11_11ms_pct",
                 100 * sum(t > FRAME_BUDGET_NS for t in af) / len(af),
                 100 * sum(t > FRAME_BUDGET_NS for t in bf) / len(bf)),
            ):
                if name == "jank_11_11ms_pct":
                    arv = frame_repetition_values(ar, jank=True)
                    brv = frame_repetition_values(br, jank=True)
                else:
                    q = {"frame_p50_ns": 0.50,
                         "frame_p95_ns": 0.95,
                         "frame_p99_ns": 0.99}[name]
                    arv = frame_repetition_values(ar, q=q)
                    brv = frame_repetition_values(br, q=q)
                lo, hi = boot_ci(arv, brv)
                writer.writerow([name, av, bv, av - bv, lo, hi,
                                 lo > 0 or hi < 0])

        ae = [r["energy_proxy"] for r in a
              if r["energy_proxy"] is not None]
        be = [r["energy_proxy"] for r in b
              if r["energy_proxy"] is not None]
        if ae and be:
            lo, hi = boot_ci(ae, be)
            am = mean(ae)
            bm = mean(be)
            delta = am - bm
            writer.writerow(["battery_voltage_current_proxy",
                             am, bm, delta, lo, hi,
                             lo > 0 or hi < 0])

    md = ["# A/B Capture Summary",
          "",
          "The analysis reports evidence intervals only. It does not label a",
          "configuration as better or worse unless the bootstrap 95% CI",
          "excludes zero.",
          "",
          "| Metric | A mean | B mean | A-B | 95% CI | CI excludes zero |",
          "| --- | ---: | ---: | ---: | ---: | :---: |"]
    with csv_path.open(newline="") as handle:
        for row in csv.DictReader(handle):
            md.append("| %s | %s | %s | %s | [%s, %s] | %s |" %
                      (row["metric"], row["A_mean"], row["B_mean"],
                       row["delta_A_minus_B"], row["bootstrap_ci_low"],
                       row["bootstrap_ci_high"], row["ci_excludes_zero"]))
    (out_dir / "summary.md").write_text("\n".join(md) + "\n")
    print(csv_path)
    print(out_dir / "summary.md")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
