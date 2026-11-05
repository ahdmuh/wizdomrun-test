#!/bin/sh
# Create tables from the SQLAlchemy models (no-op if they exist), then start gunicorn
# the same way production does (Procfile: gunicorn -w 4).
set -e

python - <<'EOF'
from app import create_app
from app.extensions import db
app = create_app()
with app.app_context():
    db.create_all()
print("schema ready")
EOF

exec gunicorn \
  -w "${GUNICORN_WORKERS:-4}" \
  --timeout "${GUNICORN_TIMEOUT:-30}" \
  -b 0.0.0.0:5000 \
  --access-logfile - \
  --access-logformat '%(t)s "%(r)s" %(s)s %(b)s %(M)sms' \
  app.run:app
