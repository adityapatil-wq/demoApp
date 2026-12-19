#!/usr/bin/env bash
# Applies the supplementary Service manifests (NodePort, LoadBalancer, ExternalName)
# and verifies Service Types, CoreDNS resolution, and Service Discovery
# (EndpointSlices, env-var injection, kube-proxy iptables) on todo-app.
set -euo pipefail

NS="todo-app"
ROOT_DIR="$(cd "$(dirname "$0")/../.." && pwd)"

echo "=== 1. Applying NodePort, LoadBalancer, and ExternalName Services ==="
kubectl apply -f "$ROOT_DIR/k8s/services/web-nodeport.yaml"
kubectl apply -f "$ROOT_DIR/k8s/services/api-loadbalancer.yaml"
kubectl apply -f "$ROOT_DIR/k8s/services/api-externalname.yaml"

echo
echo "=== 2. Service Types Overview ==="
kubectl get svc -n "$NS" -o wide
kubectl get svc -n default todo-api-alias -o wide

echo
echo "=== 3. Service Discovery: EndpointSlices & Pod Env Vars ==="
kubectl get endpointslices -n "$NS" -o wide
echo
echo "--- Injected *_SERVICE_HOST / *_SERVICE_PORT inside pod (deploy/web) ---"
kubectl exec -n "$NS" deploy/web -- sh -c 'env | grep -E "^(API|WEB|MONGO_EXPRESS|KUBERNETES)_SERVICE_" | sort'
echo "(Note: headless service mongodb has clusterIP: None, so no MONGODB_SERVICE_HOST env var is injected.)"

echo
echo "--- kube-proxy iptables rules on Minikube node for todo-app/api ---"
minikube ssh -- "sudo iptables -t nat -L KUBE-SERVICES -n | grep -E 'todo-app/(api|web)'" || true

echo
echo "=== 4. Service DNS (CoreDNS) Resolution from inside todo-app ==="
kubectl exec -n "$NS" deploy/api -- sh -c '
  echo "-- /etc/resolv.conf --"
  cat /etc/resolv.conf
  echo "-- Short name (ClusterIP): api --"
  nslookup api
  echo "-- FQDN (ClusterIP): api.todo-app.svc.cluster.local --"
  nslookup api.todo-app.svc.cluster.local
  echo "-- Headless Service (Pod IP): mongodb.todo-app.svc.cluster.local --"
  nslookup mongodb.todo-app.svc.cluster.local
  echo "-- StatefulSet Pod DNS: mongodb-0.mongodb.todo-app.svc.cluster.local --"
  nslookup mongodb-0.mongodb.todo-app.svc.cluster.local
  echo "-- SRV record: _http._tcp.api.todo-app.svc.cluster.local --"
  nslookup -type=srv _http._tcp.api.todo-app.svc.cluster.local
  echo "-- Cross-namespace ExternalName CNAME: todo-api-alias.default.svc.cluster.local --"
  nslookup todo-api-alias.default.svc.cluster.local
'

echo
echo "=== 5. Cross-Namespace Discovery via ExternalName + HTTP check ==="
kubectl exec -n "$NS" deploy/web -- wget -qO- http://todo-api-alias.default.svc.cluster.local:3000/health
echo
