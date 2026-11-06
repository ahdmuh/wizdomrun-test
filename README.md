<div align="center">

# Wizdom Run [Test Harness]

A performance test harness for *Wizdom Run*'s AI campaign generation, Flask API, and PostgreSQL database.

<p>
  <img alt="Python" src="https://img.shields.io/badge/Python-2F9E44?style=flat&logo=python&logoColor=white">
  <img alt="Self-Host" src="https://img.shields.io/badge/Self--Host-2496ED?style=flat&logo=docker&logoColor=white">
</p>

</div>

## About

This is a performance evaluation of *Wizdom Run*, a study game that turns uploaded notes into quiz-driven campaigns. The harness runs *Wizdom Run*'s backend in Docker the way production does, with PostgreSQL and either a mock LLM or Claude Haiku 5.5. Locust drives it from a separate machine while every request and the server's CPU and memory are logged, and a summary script turns the results into means, p95 values, and 95% confidence intervals. *Wizdom Run* itself is only changed by test switches that are off by default.

## Getting Started

| Path | Contents |
| --- | --- |
| `.docker/` | Compose files and Dockerfiles for the server stack and the load generator |
| `services/mockllm/` | OpenAI-compatible mock that returns questions in *Wizdom Run*'s format |
| `loadgen/` | Locust workloads and the notes PDF generator |
| `scripts/` | Seeding, experiment runs, resource sampling, and cleanup |
| `analysis/` | Summary statistics and charts from raw results |
| `vendor/wizdomrun/` | The system under test |
| `results/` | Measurement data, one folder per experiment, level, and repetition |

On the server, copy the template and set `BIND_ADDR` to an address the load machine can reach:

```bash
cp .env.template .env
docker compose --env-file .env -f .docker/docker-compose.yml up -d --build
scripts/seed.sh 100
```

On the load machine, copy the template and set `HOST` to the server's backend URL:

```bash
cp .env.template .env
docker compose --env-file .env -f .docker/loadgen-compose.yml up -d --build
docker compose --env-file .env -f .docker/loadgen-compose.yml exec loadgen python loadgen/notes.py
docker compose --env-file .env -f .docker/loadgen-compose.yml exec loadgen scripts/test.sh e1 llm-concurrency 5
docker compose --env-file .env -f .docker/loadgen-compose.yml exec loadgen python analysis/summarize.py llm-concurrency
```

Each run saves every request, Locust's summary, and the server's CPU and memory to `results/<experiment>/<level>/rep<n>/`.

To test against Claude Haiku 5.5 instead of the mock, set `ANTH_KEY` in `.env` and run `scripts/real_model.sh` with `HOST` and `SERVER_SSH` set. It copies the key to the server, generates 4 campaigns one at a time, and removes the key when it finishes.

`scripts/cleanup.sh <server> <load machine>` removes everything from both machines over SSH.

## Transparency

AI assisted with implementation, debugging, and refactoring. Human implementation, direction, review, testing, and product decisions guided the project.
