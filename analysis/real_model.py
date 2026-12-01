"""E3 real-model results: generation time per cell with 95% CIs, availability, and the mock LLM calibration.

    python analysis/real_model.py [results/real-model-final/campaigns.csv] [results/real-model/notes_text.csv]

Writes summary.csv and calibration.txt next to the campaigns file.
Calibration fits, over completed runs, one campaign's time as 3 sequential calls of
    MOCK_DELAY_S + MOCK_DELAY_PER_QUESTION_S * questions per call + MOCK_DELAY_PER_KCHAR_S * notes kchars
"""
import math
import os
import sys

import numpy as np
import pandas as pd

CALLS_PER_CAMPAIGN = 3
QUESTIONS = {"quest": 15, "odyssey": 30, "saga": 45}
# Two-sided 95% t values for small samples
T95 = {1: 12.706, 2: 4.303, 3: 3.182, 4: 2.776, 5: 2.571, 6: 2.447, 7: 2.365, 8: 2.306, 9: 2.262}


def ci95(values):
    """Half-width of the 95% t interval of the mean; NaN for fewer than 2 values."""
    n = len(values)
    if n < 2:
        return math.nan
    return T95.get(n - 1, 1.96) * values.std(ddof=1) / math.sqrt(n)


def summarize(runs):
    """One row per (time limit, length, notes): runs, availability, mean time with CI, questions saved."""
    rows = []
    for (timeout_s, length, notes), group in runs.groupby(["gunicorn_timeout_s", "campaign_length", "notes"]):
        ok = group[group["ok"]]
        rows.append({
            "gunicorn_timeout_s": timeout_s, "campaign_length": length, "notes": notes,
            "characters": group["characters"].iloc[0], "runs": len(group),
            "availability_pct": 100 * group["ok"].mean(),
            "mean_s": ok["total_s"].mean(), "ci95_s": ci95(ok["total_s"]),
            "min_s": group["total_s"].min(), "max_s": group["total_s"].max(),
            "questions_saved_pct": 100 * group["questions_stored"].sum() / (len(group) * QUESTIONS[length]),
        })
    return pd.DataFrame(rows).sort_values(["gunicorn_timeout_s", "campaign_length", "characters"], ascending=[False, True, True])


def calibrate(runs):
    """Least-squares fit of per-call delay terms from completed runs; drops the kchar term if notes size never varies."""
    ok = runs[runs["ok"]]
    per_call_questions = ok["campaign_length"].map(QUESTIONS) / CALLS_PER_CAMPAIGN
    kchars = ok["characters"] / 1000
    columns = [np.full(len(ok), CALLS_PER_CAMPAIGN), CALLS_PER_CAMPAIGN * per_call_questions]
    names = ["MOCK_DELAY_S", "MOCK_DELAY_PER_QUESTION_S"]
    if kchars.nunique() > 1:
        columns.append(CALLS_PER_CAMPAIGN * kchars)
        names.append("MOCK_DELAY_PER_KCHAR_S")
    design = np.column_stack(columns)
    coef, *_ = np.linalg.lstsq(design, ok["total_s"].to_numpy(), rcond=None)
    fitted = design @ coef
    residual = ok["total_s"].to_numpy() - fitted
    r2 = 1 - (residual ** 2).sum() / ((ok["total_s"] - ok["total_s"].mean()) ** 2).sum()
    lines = [f"completed runs used: {len(ok)}", f"R^2: {r2:.3f}", f"max abs residual: {abs(residual).max():.1f} s", ""]
    for name, value in zip(names, coef):
        note = "  (negative: clip to 0 and refit without this term)" if value < 0 else ""
        lines.append(f"{name}={value:.4f}{note}")
    if "MOCK_DELAY_PER_KCHAR_S" not in names:
        lines.append("MOCK_DELAY_PER_KCHAR_S=0  (notes size did not vary in these runs, so it cannot be fitted)")
    return "\n".join(lines)


def main():
    campaigns_csv = sys.argv[1] if len(sys.argv) > 1 else "results/real-model-final/campaigns.csv"
    notes_csv = sys.argv[2] if len(sys.argv) > 2 else "results/real-model/notes_text.csv"
    runs = pd.read_csv(campaigns_csv)
    notes = pd.read_csv(notes_csv)[["file", "characters"]].rename(columns={"file": "notes"})
    runs = runs.merge(notes, on="notes", how="left")
    if runs["characters"].isna().any():
        missing = sorted(runs.loc[runs["characters"].isna(), "notes"].unique())
        raise SystemExit(f"no character count for {missing} in {notes_csv}")
    # Available = a success response with every expected question saved, inside the time limit
    runs["ok"] = (runs["http_status"] == 201) & (runs["questions_stored"] == runs["campaign_length"].map(QUESTIONS))

    out_dir = os.path.dirname(campaigns_csv)
    summary = summarize(runs)
    summary.to_csv(os.path.join(out_dir, "summary.csv"), index=False, float_format="%.2f")
    calibration = calibrate(runs)
    with open(os.path.join(out_dir, "calibration.txt"), "w") as f:
        f.write(calibration + "\n")
    with pd.option_context("display.width", 160, "display.max_columns", 20):
        print(summary.to_string(index=False, float_format=lambda v: f"{v:.1f}"))
    print("\nmock calibration\n" + calibration)


if __name__ == "__main__":
    main()
