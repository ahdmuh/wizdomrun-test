"""Workload 1: campaign generation (the LLM path).

Each simulated user loops: create a campaign, then upload notes so the backend makes the
3 LLM calls and stores the questions. Concurrency = number of Locust users (-u).

Settings (environment variables):
  CAMPAIGN_LENGTH  quest | odyssey | saga          (default quest)
  NOTES_PDF        path to the notes PDF to upload (default notes/notes_1p.pdf)
  SEED_USERS       users that exist in the DB; seed first with scripts/seed.sh (default 100)
  SAME_FILENAME    1 = every upload is named notes.pdf, to reproduce the /tmp collision bug
  REQUEST_TIMEOUT  seconds before a generation counts as failed (default 120)
"""
import itertools
import os
import uuid

from locust import HttpUser, constant, task

import common  # noqa: F401  (registers the per-request CSV logger)

CAMPAIGN_LENGTH = os.getenv("CAMPAIGN_LENGTH", "quest")
NOTES_PDF = os.getenv("NOTES_PDF", os.path.join(os.path.dirname(__file__), "notes", "notes_1p.pdf"))
SEED_USERS = int(os.getenv("SEED_USERS", "100"))
SAME_FILENAME = os.getenv("SAME_FILENAME") == "1"
REQUEST_TIMEOUT = float(os.getenv("REQUEST_TIMEOUT", "120"))
CAMPAIGN_LENGTHS = ("quest", "odyssey", "saga")

if CAMPAIGN_LENGTH not in CAMPAIGN_LENGTHS:
    raise SystemExit(f"CAMPAIGN_LENGTH must be one of {CAMPAIGN_LENGTHS}, got {CAMPAIGN_LENGTH!r}")
if SEED_USERS <= 0 or REQUEST_TIMEOUT <= 0:
    raise SystemExit("SEED_USERS and REQUEST_TIMEOUT must be positive")
if not os.path.isfile(NOTES_PDF):
    raise SystemExit(f"{NOTES_PDF} not found; generate it with: python3 loadgen/make_notes_pdf.py")

with open(NOTES_PDF, "rb") as f:
    PDF_BYTES = f.read()

user_ids = itertools.count()


class CampaignGenerator(HttpUser):
    wait_time = constant(1)

    def on_start(self):
        """Give each simulated player its own seeded user, spread across all seeded users."""
        n = next(user_ids)
        self.user_id = f"u{n % SEED_USERS}"
        self.headers = {"X-Test-User": self.user_id}

    @task
    def generate_campaign(self):
        """Create a campaign, then generate its questions from the uploaded notes."""
        title = f"load-{uuid.uuid4().hex[:16]}"
        with self.client.post(
            "/campaigns/create",
            json={"userID": self.user_id, "title": title, "campaignLength": CAMPAIGN_LENGTH, "currLevel": 1},
            headers=self.headers, name="POST /campaigns/create", catch_response=True,
        ) as r:
            if r.status_code != 201:
                r.failure(f"create campaign {r.status_code}: {r.text[:120]}")
                return
            campaign_id = r.json()["campaignID"]

        filename = "notes.pdf" if SAME_FILENAME else f"notes-{uuid.uuid4().hex[:12]}.pdf"
        with self.client.post(
            "/questions/create",
            files={"file": (filename, PDF_BYTES, "application/pdf")},
            data={"campaignID": str(campaign_id)},
            headers=self.headers, name=f"POST /questions/create [{CAMPAIGN_LENGTH}]",
            timeout=REQUEST_TIMEOUT, catch_response=True,
        ) as r:
            if r.status_code != 201:
                r.failure(f"generate {r.status_code}: {r.text[:120]}")
