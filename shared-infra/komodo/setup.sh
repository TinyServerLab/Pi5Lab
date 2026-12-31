#!/usr/bin/env bash
# Prepares this folder for Komodo. Starts nothing and changes no other app.
# Safe to run again: existing core.env / periphery.env are kept.
set -euo pipefail
cd "$(dirname "$0")"

fail() { echo "STOP: $*" >&2; exit 1; }

command -v docker >/dev/null || fail "Docker is not installed."
command -v openssl >/dev/null || fail "openssl is not installed."
docker info >/dev/null 2>&1 || fail "Cannot reach Docker. Is it running, and is your user in the docker group?"
docker network inspect shared-web >/dev/null 2>&1 || fail "Network shared-web not found. Start shared-infra/caddy first."

if [ ! -f core.env ]; then
  # An older Komodo could share these names. Never start on top of it.
  found="$(docker ps -a --format '{{.Names}} ({{.Image}})' | grep -i komodo || true)
$(docker volume ls --format '{{.Name}} (volume)' | grep -i komodo || true)"
  if [ -n "${found//[[:space:]]/}" ]; then
    echo "$found" >&2
    fail "Komodo is already on this Pi. Follow 'Already running Komodo?' in the README instead."
  fi
  umask 077
  admin_password="$(openssl rand -hex 16)"
  awk -v db="$(openssl rand -hex 32)" -v jwt="$(openssl rand -hex 32)" -v admin="$admin_password" '
    /^KOMODO_DATABASE_PASSWORD=/   { print "KOMODO_DATABASE_PASSWORD=" db; next }
    /^KOMODO_JWT_SECRET=/          { print "KOMODO_JWT_SECRET=" jwt; next }
    /^KOMODO_INIT_ADMIN_PASSWORD=/ { print "KOMODO_INIT_ADMIN_PASSWORD=" admin; next }
    { print }' core.env.example > core.env
  echo "Wrote core.env with random secrets."
  echo "The first login (user: admin) is KOMODO_INIT_ADMIN_PASSWORD in core.env."
else
  echo "core.env exists, kept."
fi

if [ ! -f periphery.env ]; then
  umask 077
  cp periphery.env.example periphery.env
  echo "Wrote periphery.env."
else
  echo "periphery.env exists, kept."
fi
chmod 600 core.env periphery.env

docker compose --env-file core.env --env-file periphery.env config --quiet
echo "Compose file is valid. Start it with:"
echo "  docker compose --env-file core.env --env-file periphery.env up -d"
