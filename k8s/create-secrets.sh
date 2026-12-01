#!/usr/bin/env bash
# Creates (or updates) the Kubernetes Secrets for the to-do app from the
# project's .env file. Nothing secret is written to disk or printed.
#
#   ./k8s/create-secrets.sh            # uses ./.env
#   ./k8s/create-secrets.sh path/.env  # uses another file
#
# Required keys in the .env file: MONGO_USER, MONGO_PASSWORD, ME_USER, ME_PASSWORD
set -euo pipefail

ENV_FILE="${1:-.env}"
NAMESPACE="todo-app"

if [[ ! -f "$ENV_FILE" ]]; then
  echo "error: $ENV_FILE not found (copy .env.example to .env and fill it in)" >&2
  exit 1
fi

# Read KEY=VALUE lines without executing the file.
get() {
  local value
  value="$(grep -E "^$1=" "$ENV_FILE" | tail -n1 | cut -d= -f2-)"
  value="${value%\"}"; value="${value#\"}"; value="${value%\'}"; value="${value#\'}"
  if [[ -z "$value" ]]; then
    echo "error: $1 is missing or empty in $ENV_FILE" >&2
    exit 1
  fi
  printf '%s' "$value"
}

MONGO_USER="$(get MONGO_USER)"
MONGO_PASSWORD="$(get MONGO_PASSWORD)"
ME_USER="$(get ME_USER)"
ME_PASSWORD="$(get ME_PASSWORD)"

# Characters such as @ : / ? # in a password must be percent-encoded inside a URL.
urlencode() { python3 -c 'import sys, urllib.parse; print(urllib.parse.quote(sys.argv[1], safe=""))' "$1"; }
U="$(urlencode "$MONGO_USER")"
P="$(urlencode "$MONGO_PASSWORD")"

MONGO_URL="mongodb://${U}:${P}@mongodb.${NAMESPACE}.svc.cluster.local:27017/?authSource=admin"

# 1. MongoDB root user (read by the mongo image on FIRST start of an empty volume)
kubectl create secret generic mongo-credentials -n "$NAMESPACE" \
  --from-literal=MONGO_INITDB_ROOT_USERNAME="$MONGO_USER" \
  --from-literal=MONGO_INITDB_ROOT_PASSWORD="$MONGO_PASSWORD" \
  --dry-run=client -o yaml | kubectl apply -f -

# 2. Connection string for the Express API
kubectl create secret generic api-secret -n "$NAMESPACE" \
  --from-literal=MONGO_URL="$MONGO_URL" \
  --dry-run=client -o yaml | kubectl apply -f -

# 3. Mongo Express: DB connection + its own login page credentials
kubectl create secret generic mongo-express-secret -n "$NAMESPACE" \
  --from-literal=ME_CONFIG_MONGODB_URL="$MONGO_URL" \
  --from-literal=ME_CONFIG_BASICAUTH_USERNAME="$ME_USER" \
  --from-literal=ME_CONFIG_BASICAUTH_PASSWORD="$ME_PASSWORD" \
  --from-literal=ME_CONFIG_SITE_SESSIONSECRET="$(openssl rand -hex 32)" \
  --dry-run=client -o yaml | kubectl apply -f -

echo "Secrets ready in namespace $NAMESPACE:"
kubectl get secrets -n "$NAMESPACE"
