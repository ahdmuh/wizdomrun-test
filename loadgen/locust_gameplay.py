"""Workloads 2 and 3: gameplay and data persistence (the DB path).

Each simulated user picks a seeded campaign and performs the requests the Unity client makes
while playing: load the campaign, its questions, answers and stats, then record answers.
Run against a seeded DB (scripts/seed.sh) and pass the same numbers here.

Settings (environment variables):
  SEED_CAMPAIGNS, SEED_USERS, SEED_Q   must match the seed (defaults 100, 100, 15)
  INCLUDE_GLOBAL  1 = also call /questions/unanswered, which returns rows for ALL users.
                  Leave off at large scales unless you are measuring that endpoint on purpose.
  THINK_TIME      seconds a player waits between actions (default 1)
"""
import os
import random

from locust import HttpUser, between, task

import common  # noqa: F401  (registers the per-request CSV logger)

SEED_CAMPAIGNS = int(os.getenv("SEED_CAMPAIGNS", "100"))
SEED_USERS = int(os.getenv("SEED_USERS", "100"))
SEED_Q = int(os.getenv("SEED_Q", "15"))
INCLUDE_GLOBAL = os.getenv("INCLUDE_GLOBAL") == "1"
THINK_TIME = float(os.getenv("THINK_TIME", "1"))

if min(SEED_CAMPAIGNS, SEED_USERS, SEED_Q) <= 0 or THINK_TIME < 0:
    raise SystemExit("SEED_CAMPAIGNS, SEED_USERS and SEED_Q must be positive and THINK_TIME not negative")


class Player(HttpUser):
    wait_time = between(THINK_TIME * 0.5, THINK_TIME * 1.5)

    def on_start(self):
        """Start on a random seeded campaign."""
        self.pick_campaign()

    def pick_campaign(self):
        """Switch to a random seeded campaign and derive its owner and question ids."""
        # Matches scripts/sql/seed.sql: campaign c belongs to user u{c % users}; its questions are (c-1)*q+1 .. c*q
        self.campaign_id = random.randint(1, SEED_CAMPAIGNS)
        self.user_id = f"u{self.campaign_id % SEED_USERS}"
        self.headers = {"X-Test-User": self.user_id}
        first = (self.campaign_id - 1) * SEED_Q + 1
        self.question_ids = list(range(first, first + SEED_Q))

    def get(self, path, name):
        """GET as the campaign's owner, grouped under name in the results."""
        self.client.get(path, headers=self.headers, name=name)

    @task(1)
    def open_campaign_list(self):
        """Main menu: list the player's campaigns."""
        self.get(f"/campaigns/{self.user_id}", "GET /campaigns/<userID>")

    @task(2)
    def open_campaign(self):
        """Enter a campaign: load it, the player's stats and its questions."""
        self.pick_campaign()
        self.get(f"/campaigns/single/{self.campaign_id}", "GET /campaigns/single/<id>")
        self.get(f"/stats/{self.campaign_id}", "GET /stats/<campaignID>")
        self.get(f"/questions/{self.campaign_id}", "GET /questions/<campaignID>")

    @task(6)
    def answer_question(self):
        """Combat turn: load a question's answers, then record the player's answer."""
        qid = random.choice(self.question_ids)
        self.get(f"/questions/answers/{qid}", "GET /questions/answers/<questionID>")
        self.client.put(f"/questions/answer/{qid}", json={"gotCorrect": random.random() < 0.7},
                        headers=self.headers, name="PUT /questions/answer/<questionID>")

    @task(1)
    def update_progress(self):
        """Level change: save campaign progress."""
        self.client.put(f"/campaigns/update/{self.campaign_id}", json={"currLevel": random.randint(1, 3)},
                        headers=self.headers, name="PUT /campaigns/update/<id>")

    @task(1)
    def unanswered(self):
        """Global query across all users; only runs when INCLUDE_GLOBAL=1."""
        if INCLUDE_GLOBAL:
            self.get("/questions/unanswered", "GET /questions/unanswered")
