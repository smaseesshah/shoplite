#!/bin/bash
echo "Stopping and removing ShopLite containers..."

docker rm -f frontend catalog inventory orders postgres 2>/dev/null || true
docker network rm frontend-net backend-net 2>/dev/null || true

if [ "$1" == "--purge" ]; then
  echo "Purging database volume..."
  docker volume rm pgdata 2>/dev/null || true
fi

echo "Done."