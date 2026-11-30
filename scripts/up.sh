#!/bin/bash
# Fail immediately if a command exits with a non-zero status
set -e

# Use the TAG environment variable if provided, otherwise default to 1.0.0
TAG=${TAG:-1.0.0}

echo "=== Setting up ShopLite (Tag: $TAG) ==="

# 1. Create networks and volume (only if they are missing)
docker network inspect frontend-net >/dev/null 2>&1 || docker network create frontend-net
docker network inspect backend-net >/dev/null 2>&1 || docker network create --internal backend-net
docker volume inspect pgdata >/dev/null 2>&1 || docker volume create pgdata

# Helper function to wait for a container to become healthy
wait_for_health() {
  local container=$1
  local timeout=60
  local i=0

  echo -n "Waiting for $container to become healthy..."
  while [ $i -lt $timeout ]; do
    # Check Docker's internal health status
    status=$(docker inspect --format '{{.State.Health.Status}}' "$container" 2>/dev/null || echo "missing")
    if [ "$status" = "healthy" ]; then
      echo " Ready!"
      return 0
    fi
    sleep 1
    i=$((i+1))
  done

  echo " FAILED."
  echo "--- Last 20 log lines from $container ---"
  docker logs --tail 20 "$container"
  exit 1
}

# 2. Start Postgres Database
docker rm -f postgres 2>/dev/null || true
docker run -d --name postgres \
  --network backend-net \
  --restart unless-stopped \
  -v pgdata:/var/lib/postgresql/data \
  -v "$(pwd)/db/init.sql:/docker-entrypoint-initdb.d/init.sql:ro" \
  --env-file .env \
  postgres:17-alpine --health-cmd pg_isready

wait_for_health postgres

# 3. Start Backends and attach them to both networks
for svc in catalog inventory orders; do
  docker rm -f "$svc" 2>/dev/null || true
  docker run -d --name "$svc" \
    --network backend-net \
    --restart unless-stopped \
    --env-file .env \
    "shop-${svc}:$TAG"
  
  # Connect backend to the frontend network so Nginx can proxy to it
  docker network connect frontend-net "$svc"
done

wait_for_health catalog
wait_for_health inventory
wait_for_health orders

# 4. Start Frontend
docker rm -f frontend 2>/dev/null || true
docker run -d --name frontend \
  --network frontend-net \
  -p 80:80 \
  --restart unless-stopped \
  -e SERVER_NAME="${SERVER_NAME:-shoplite.test}" \
  "shop-frontend:$TAG"

wait_for_health frontend

echo "=== ShopLite is successfully running! ==="