#!/usr/bin/env bash
# Ensures Minikube Dashboard and Metrics Server addons are enabled, shows live
# resource metrics for the todo-app namespace, and opens or prints the Dashboard URL.
#
# Usage:
#   ./k8s/dashboard.sh [status|url|open]
set -euo pipefail

MODE="${1:-status}"

ensure_addons() {
  if ! minikube addons list -o json | python3 -c '
import json, sys
data = json.load(sys.stdin)
sys.exit(0 if data.get("dashboard", {}).get("Status") == "enabled" and data.get("metrics-server", {}).get("Status") == "enabled" else 1)
'; then
    echo "==> Enabling metrics-server and dashboard addons..."
    minikube addons enable metrics-server
    minikube addons enable dashboard
  fi
  kubectl wait -n kubernetes-dashboard --for=condition=ready pod --all --timeout=120s >/dev/null
  kubectl wait -n kube-system --for=condition=ready pod -l k8s-app=metrics-server --timeout=120s >/dev/null
}

show_status() {
  echo "==> Dashboard & Metrics pods"
  kubectl get pods -n kubernetes-dashboard -o wide
  kubectl get pods -n kube-system -l k8s-app=metrics-server -o wide
  echo
  echo "==> Node & todo-app resource usage (via metrics-server)"
  kubectl top nodes || echo "metrics-server still warming up; retry in ~15s"
  kubectl top pods -n todo-app || echo "pod metrics still warming up; retry in ~15s"
}

ensure_addons
case "$MODE" in
  status)
    show_status
    ;;
  url)
    show_status
    echo
    echo "==> Dashboard URL (runs proxy until Ctrl-C):"
    exec minikube dashboard --url
    ;;
  open)
    exec minikube dashboard
    ;;
  *)
    echo "Usage: $0 [status|url|open]" >&2
    exit 1
    ;;
esac
