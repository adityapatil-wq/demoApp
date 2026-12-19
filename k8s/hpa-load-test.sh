#!/usr/bin/env bash
# Generates HTTP load against the `api` ClusterIP Service in `todo-app`,
# watches HPA scale-up and scale-down with `kubectl get hpa -w`, and cleans up.
set -euo pipefail

NS="todo-app"
LOAD_POD="hpa-load-gen"

WATCH_PID=""
cleanup() {
  if [[ -n "$WATCH_PID" ]]; then
    kill "$WATCH_PID" 2>/dev/null || true
  fi
  kubectl delete pod -n "$NS" "$LOAD_POD" --ignore-not-found >/dev/null 2>&1 || true
}
trap cleanup EXIT

echo "=== 1. Baseline HPA and API pods ==="
kubectl get hpa,deploy,pods -n "$NS" -l app.kubernetes.io/name=api

echo
echo "=== 2. Launching load generator pod ($LOAD_POD) targeting http://api:3000/todos ==="
kubectl delete pod -n "$NS" "$LOAD_POD" --ignore-not-found >/dev/null
kubectl apply -f - <<'EOF'
apiVersion: v1
kind: Pod
metadata:
  name: hpa-load-gen
  namespace: todo-app
  labels:
    app.kubernetes.io/name: hpa-load-gen
    app.kubernetes.io/part-of: todo-app
spec:
  restartPolicy: Never
  automountServiceAccountToken: false
  securityContext:
    runAsNonRoot: true
    runAsUser: 1000
    runAsGroup: 1000
    seccompProfile:
      type: RuntimeDefault
  containers:
    - name: load
      image: aditya9790/todo-api:latest
      imagePullPolicy: IfNotPresent
      command:
        - node
        - -e
        - |
          const url = 'http://api.todo-app.svc.cluster.local:3000/todos';
          const workers = 24;
          let count = 0;
          const worker = async () => {
            while (true) {
              try {
                const res = await fetch(url);
                await res.text();
                count++;
              } catch {}
            }
          };
          setInterval(() => console.log('requests completed:', count), 10000);
          Promise.all(Array.from({ length: workers }, worker));
      resources:
        requests:
          cpu: 50m
          memory: 32Mi
        limits:
          cpu: 500m
          memory: 128Mi
      securityContext:
        allowPrivilegeEscalation: false
        readOnlyRootFilesystem: true
        capabilities:
          drop: ["ALL"]
EOF

kubectl wait -n "$NS" --for=condition=ready pod/"$LOAD_POD" --timeout=60s

echo
echo "=== 3. Watching HPA with kubectl get hpa -n $NS -w (scale-up phase) ==="
kubectl get hpa -n "$NS" -w &
WATCH_PID=$!

# Wait until HPA scales above minReplicas (up to 150s for metrics-server scrape)
SCALED_UP=0
for _ in $(seq 1 30); do
  REPLICAS="$(kubectl get hpa api -n "$NS" -o jsonpath='{.status.currentReplicas}')"
  if [[ "${REPLICAS:-2}" -gt 2 ]]; then
    SCALED_UP=1
    sleep 25
    break
  fi
  sleep 5
done

echo
echo "=== 4. Stopping load generator and watching scale-down with kubectl get hpa -w ==="
kubectl delete pod -n "$NS" "$LOAD_POD" --ignore-not-found

# Wait until HPA scales back down to minReplicas (2)
for _ in $(seq 1 48); do
  REPLICAS="$(kubectl get hpa api -n "$NS" -o jsonpath='{.status.currentReplicas}')"
  DESIRED="$(kubectl get hpa api -n "$NS" -o jsonpath='{.status.desiredReplicas}')"
  if [[ "$SCALED_UP" -eq 1 && "${REPLICAS:-0}" -eq 2 && "${DESIRED:-0}" -eq 2 ]]; then
    sleep 5
    break
  fi
  sleep 5
done

kill "$WATCH_PID" 2>/dev/null || true
wait "$WATCH_PID" 2>/dev/null || true

echo
echo "=== 5. Final HPA and API pod state ==="
kubectl get hpa,deploy,pods -n "$NS" -l app.kubernetes.io/name=api
