"""Client experiment: summarize a FrameTimeLogger CSV per scene and memory growth over the session.

    python3 analysis/frametime.py <frametime_*.csv> [window_s]

Frame times are autocorrelated, so CIs use batch means: the session is cut into window_s windows (default 10 s)
and the 95% t-interval is taken over the window means. Writes <csv>.summary.csv beside the log.
Standard library only, so it runs on the client machine.
"""
import csv
import math
import statistics
import sys

STUTTER_MS = 33.3
TARGET_MS = 16.7
WARMUP_S = 5.0
T95 = {1: 12.706, 2: 4.303, 3: 3.182, 4: 2.776, 5: 2.571, 6: 2.447, 7: 2.365, 8: 2.306, 9: 2.262, 10: 2.228,
       15: 2.131, 20: 2.086, 30: 2.042, 60: 2.000}


def t_value(degrees):
    """Two-sided 95% t value, using the nearest tabled degrees of freedom at or below."""
    assert degrees >= 1, "need at least 2 windows"
    keys = [k for k in sorted(T95) if k <= degrees]
    return T95[keys[-1]] if degrees <= 60 else 1.96


def percentile(sorted_values, fraction):
    """Nearest-rank percentile of an already sorted list."""
    assert sorted_values, "empty sample"
    assert 0 < fraction <= 1, "fraction out of range"
    return sorted_values[min(len(sorted_values) - 1, math.ceil(fraction * len(sorted_values)) - 1)]


def batch_ci(rows, window_s, column):
    """Mean of column over windows of window_s seconds, with the 95% CI half-width across window means."""
    assert window_s > 0, "window must be positive"
    windows = {}
    for row in rows:
        windows.setdefault(int(row["t_s"] // window_s), []).append(row[column])
    means = [statistics.fmean(values) for values in windows.values() if len(values) > 1]
    if len(means) < 2:
        return statistics.fmean(row[column] for row in rows), math.nan, len(means)
    return statistics.fmean(means), t_value(len(means) - 1) * statistics.stdev(means) / math.sqrt(len(means)), len(means)


def scene_summary(scene, rows, window_s):
    """Frame time distribution, stutter share and GPU time for one scene."""
    frames = sorted(row["frame_ms"] for row in rows)
    assert frames, f"no frames for {scene}"
    mean, ci, windows = batch_ci(rows, window_s, "frame_ms")
    gpu = [row["gpu_frame_ms"] for row in rows if row["gpu_frame_ms"] >= 0]
    return {
        "scene": scene, "seconds": round(rows[-1]["t_s"] - rows[0]["t_s"], 1), "frames": len(frames),
        "windows": windows, "frame_ms_mean": round(mean, 2), "frame_ms_ci95": round(ci, 2),
        "frame_ms_median": round(percentile(frames, 0.5), 2), "frame_ms_p95": round(percentile(frames, 0.95), 2),
        "frame_ms_p99": round(percentile(frames, 0.99), 2), "fps_mean": round(1000 / mean, 1),
        "over_16_7ms_pct": round(100 * sum(f > TARGET_MS for f in frames) / len(frames), 2),
        "over_33_3ms_pct": round(100 * sum(f > STUTTER_MS for f in frames) / len(frames), 2),
        "gpu_ms_mean": round(statistics.fmean(gpu), 2) if gpu else "",
    }


def memory_trend(rows):
    """Least-squares slope of allocated memory (MB per minute) with its 95% CI; a positive slope suggests growth."""
    assert len(rows) > 2, "too few samples for a trend"
    xs = [row["t_s"] / 60 for row in rows]
    ys = [row["allocated_mb"] for row in rows]
    x_mean, y_mean = statistics.fmean(xs), statistics.fmean(ys)
    sxx = sum((x - x_mean) ** 2 for x in xs)
    slope = sum((x - x_mean) * (y - y_mean) for x, y in zip(xs, ys)) / sxx
    residuals = [y - (y_mean + slope * (x - x_mean)) for x, y in zip(xs, ys)]
    stderr = math.sqrt(sum(r * r for r in residuals) / (len(xs) - 2) / sxx)
    return slope, 1.96 * stderr, ys[0], ys[-1]


def load(path):
    """Read the log, dropping the first WARMUP_S seconds of each scene (loading frames)."""
    rows, scene_start = [], {}
    with open(path, newline="") as f:
        for raw in csv.DictReader(f):
            row = {key: (raw[key] if key == "scene" else float(raw[key])) for key in raw}
            start = scene_start.setdefault(row["scene"], row["t_s"])
            if row["t_s"] - start >= WARMUP_S:
                rows.append(row)
    if not rows:
        raise SystemExit(f"{path}: no frames after warmup")
    return rows


def main():
    if len(sys.argv) < 2:
        raise SystemExit(__doc__)
    path = sys.argv[1]
    window_s = float(sys.argv[2]) if len(sys.argv) > 2 else 10.0
    rows = load(path)
    scenes = {}
    for row in rows:
        scenes.setdefault(row["scene"], []).append(row)
    summary = [scene_summary(scene, scene_rows, window_s) for scene, scene_rows in scenes.items()]
    summary.append(scene_summary("ALL (gameplay + menus)", rows, window_s))
    with open(path + ".summary.csv", "w", newline="") as f:
        writer = csv.DictWriter(f, fieldnames=list(summary[0]))
        writer.writeheader()
        writer.writerows(summary)
    for entry in summary:
        print(entry)
    slope, ci, first, last = memory_trend(rows)
    print(f"allocated memory {first:.0f} MB -> {last:.0f} MB, slope {slope:.2f} +/- {ci:.2f} MB/min (95% CI)")


if __name__ == "__main__":
    main()
