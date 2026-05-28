#!/usr/bin/env bash
set -euo pipefail

docker compose logs --tail=200 -f assistant-gateway-stub hermes-matrix-gateway
