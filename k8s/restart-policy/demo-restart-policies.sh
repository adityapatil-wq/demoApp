#!/usr/bin/env bash
# Demonstrates and verifies all three Pod restartPolicy modes on todo-app:
#   1. Always    - used by Deployments/StatefulSets (api, web, mongodb)
#   2. OnFailure - restarts container in-place on non-zero exit, stops at exit 0
#   3. Never     - never restarts container even on non-zero exit (RESTARTS=0)
set -euo pipefail

NS="todo-app"
ROOT_DIR="$(cd "$(dirname "$0")/../.." && pwd)"

cleanup() {
  kubectl delete pod -n "$NS" demo-restart-onfailure demo-restart-never --ignore-not-found >/dev/null 2>&1 || true
}
trap cleanup EXIT

echo "=== 1. Always (Deployments & StatefulSet in $NS) ==="
kubectl get pods -n "$NS" -o custom-columns='POD:.metadata.name,PHASE:.status.phase,RESTART_POLICY:.spec.restartPolicy,RESTARTS:.status.containerStatuses[0].restartCount'

echo
echo "=== 2. OnFailure (fail once, then succeed; plus todo-db-healthcheck Job) ==="
kubectl delete pod -n "$NS" demo-restart-onfailure --ignore-not-found >/dev/null
kubectl apply -f - <<'EOF'
apiVersion: v1
kind: Pod
metadata:
  name: demo-restart-onfailure
  namespace: todo-app
spec:
  restartPolicy: OnFailure
  automountServiceAccountToken: false
  securityContext:
    runAsNonRoot: true
    runAsUser: 1000
    runAsGroup: 1000
    seccompProfile:
      type: RuntimeDefault
  containers:
    - name: retry-once
      image: aditya9790/todo-api:latest
      imagePullPolicy: IfNotPresent
      command:
        - sh
        - -c
        - |
          if [ ! -f /tmp/attempted ]; then
            echo "Attempt 1 failed intentionally; kubelet will restart container."
            touch /tmp/attempted
            exit 1
          fi
          echo "Attempt 2 succeeded; OnFailure stops restarting."
          exit 0
      securityContext:
        allowPrivilegeEscalation: false
        readOnlyRootFilesystem: true
        capabilities:
          drop: ["ALL"]
      volumeMounts:
        - name: tmp
          mountPath: /tmp
  volumes:
    - name: tmp
      emptyDir: {}
EOF

for _ in $(seq 1 30); do
  phase="$(kubectl get pod -n "$NS" demo-restart-onfailure -o jsonpath='{.status.phase}')"
  if [[ "$phase" == "Succeeded" ]]; then
    break
  fi
  sleep 2
done
kubectl get pod -n "$NS" demo-restart-onfailure -o custom-columns='POD:.metadata.name,PHASE:.status.phase,RESTART_POLICY:.spec.restartPolicy,RESTARTS:.status.containerStatuses[0].restartCount'
kubectl logs -n "$NS" demo-restart-onfailure

echo
echo "=== 2b. Running project Job (restartPolicy: OnFailure) ==="
kubectl delete job -n "$NS" todo-db-healthcheck --ignore-not-found >/dev/null
kubectl apply -f "$ROOT_DIR/k8s/restart-policy/job-health-check.yaml"
kubectl wait -n "$NS" --for=condition=complete job/todo-db-healthcheck --timeout=60s
kubectl logs -n "$NS" job/todo-db-healthcheck

echo
echo "=== 3. Never (fails once, stays Error with RESTARTS=0; plus oneshot pod) ==="
kubectl delete pod -n "$NS" demo-restart-never --ignore-not-found >/dev/null
kubectl apply -f - <<'EOF'
apiVersion: v1
kind: Pod
metadata:
  name: demo-restart-never
  namespace: todo-app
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
    - name: fail-once
      image: aditya9790/todo-api:latest
      imagePullPolicy: IfNotPresent
      command: ["sh", "-c", "echo 'Exiting 1 with restartPolicy: Never'; exit 1"]
      securityContext:
        allowPrivilegeEscalation: false
        readOnlyRootFilesystem: true
        capabilities:
          drop: ["ALL"]
EOF

for _ in $(seq 1 20); do
  phase="$(kubectl get pod -n "$NS" demo-restart-never -o jsonpath='{.status.phase}')"
  if [[ "$phase" == "Failed" ]]; then
    break
  fi
  sleep 1
done
kubectl get pod -n "$NS" demo-restart-never -o custom-columns='POD:.metadata.name,PHASE:.status.phase,RESTART_POLICY:.spec.restartPolicy,RESTARTS:.status.containerStatuses[0].restartCount'
kubectl logs -n "$NS" demo-restart-never

echo
echo "=== 3b. Running project oneshot Pod (restartPolicy: Never) ==="
kubectl delete pod -n "$NS" todo-discovery-oneshot --ignore-not-found >/dev/null
kubectl apply -f "$ROOT_DIR/k8s/restart-policy/pod-oneshot-discovery.yaml"
for _ in $(seq 1 30); do
  phase="$(kubectl get pod -n "$NS" todo-discovery-oneshot -o jsonpath='{.status.phase}')"
  if [[ "$phase" == "Succeeded" || "$phase" == "Failed" ]]; then
    break
  fi
  sleep 1
done
kubectl get pod -n "$NS" todo-discovery-oneshot -o custom-columns='POD:.metadata.name,PHASE:.status.phase,RESTART_POLICY:.spec.restartPolicy,RESTARTS:.status.containerStatuses[0].restartCount'
kubectl logs -n "$NS" todo-discovery-oneshot
