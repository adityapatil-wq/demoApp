#!/usr/bin/env bash
# Installs or upgrades Prometheus + Grafana (kube-prometheus-stack) via Helm
# in the `monitoring` namespace, prints Grafana credentials & cluster dashboard
# info, and optionally port-forwards Grafana to http://localhost:3000.
#
# Usage:
#   ./k8s/monitoring/setup-monitoring.sh [install|status|port-forward]
set -euo pipefail

CMD="${1:-status}"
NS="monitoring"
RELEASE="monitoring"
ROOT_DIR="$(cd "$(dirname "$0")/../.." && pwd)"

install_stack() {
  helm repo add prometheus-community https://prometheus-community.github.io/helm-charts >/dev/null 2>&1 || true
  helm repo update >/dev/null
  helm upgrade --install "$RELEASE" prometheus-community/kube-prometheus-stack \
    --namespace "$NS" \
    --create-namespace \
    -f "$ROOT_DIR/k8s/monitoring/values.yaml" \
    --wait \
    --timeout 10m
}

show_status() {
  echo "==> Monitoring pods & services"
  kubectl get pods,svc -n "$NS" -o wide
  echo
  echo "==> Grafana admin credentials (anonymous Viewer is also enabled locally)"
  echo -n "Username: admin | Password: "
  kubectl get secret -n "$NS" "${RELEASE}-grafana" -o jsonpath='{.data.admin-password}' | base64 -d
  echo
  echo "Suggested cluster CPU/Memory dashboard path:"
  echo "  Dashboards -> Kubernetes / Compute Resources / Cluster"
}

case "$CMD" in
  install)
    install_stack
    show_status
    ;;
  status)
    show_status
    ;;
  port-forward)
    show_status
    echo
    echo "Forwarding Grafana on http://127.0.0.1:3000 ..."
    exec kubectl port-forward -n "$NS" svc/"${RELEASE}-grafana" 3000:80
    ;;
  *)
    echo "Usage: $0 [install|status|port-forward]" >&2
    exit 1
    ;;
esac
