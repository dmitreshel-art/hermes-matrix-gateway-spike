FROM python:3.11-slim

ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1

RUN apt-get update \
    && apt-get install -y --no-install-recommends \
       libolm-dev \
       ca-certificates \
       curl \
    && rm -rf /var/lib/apt/lists/*

# Hermes Matrix extra pulls Matrix dependencies used by the official gateway.
RUN pip install --no-cache-dir 'hermes-agent[matrix]'

CMD ["hermes", "gateway"]
