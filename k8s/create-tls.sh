#!/usr/bin/env bash
# Creates a SELF-SIGNED TLS certificate for todo.local and stores it in the
# Kubernetes Secret "todo-tls" (type kubernetes.io/tls) that ingress.yaml uses.
# For local learning only: browsers will warn "not trusted" (click Advanced -> proceed).
# The key/cert are generated in a temp dir, loaded into the cluster, then deleted;
# nothing is written into the repo.
#
#   ./k8s/create-tls.sh [host]     # default host: todo.local
set -euo pipefail

HOST="${1:-todo.local}"
NAMESPACE="todo-app"
DIR="$(mktemp -d)"
trap 'rm -rf "$DIR"' EXIT

openssl req -x509 -nodes -newkey rsa:2048 -days 365 \
  -keyout "$DIR/tls.key" -out "$DIR/tls.crt" \
  -subj "/CN=${HOST}" \
  -addext "subjectAltName=DNS:${HOST}" 2>/dev/null

kubectl create secret tls todo-tls -n "$NAMESPACE" \
  --cert="$DIR/tls.crt" --key="$DIR/tls.key" \
  --dry-run=client -o yaml | kubectl apply -f -

kubectl get secret todo-tls -n "$NAMESPACE"
