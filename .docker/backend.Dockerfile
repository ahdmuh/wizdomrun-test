# Keeps backend/ and llm/ side by side; questions.py imports ../../../llm
FROM python:3.12-slim

WORKDIR /srv
COPY backend/requirements.txt backend/requirements.txt
RUN pip install --no-cache-dir -r backend/requirements.txt

COPY backend backend
COPY llm llm
COPY --from=docker backend-entrypoint.sh /srv/entrypoint.sh

WORKDIR /srv/backend
EXPOSE 5000
ENTRYPOINT ["sh", "/srv/entrypoint.sh"]
