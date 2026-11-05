"""Shared Locust setup: writes one CSV row per request so the analysis can compute means,
percentiles and confidence intervals from raw data (Locust's own CSVs keep only aggregates).

Output: $RESULT_DIR/requests.csv  (RESULT_DIR defaults to results/adhoc)
"""
import csv
import os
import time

from locust import events

RESULT_DIR = os.getenv("RESULT_DIR", "results/adhoc")
CSV_HEADER = ["end_time", "name", "method", "response_time_ms", "status", "ok", "bytes", "active_users", "error"]

state = {"file": None, "writer": None, "runner": None}


@events.test_start.add_listener
def open_log(environment, **kwargs):
    """Create the per-request CSV when the test starts."""
    os.makedirs(RESULT_DIR, exist_ok=True)
    state["file"] = open(os.path.join(RESULT_DIR, "requests.csv"), "w", newline="")
    state["writer"] = csv.writer(state["file"])
    state["writer"].writerow(CSV_HEADER)
    state["runner"] = environment.runner


@events.request.add_listener
def log_request(request_type, name, response_time, response_length, response=None, exception=None, **kwargs):
    """Append one row per completed request, including failures."""
    writer = state["writer"]
    if writer is None:
        return
    status = getattr(response, "status_code", 0) if response is not None else 0
    active_users = state["runner"].user_count if state["runner"] else ""
    error = "" if exception is None else str(exception)[:200].replace("\n", " ")
    writer.writerow([f"{time.time():.3f}", name, request_type, f"{response_time:.1f}", status,
                     int(exception is None), response_length or 0, active_users, error])


@events.test_stop.add_listener
def close_log(environment, **kwargs):
    """Flush and close the CSV when the test stops."""
    if state["file"] is not None:
        state["file"].close()
        state["file"] = None
        state["writer"] = None
