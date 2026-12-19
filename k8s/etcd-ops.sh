#!/usr/bin/env bash
# Operational helper for inspecting and snapshotting etcd in Minikube.
# Minikube runs etcd as a static pod (kube-system/etcd-minikube) using a
# distroless image that includes `etcdctl` and `etcdutl` (no shell).
#
# Usage:
#   ./k8s/etcd-ops.sh [health|keys|get|snapshot|all] [arg]
# Examples:
#   ./k8s/etcd-ops.sh health
#   ./k8s/etcd-ops.sh keys todo-app
#   ./k8s/etcd-ops.sh get /registry/configmaps/todo-app/api-config
#   ./k8s/etcd-ops.sh snapshot
set -euo pipefail

CMD="${1:-all}"
ARG="${2:-}"
ETCD_POD="etcd-minikube"
ETCD_NS="kube-system"
SNAPSHOT_PATH="/tmp/etcd-snapshot.db"

etcd_exec() {
  kubectl exec -n "$ETCD_NS" "$ETCD_POD" -- etcdctl \
    --endpoints=https://127.0.0.1:2379 \
    --cacert=/var/lib/minikube/certs/etcd/ca.crt \
    --cert=/var/lib/minikube/certs/etcd/server.crt \
    --key=/var/lib/minikube/certs/etcd/server.key \
    "$@"
}

cmd_health() {
  echo "==> etcd version"
  etcd_exec version
  echo
  echo "==> etcd endpoint health"
  etcd_exec endpoint health -w table
  echo
  echo "==> etcd endpoint status"
  etcd_exec endpoint status -w table
  echo
  echo "==> etcd member list"
  etcd_exec member list -w table
}

cmd_keys() {
  local ns="${1:-todo-app}"
  echo "==> etcd keys for namespace: $ns"
  etcd_exec get /registry/ --prefix --keys-only | grep "/${ns}/" || true
}

cmd_get() {
  local key="${1:-/registry/configmaps/todo-app/api-config}"
  if [[ "$key" == /registry/secrets/* ]]; then
    echo "Refusing to dump Secret data from etcd ($key)." >&2
    exit 1
  fi
  echo "==> etcd value for key: $key"
  etcd_exec get "$key" --print-value-only
  echo
}

cmd_snapshot() {
  echo "==> Saving etcd snapshot inside $ETCD_POD:$SNAPSHOT_PATH"
  etcd_exec snapshot save "$SNAPSHOT_PATH"
  echo
  echo "==> Verifying snapshot integrity with etcdutl"
  kubectl exec -n "$ETCD_NS" "$ETCD_POD" -- etcdutl snapshot status "$SNAPSHOT_PATH" -w table
}

case "$CMD" in
  health)
    cmd_health
    ;;
  keys)
    cmd_keys "${ARG:-todo-app}"
    ;;
  get)
    cmd_get "$ARG"
    ;;
  snapshot)
    cmd_snapshot
    ;;
  all)
    cmd_health
    echo
    cmd_keys "todo-app"
    echo
    cmd_snapshot
    ;;
  *)
    echo "Usage: $0 [health|keys [ns]|get <key>|snapshot|all]" >&2
    exit 1
    ;;
esac
