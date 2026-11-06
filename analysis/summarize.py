"""Summarize results/<experiment>/: per level and request, mean, median, p95 and error rate with 95% CIs.

    python3 analysis/summarize.py <experiment> [--warmup 30] [--x-label LABEL]
"""
import argparse
import math
import os
import re
import sys

import matplotlib

matplotlib.use("Agg")
import matplotlib.pyplot as plt  # noqa: E402
import pandas as pd  # noqa: E402

RESULTS_DIR = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "results")
# Two-sided 95% t values; few repetitions, so z would understate the interval
T_95 = {1: 12.706, 2: 4.303, 3: 3.182, 4: 2.776, 5: 2.571, 6: 2.447, 7: 2.365, 8: 2.306, 9: 2.262,
        10: 2.228, 15: 2.131, 20: 2.086, 30: 2.042}


def t_critical(degrees):
    """Return the t value for the largest tabulated degrees of freedom not above degrees."""
    assert degrees >= 1
    return T_95[max(d for d in T_95 if d <= degrees)]


def run_window(path, frame, warmup_s):
    """Return (start, end) of the measured window: warm-up to the end of the run, from config.txt when present."""
    config = os.path.join(os.path.dirname(path), "config.txt")
    started = duration = None
    if os.path.isfile(config):
        text = open(config).read()
        started_match = re.search(r"started=(\S+)", text)
        duration_match = re.search(r"duration_s=(\d+)", text)
        if started_match and duration_match:
            started = pd.Timestamp(started_match.group(1)).timestamp()
            duration = int(duration_match.group(1))
    if started is None:
        started, duration = frame["end_time"].min(), frame["end_time"].max() - frame["end_time"].min()
    return started + warmup_s, started + duration


def measured(path, frame, warmup_s):
    """Split one run into (requests started in the window, requests completed in the window, window seconds).

    Latency uses start time so long requests near the end are not cut off; throughput uses completion time.
    """
    start, end = run_window(path, frame, warmup_s)
    started_at = frame["end_time"] - frame["response_time_ms"] / 1000
    by_start = frame[(started_at >= start) & (started_at <= end)]
    by_end = frame[(frame["end_time"] >= start) & (frame["end_time"] <= end)]
    return by_start, by_end, max(end - start, 1.0)


def summarize_repetition(path, warmup_s):
    """Per request name: count, throughput, mean, p95, p99 and error rate for one repetition."""
    frame = pd.read_csv(path)
    if frame.empty:
        return pd.DataFrame()
    window, completed, measured_s = measured(path, frame, warmup_s)
    rows = []
    for name, group in window.groupby("name"):
        ok = group[group["ok"] == 1]["response_time_ms"]
        done = completed[(completed["name"] == name) & (completed["ok"] == 1)]
        rows.append({
            "name": name,
            "requests": len(group),
            "throughput_per_s": len(done) / measured_s,
            "mean_ms": ok.mean() if len(ok) else math.nan,
            "median_ms": ok.median() if len(ok) else math.nan,
            "std_ms": ok.std(ddof=1) if len(ok) > 1 else math.nan,
            "p95_ms": ok.quantile(0.95) if len(ok) else math.nan,
            "p99_ms": ok.quantile(0.99) if len(ok) else math.nan,
            "error_rate": 1 - len(ok) / len(group),
        })
    return pd.DataFrame(rows)


def load_experiment(experiment_dir, warmup_s):
    """Collect every repetition of every level into one table."""
    tables = []
    for level in sorted(os.listdir(experiment_dir)):
        level_dir = os.path.join(experiment_dir, level)
        if not os.path.isdir(level_dir):
            continue
        for rep in sorted(os.listdir(level_dir)):
            path = os.path.join(level_dir, rep, "requests.csv")
            if os.path.isfile(path):
                table = summarize_repetition(path, warmup_s)
                tables.append(table.assign(level=level, rep=rep))
    if not tables:
        sys.exit(f"no requests.csv files under {experiment_dir}")
    return pd.concat(tables, ignore_index=True)


def aggregate(per_rep):
    """Mean of each metric across repetitions, with the 95% CI half-width."""
    metrics = ["throughput_per_s", "mean_ms", "median_ms", "std_ms", "p95_ms", "p99_ms", "error_rate"]
    rows = []
    for (level, name), group in per_rep.groupby(["level", "name"]):
        row = {"level": level, "name": name, "repetitions": len(group), "requests": int(group["requests"].sum())}
        for metric in metrics:
            values = group[metric].dropna()
            count = len(values)
            row[metric] = values.mean()
            row[f"{metric}_ci95"] = t_critical(count - 1) * values.std(ddof=1) / math.sqrt(count) if count > 1 else math.nan
        rows.append(row)
    summary = pd.DataFrame(rows)
    numeric = pd.to_numeric(summary["level"], errors="coerce")
    return summary.assign(sort_key=numeric.fillna(0)).sort_values(["name", "sort_key", "level"]).drop(columns="sort_key")


def plot(summary, experiment_dir, x_label):
    """One chart per request type: mean latency with 95% CI bars, plus mean p95."""
    for name, group in summary.groupby("name"):
        figure, axis = plt.subplots(figsize=(6, 4))
        axis.errorbar(group["level"], group["mean_ms"], yerr=group["mean_ms_ci95"], marker="o", capsize=4, label="mean")
        axis.errorbar(group["level"], group["p95_ms"], yerr=group["p95_ms_ci95"], marker="s", capsize=4, label="p95")
        axis.set_xlabel(x_label)
        axis.set_ylabel("Response time (ms)")
        axis.set_title(name)
        axis.grid(alpha=0.3)
        axis.legend()
        figure.tight_layout()
        file_name = re.sub(r"[^A-Za-z0-9]+", "_", name).strip("_") + ".png"
        figure.savefig(os.path.join(experiment_dir, file_name), dpi=150)
        plt.close(figure)


def main():
    """Parse arguments, summarize the experiment and write the CSV and charts."""
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("experiment", help="folder name under results/")
    parser.add_argument("--warmup", type=float, default=30, help="seconds dropped from the start of each run")
    parser.add_argument("--x-label", default="Factor level")
    args = parser.parse_args()
    if args.warmup < 0:
        sys.exit("--warmup must not be negative")

    experiment_dir = os.path.join(RESULTS_DIR, args.experiment)
    if not os.path.isdir(experiment_dir):
        sys.exit(f"{experiment_dir} does not exist")
    summary = aggregate(load_experiment(experiment_dir, args.warmup))
    summary.to_csv(os.path.join(experiment_dir, "summary.csv"), index=False, float_format="%.6f")
    plot(summary, experiment_dir, args.x_label)
    print(summary.to_string(index=False, float_format=lambda v: f"{v:.1f}"))


if __name__ == "__main__":
    main()
