# Load generator image: Locust, the analysis libraries, and the tools scripts/run_experiment.sh calls
FROM python:3.12-slim

RUN apt-get update \
    && apt-get install -y --no-install-recommends bash curl openssh-client \
    && rm -rf /var/lib/apt/lists/*
COPY loadgen/requirements.txt /tmp/loadgen-requirements.txt
COPY analysis/requirements.txt /tmp/analysis-requirements.txt
RUN pip install --no-cache-dir -r /tmp/loadgen-requirements.txt -r /tmp/analysis-requirements.txt
# Matches the host user that owns the mounted repository; ssh needs a real account for its config lookup
RUN useradd --create-home --uid 1000 runner

WORKDIR /work
