#!/usr/bin/env bash
# Performs and verifies a zero-downtime RollingUpdate (and rollback) on deploy/api
# in namespace todo-app while polling http://api:3000/health continuously from deploy/web.
set -euo pipefail

NS="todo-app"
POLL_LOG="/tmp/todo-rollout-poll.log"

echo "=== 1. Initial Deployment, ReplicaSets, and Rollout History ==="
kubectl get deploy api -n "$NS" -o wide
kubectl get rs -n "$NS" -l app.kubernetes.io/name=api
kubectl rollout history deploy/api -n "$NS"

echo
echo "=== 2. Starting continuous in-cluster health probe during RollingUpdate ==="
rm -f "$POLL_LOG"
kubectl exec -n "$NS" deploy/web -- sh -c '
  trap "exit 0" TERM INT PIPE
  i=0
  while [ "$i" -lt 180 ]; do
    if ! wget -qO- -T 2 http://api.todo-app.svc.cluster.local:3000/health >/dev/null 2>&1; then
      echo "FAIL"
    else
      echo "OK"
    fi
    i=$((i + 1))
    sleep 0.5
  done
' > "$POLL_LOG" 2>/dev/null &
POLL_PID=$!

cleanup() {
  kill "$POLL_PID" 2>/dev/null || true
}
trap cleanup EXIT

TAG="rollout-$(date +%s)"
echo "=== 3. Triggering RollingUpdate on deploy/api (ROLLOUT_MARKER=$TAG) ==="
kubectl set env deploy/api -n "$NS" ROLLOUT_MARKER="$TAG"
kubectl annotate deploy/api -n "$NS" kubernetes.io/change-cause="Zero-downtime rolling update test ($TAG)" --overwrite
kubectl rollout status deploy/api -n "$NS" --timeout=120s

echo
echo "=== 4. ReplicaSets and Rollout History after update ==="
kubectl get rs -n "$NS" -l app.kubernetes.io/name=api
kubectl rollout history deploy/api -n "$NS"

echo
echo "=== 5. Rolling back with kubectl rollout undo ==="
kubectl rollout undo deploy/api -n "$NS"
kubectl rollout status deploy/api -n "$NS" --timeout=120s

kill "$POLL_PID" 2>/dev/null || true
wait "$POLL_PID" 2>/dev/null || true

echo
echo "=== 6. Zero-downtime probe summary ==="
TOTAL="$(wc -l < "$POLL_LOG" | tr -d ' ')"
FAILS="$(grep -c 'FAIL' "$POLL_LOG" || true)"
echo "Requests sent during rollout + undo: $TOTAL | Failures: $FAILS"
if [[ "$FAILS" -gt 0 ]]; then
  exit 1
fi
