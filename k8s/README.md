# To-Do App on Kubernetes (Minikube)

This folder deploys the existing app — **Flutter Web → Express API → MongoDB** (+ optional Mongo Express) —
to a local Minikube cluster on macOS (Apple Silicon). Nothing in the app was rewritten; the only change is a
new frontend image tag (`aditya9790/demoapp-web:1.1.0`) built so the browser calls the API on the same origin.

```
Mac browser ──► Ingress (ingress-nginx addon)
                 ├─ /todos ─► Service api  (ClusterIP :3000) ─► Deployment api  (2 pods)
                 └─ /      ─► Service web  (ClusterIP :8080) ─► Deployment web  (2 pods)
api ──► mongodb:27017 (headless Service) ─► StatefulSet mongodb ─► PVC data-mongodb-0 (1Gi)
mongo-express (optional, ClusterIP only, reached via kubectl port-forward) ──► mongodb
```
Everything lives in the namespace **`todo-app`**. MongoDB and Mongo Express are never exposed outside the cluster.

---

## Files

| File | What it creates |
|---|---|
| `namespace.yaml` | Namespace `todo-app` |
| `create-secrets.sh` | 3 Secrets built from your `.env` (`mongo-credentials`, `api-secret`, `mongo-express-secret`) |
| `secrets.example.yaml` | Documentation of the Secret shapes — placeholders only, never applied |
| `mongo-service.yaml` | Headless Service `mongodb` |
| `mongo-statefulset.yaml` | StatefulSet `mongodb` + its PersistentVolumeClaim (via `volumeClaimTemplates`) |
| `api-configmap.yaml` | ConfigMap `api-config` (`DB_NAME`, `PORT`, `NODE_ENV`) |
| `api-deployment.yaml` / `api-service.yaml` | Express API Deployment + ClusterIP Service |
| `api-hpa.yaml` | `HorizontalPodAutoscaler` for `deploy/api` (2–5 pods @ 50% CPU) |
| `frontend-deployment.yaml` / `frontend-service.yaml` | Flutter/nginx Deployment + ClusterIP Service |
| `create-tls.sh` | Self-signed certificate for `todo.local` → Secret `todo-tls` (nothing written to the repo) |
| `ingress.yaml` | Host `todo.local` over HTTPS: `/todos` → api, `/` → web. Also a no-host fallback rule for plain `http://localhost` |
| `kustomization.yaml` | Lets `kubectl apply -k k8s/` apply all of the above in one go |
| `mongo-express/` | Optional admin UI (separate folder, so it's not applied by default) |
| `etcd-ops.sh` | Inspects `etcd-minikube` health, `/registry/…/todo-app/` keys, and verifies `etcdutl` snapshots |
| `dashboard.sh` | Enables `dashboard` + `metrics-server` addons, prints `kubectl top`, and opens Dashboard |
| `rolling-update.sh` | Verifies zero-downtime `RollingUpdate` + `rollout undo` on `deploy/api` while polling `/health` |
| `restart-policy/` | `Job` (`OnFailure`), one-shot `Pod` (`Never`), and `demo-restart-policies.sh` test script |
| `services/` | `NodePort`, `LoadBalancer`, `ExternalName` manifests + `verify-services.sh` (DNS, Types, Discovery) |
| `hpa-load-test.sh` | Generates HTTP load on `api` and watches scale-up / scale-down with `kubectl get hpa -w` |
| `monitoring/` | Helm values (`values.yaml`) + `setup-monitoring.sh` for `kube-prometheus-stack` (Prometheus & Grafana) |

> A separate `mongo-pvc.yaml` was not needed: the StatefulSet's `volumeClaimTemplates` creates the PVC
> `data-mongodb-0` automatically. That is the standard pattern for StatefulSets.

---

## Why the frontend image changed (`latest` → `1.1.0`)

`lib/todo_api.dart` builds request URLs as `API_URL + "/todos"`, and `API_URL` is compiled into
`main.dart.js` at build time. The `latest` image has `http://localhost:3000` baked in. That code runs **in your
browser on the Mac**, where nothing listens on port 3000 when the app is in Kubernetes — so every call would fail.

Fix (no Dart/Express code change): build with an **empty** `API_URL`. Requests become relative (`/todos`),
go to whatever host served the page, and the Ingress forwards `/todos…` to the API. Same origin ⇒ no CORS, and no
IP/port is hardcoded anywhere.

`latest` was left untouched because docker-compose still needs the `localhost:3000` build (Compose has no
proxy for `/todos`). Rebuild commands used:

```bash
docker buildx build --platform linux/arm64 --build-arg API_URL= \
  -t aditya9790/demoapp-web:1.1.0 --load .
# check: must print 0
docker run --rm --entrypoint sh aditya9790/demoapp-web:1.1.0 \
  -c 'grep -o "localhost:3000" /usr/share/nginx/html/main.dart.js | wc -l'
docker push aditya9790/demoapp-web:1.1.0
```

---

## Step-by-step deployment (macOS)

Run everything from the project root (`demoapp/`).

### 1. Verify Docker Desktop
```bash
docker version --format 'client {{.Client.Version}} / server {{.Server.Version}}'
docker info --format '{{.OSType}}/{{.Architecture}}'   # linux/aarch64
```

### 2. Verify Minikube
```bash
minikube status            # host, kubelet, apiserver: Running
minikube start             # only if it is stopped
```

### 3. Verify kubectl
```bash
kubectl config current-context   # minikube
kubectl get nodes                # STATUS Ready
```

### 4. Create the namespace
```bash
kubectl apply -f k8s/namespace.yaml
kubectl get ns todo-app
```

### 5. Create the Secrets (securely)
Secrets are created from `.env` (git-ignored) and are never written to a file:
```bash
cp .env.example .env   # only if you don't have one; then edit the values
./k8s/create-secrets.sh
kubectl get secrets -n todo-app
```
To see the keys (not values): `kubectl describe secret api-secret -n todo-app`.
Re-run the script any time to update them, then `kubectl rollout restart deploy -n todo-app`
(pods only read Secrets at start-up).

> `MONGO_INITDB_ROOT_*` are only used when MongoDB starts on an **empty** volume. Changing them later does
> not change the password of an existing database.

### 6. Apply MongoDB
```bash
kubectl apply -f k8s/mongo-service.yaml -f k8s/mongo-statefulset.yaml
kubectl rollout status statefulset/mongodb -n todo-app
```

### 7. Verify MongoDB
```bash
kubectl get pods,pvc -n todo-app                 # mongodb-0 1/1 Running, PVC Bound
kubectl exec -n todo-app mongodb-0 -- sh -c \
  'mongosh --quiet -u "$MONGO_INITDB_ROOT_USERNAME" -p "$MONGO_INITDB_ROOT_PASSWORD" \
   --authenticationDatabase admin --eval "db.adminCommand({listDatabases:1}).databases.map(d=>d.name)"'
```

### 8. Deploy the API
```bash
kubectl apply -f k8s/api-configmap.yaml -f k8s/api-deployment.yaml -f k8s/api-service.yaml
kubectl rollout status deploy/api -n todo-app
```

### 9. Verify the API
```bash
kubectl get endpointslices -n todo-app -l kubernetes.io/service-name=api   # 2 pod IPs
kubectl port-forward -n todo-app svc/api 3000:3000     # leave running, new terminal:
curl localhost:3000/health     # {"status":"ok"}
curl localhost:3000/todos
```
(Stop the port-forward with Ctrl-C.)

### 10. Deploy the frontend
```bash
kubectl apply -f k8s/frontend-deployment.yaml -f k8s/frontend-service.yaml
kubectl rollout status deploy/web -n todo-app
```

### 11. Configure Ingress
```bash
minikube addons enable ingress
kubectl wait -n ingress-nginx --for=condition=ready pod \
  -l app.kubernetes.io/component=controller --timeout=180s
kubectl apply -f k8s/ingress.yaml
kubectl get ingress -n todo-app
```
Shortcut for steps 4, 6, 8, 10, 11 (after the addon is on and the Secrets exist): `kubectl apply -k k8s/`

### 12. Open the app in the browser
With the Docker driver on macOS, the Minikube node IP (`192.168.49.2`) is **not reachable from the Mac**, so
use one of these (neither hardcodes an IP):

**Option A — port-forward (no sudo):**
```bash
kubectl port-forward -n ingress-nginx svc/ingress-nginx-controller 8088:80
open http://localhost:8088
```
**Option B — `minikube tunnel` (asks for your sudo password, serves on port 80):**
```bash
minikube tunnel           # keep this terminal open
open http://localhost
```

### 12b. Host-based routing + HTTPS (`https://todo.local:8443`)

`ingress.yaml` has a rule for host **`todo.local`** with TLS (Secret `todo-tls`). Ingress picks the rule by the
browser's `Host` header, so one cluster entry point can serve many sites; TLS means the controller holds the
certificate and speaks HTTPS to the browser, then plain HTTP to the pods inside the cluster.

```bash
./k8s/create-tls.sh                       # self-signed cert -> Secret todo-tls (needed before applying ingress.yaml)
kubectl apply -f k8s/ingress.yaml
echo "127.0.0.1 todo.local" | sudo tee -a /etc/hosts     # map the name to your Mac (one time)
kubectl port-forward -n ingress-nginx svc/ingress-nginx-controller 8443:443
open https://todo.local:8443              # browser warns "not private": Advanced -> Proceed (self-signed)
```
Test without touching `/etc/hosts`:
```bash
curl -sk --resolve todo.local:8443:127.0.0.1 https://todo.local:8443/todos
echo | openssl s_client -connect localhost:8443 -servername todo.local 2>/dev/null | openssl x509 -noout -subject
```
Notes:
- `http://todo.local` gets a `308` redirect to `https://todo.local` (no port). With a port-forward that lands on
  port 443, so open the `https://…:8443` URL directly. With `minikube tunnel` (ports 80/443) the redirect works as-is.
- The second, host-less rule keeps `http://localhost:8088` working. Delete that rule to serve only `todo.local`.
- Self-signed certificates are for learning. In real clusters use cert-manager + Let's Encrypt, which creates and renews
  the same kind of `kubernetes.io/tls` Secret automatically.
- Check: `kubectl describe ingress todo-app -n todo-app` shows `TLS: todo-tls terminates todo.local`.

### 13. Test CRUD
In the browser: add, tick, edit, delete a to-do. From the terminal (through the Ingress, same as the browser):
```bash
B=http://localhost:8088
curl -s $B/todos
curl -s -X POST $B/todos -H 'Content-Type: application/json' -d '{"title":"from curl"}'
curl -s -X PUT  $B/todos/<id> -H 'Content-Type: application/json' -d '{"done":true}'
curl -s -X DELETE $B/todos/<id> -o /dev/null -w '%{http_code}\n'   # 204
```
Persistence test: `kubectl delete pod -n todo-app mongodb-0`, wait for it to return, `curl -s $B/todos` — same data.

### 14. Mongo Express (optional)
```bash
kubectl apply -f k8s/mongo-express/
kubectl rollout status deploy/mongo-express -n todo-app
kubectl port-forward -n todo-app svc/mongo-express 8081:8081
open http://localhost:8081     # log in with ME_USER / ME_PASSWORD from .env
```
Remove it again with `kubectl delete -f k8s/mongo-express/`.

### 15. Logs
```bash
kubectl logs -n todo-app deploy/api -f                 # one api pod, follow
kubectl logs -n todo-app -l app.kubernetes.io/name=api --prefix   # all api pods
kubectl logs -n todo-app mongodb-0 --tail=50
kubectl logs -n todo-app deploy/web
kubectl logs -n ingress-nginx deploy/ingress-nginx-controller --tail=20   # every HTTP request
kubectl logs -n todo-app <pod> --previous              # logs of the crashed previous container
```

### 16. Scale
```bash
kubectl scale deploy/api -n todo-app --replicas=3
kubectl scale deploy/web -n todo-app --replicas=1
kubectl get pods -n todo-app -w
```
Don't scale `mongodb` above 1: it is a standalone server, not a replica set — a second pod would just be a
separate empty database. (`kubectl apply -k k8s/` resets replicas to the values in the YAML.)

### 17. Restart (rolling, zero downtime)
```bash
kubectl rollout restart deploy/api deploy/web -n todo-app
kubectl rollout status deploy/api -n todo-app
kubectl rollout history deploy/web -n todo-app
kubectl rollout undo deploy/web -n todo-app     # roll back to the previous version
```

### 18. Delete safely
⚠️ Deleting the **namespace** (which `kubectl delete -k k8s/` also does, because `namespace.yaml` is in the
kustomization) deletes everything inside it, **including the PVC and therefore the database**
(the `standard` StorageClass has `reclaimPolicy: Delete`). Back up first, or use the safe options:
```bash
# keep namespace + PVC + Secrets, remove only workloads:
kubectl delete deploy,sts,svc,ingress,configmap -n todo-app -l app.kubernetes.io/part-of=todo-app
kubectl delete -f k8s/mongo-express/ --ignore-not-found
kubectl get pvc -n todo-app        # data-mongodb-0 still Bound/present

# pause the whole cluster (keeps everything):
minikube stop
```
Back up first if in doubt (see *Data migration / backup*). `minikube delete` destroys all cluster data.

---

## Data migration / backup

The Compose data lives in the Docker volume `mongo_data`; the Kubernetes PVC is a **different disk** and
starts empty. The migration that was done (read-only for the volume):
```bash
# temporary mongod on the existing volume (no network, removed afterwards)
docker run -d --name mongo-migrate-tmp --network none -v mongo_data:/data/db mongo:9.0
set -a; . ./.env; set +a
docker exec -e U="$MONGO_USER" -e P="$MONGO_PASSWORD" mongo-migrate-tmp sh -c \
  'mongodump -u "$U" -p "$P" --authenticationDatabase admin --db To-do-app --archive --gzip > /tmp/b.gz'
docker cp mongo-migrate-tmp:/tmp/b.gz ./todo-backup.archive.gz
docker rm -f mongo-migrate-tmp

# restore into Kubernetes
kubectl exec -i -n todo-app mongodb-0 -- sh -c \
  'mongorestore -u "$MONGO_INITDB_ROOT_USERNAME" -p "$MONGO_INITDB_ROOT_PASSWORD" \
   --authenticationDatabase admin --archive --gzip' < todo-backup.archive.gz
```
Backup from Kubernetes:
```bash
kubectl exec -n todo-app mongodb-0 -- sh -c \
  'mongodump -u "$MONGO_INITDB_ROOT_USERNAME" -p "$MONGO_INITDB_ROOT_PASSWORD" \
   --authenticationDatabase admin --db To-do-app --archive --gzip' > k8s-backup-$(date +%F).archive.gz
```
(Don't run Compose's `mongodb` and the temporary container on `mongo_data` at the same time. Add `--drop` to
`mongorestore` only if you intend to overwrite existing collections.)

---

## Concepts, using this app

**Namespace** — `todo-app` groups all our resources. `kubectl get all -n todo-app` shows only this app;
`kubectl delete ns todo-app` removes it all (including data — careful).

**Pod** — the smallest unit: one or more containers sharing an IP. `api-6db8…-7gkd` is one pod running one
`todo-api` container. Pods are disposable; their IPs change when they are re-created.

**Deployment** — keeps N identical, interchangeable pods running (`api`: 2, `web`: 2) and replaces them
gradually on updates (`RollingUpdate`, `maxUnavailable: 0` ⇒ never fewer than 2 ready). Kill a pod and the
Deployment creates a new one. Used for stateless parts: API and frontend.

**StatefulSet** — like a Deployment but each pod has a stable name (`mongodb-0`) and its *own* PVC
(`data-mongodb-0`) that follows it across restarts. Used for MongoDB because its data must not move or be shared.

**Service** — a stable name + virtual IP in front of a changing set of pods, chosen by labels
(`selector: app.kubernetes.io/name: api`). The API reaches MongoDB via DNS name
`mongodb.todo-app.svc.cluster.local` (or just `mongodb` inside the namespace).

**ClusterIP** — the default Service type; reachable only inside the cluster. `api`, `web`, `mongo-express`
are ClusterIP. `mongodb` is *headless* (`clusterIP: None`): DNS returns the pod IP directly, which StatefulSets need.

**NodePort** — opens a port (30000–32767) on the node. Not used here: on macOS + Docker driver the node isn't
directly reachable anyway, and it would expose each service separately (different origins ⇒ CORS, hardcoded ports).

**Ingress** — HTTP routing rules (path/host → Service) implemented by a controller (ingress-nginx from the
Minikube addon). One entry point serves both the Flutter files and `/todos`, making them same-origin.

**ConfigMap** — non-secret settings injected as env vars: `api-config` gives `DB_NAME=To-do-app`, `PORT=3000`.

**Secret** — sensitive settings (base64-encoded in etcd, not encrypted by default on Minikube). Our
`MONGO_URL` contains the password, so it is in `api-secret`. Created by script from `.env` so nothing is committed.

**PersistentVolumeClaim** — "I need 1Gi of disk." Minikube's `standard` StorageClass provisions a
PersistentVolume automatically and binds it (`kubectl get pvc,pv -n todo-app`).

**Probes** —
- *readiness*: "may this pod receive traffic?" API: `GET /health` (which pings MongoDB). If the DB is down, API pods
  leave the Service endpoints instead of returning errors.
- *liveness*: "is it stuck — restart it?" API: plain TCP check on 3000. Deliberately **not** `/health`: a DB outage
  would otherwise make Kubernetes restart healthy API pods in a loop.
- MongoDB: `mongosh … db.adminCommand('ping')` (needs no password). nginx: `GET /healthz`.

**Resource requests & limits** — *requests* are what the scheduler reserves; *limits* are hard caps
(over the memory limit ⇒ OOMKilled; over CPU ⇒ throttled). MongoDB has a 1Gi limit, so its cache is pinned
with `--wiredTigerCacheSizeGB=0.25`. Check usage with `minikube addons enable metrics-server` then `kubectl top pods -n todo-app`.

**Scaling** — `kubectl scale` changes replicas; the Service automatically load-balances across the new pods.
Works for `api`/`web` because they are stateless; all state is in MongoDB.

---

## Implemented Topics: etcd, Rolling Updates, Dashboard, Restart Policies & Services

### 1. etcd (cluster state & snapshots)
Minikube runs `etcd-minikube` as a static pod in `kube-system` (`registry.k8s.io/etcd:3.7.0-0`, distroless image with `etcdctl` and `etcdutl` built in; no host `etcdctl` needed). All `todo-app` Kubernetes objects live under `/registry/<resource>/todo-app/...`:
```bash
./k8s/etcd-ops.sh health                                      # endpoint health, Raft status, member list
./k8s/etcd-ops.sh keys todo-app                               # list all todo-app keys in etcd
./k8s/etcd-ops.sh get /registry/configmaps/todo-app/api-config
./k8s/etcd-ops.sh snapshot                                    # save + verify snapshot via etcdutl
```

### 2. Rolling Updates (zero-downtime deployments)
`api-deployment.yaml` and `frontend-deployment.yaml` configure `strategy: RollingUpdate` (`maxUnavailable: 0`, `maxSurge: 1`), `minReadySeconds: 5`, `revisionHistoryLimit: 5`, `progressDeadlineSeconds: 120`, `terminationGracePeriodSeconds: 15`, and a `lifecycle.preStop` (`sleep 3`) so `kube-proxy` and `ingress-nginx` drain endpoints before `SIGTERM` shuts down Node/nginx.
```bash
./k8s/rolling-update.sh   # runs a live RollingUpdate + rollback while probing api:3000/health
```

### 3. Minikube Dashboard & Metrics Server
Both `dashboard` and `metrics-server` addons integrate so the Dashboard renders live CPU/memory metrics alongside `todo-app` Deployments, StatefulSets, Services, and Ingresses:
```bash
./k8s/dashboard.sh status   # ensure addons ready + show kubectl top nodes & pods -n todo-app
./k8s/dashboard.sh url      # print the local proxy URL
./k8s/dashboard.sh open     # launch the Dashboard in the browser
```

### 4. Pod Restart Policy (`Always`, `OnFailure`, `Never`)
- **`Always`** (explicit in `api-deployment.yaml`, `frontend-deployment.yaml`, `mongo-statefulset.yaml`, `mongo-express/deployment.yaml`): required for Deployments/StatefulSets; kubelet always restarts exited containers.
- **`OnFailure`** (`k8s/restart-policy/job-health-check.yaml`): used by `Job/todo-db-healthcheck` so transient failures retry in-place up to `backoffLimit: 3` and stop once `exit 0` (`Completed`).
- **`Never`** (`k8s/restart-policy/pod-oneshot-discovery.yaml`): used by `Pod/todo-discovery-oneshot` so containers never restart even on failure (`RESTARTS=0`, preserving logs).
```bash
./k8s/restart-policy/demo-restart-policies.sh   # demonstrates and verifies all 3 modes live
```

### 5. Service: Types, DNS & Discovery
- **Types**:
  - `ClusterIP`: `api` (`:3000`), `web` (`:8080`), `mongo-express` (`:8081`)
  - `Headless` (`clusterIP: None`): `mongodb` (`:27017` → returns Pod IP directly for StatefulSet `mongodb-0`)
  - `NodePort`: `k8s/services/web-nodeport.yaml` (`web-nodeport` on node port `30080`; access on macOS via `minikube service web-nodeport -n todo-app --url`)
  - `LoadBalancer`: `k8s/services/api-loadbalancer.yaml` (`api-loadbalancer`, gets `127.0.0.1` when `minikube tunnel` runs)
  - `ExternalName`: `k8s/services/api-externalname.yaml` (`todo-api-alias` in `default` → CNAME `api.todo-app.svc.cluster.local`)
- **DNS (CoreDNS at `10.96.0.10`)**: short name (`api`), FQDN (`api.todo-app.svc.cluster.local`), headless (`mongodb.todo-app.svc.cluster.local`), StatefulSet Pod DNS (`mongodb-0.mongodb.todo-app.svc.cluster.local`), SRV (`_http._tcp.api.todo-app.svc.cluster.local`), and CNAME (`todo-api-alias.default.svc.cluster.local`).
- **Discovery**: `EndpointSlices` (driven by pod labels + readiness probes), `kube-proxy` iptables NAT rules (`KUBE-SVC-*`), and kubelet env-var injection (`API_SERVICE_HOST`, `WEB_SERVICE_HOST`).
```bash
./k8s/services/verify-services.sh
```

### 6. Autoscaling (HPA)
`api-hpa.yaml` attaches an `autoscaling/v2` `HorizontalPodAutoscaler` to `Deployment/api` (`minReplicas: 2`, `maxReplicas: 5`, target `50%` of `50m` CPU request = `25m`/pod, `scaleDown.stabilizationWindowSeconds: 30`), backed by the `metrics-server` Minikube addon:
```bash
./k8s/hpa-load-test.sh   # generates load on api:3000/todos and runs `kubectl get hpa -w`
```

### 7. Monitoring (Prometheus & Grafana via Helm)
`k8s/monitoring/values.yaml` deploys `prometheus-community/kube-prometheus-stack` into the `monitoring` namespace (Prometheus, `node-exporter`, `kube-state-metrics`, and Grafana with built-in Kubernetes CPU & memory dashboards and local anonymous Viewer access):
```bash
./k8s/monitoring/setup-monitoring.sh install        # install/upgrade Prometheus + Grafana
./k8s/monitoring/setup-monitoring.sh status         # show pods, services, and admin password
./k8s/monitoring/setup-monitoring.sh port-forward   # expose Grafana at http://127.0.0.1:3000
# Cluster CPU & Memory dashboard: /d/efa86fd1d0c121a26444b636a3f509a8/kubernetes-compute-resources-cluster
```

---

## Security choices

| | non-root | readOnlyRootFilesystem | writable dirs |
|---|---|---|---|
| api | uid 1000 (`node`) | yes | none |
| web | uid 101 (`nginx`) | yes | `/tmp` (emptyDir, in memory) — nginx pid/temp files |
| mongodb | uid 999 (`mongodb`), `fsGroup: 999` | yes | `/data/db` (PVC), `/data/configdb`, `/tmp` (emptyDir) |
| mongo-express | uid 1000 (image default is root) | yes | `/tmp` |

All containers: `allowPrivilegeEscalation: false`, `capabilities.drop: [ALL]`, `seccompProfile: RuntimeDefault`,
`automountServiceAccountToken: false`, resource requests/limits. Images are public on Docker Hub, so no
`imagePullSecrets` are needed. The `.gitignore` excludes `.env` and `k8s/*.local.yaml`.

---

## Troubleshooting

```bash
kubectl get pods -n todo-app -o wide
kubectl describe pod -n todo-app <pod>         # Events at the bottom: pull errors, probe failures, OOMKilled
kubectl get events -n todo-app --sort-by=.lastTimestamp
kubectl logs -n todo-app <pod> --previous
kubectl get endpointslices -n todo-app          # empty ENDPOINTS = no ready pods behind the Service
kubectl describe ingress todo-app -n todo-app
kubectl run dbg -n todo-app --rm -it --image=busybox:1.36 --restart=Never -- \
  sh -c 'nslookup mongodb; wget -qO- http://api:3000/health'    # test DNS/networking from inside
```

| Symptom | Likely cause |
|---|---|
| `ImagePullBackOff` | wrong tag / image not pushed / wrong platform (`docker buildx imagetools inspect <img>`) |
| `api` `CrashLoopBackOff` right after first deploy | MongoDB not ready yet — the API exits if it can't connect at start-up; it self-heals |
| `api` 0/1 Ready | `/health` failing ⇒ check MongoDB, and `api-secret` username/password |
| `MongoServerError: Authentication failed` | Secret changed after the PVC was initialised (see step 5 note) |
| Browser shows "Cannot reach the server" | using `demoapp-web:latest` (localhost:3000) instead of `1.1.0`, or `/todos` not routed by the Ingress |
| `http://localhost:8088` doesn't load | the `kubectl port-forward` / `minikube tunnel` terminal was closed |
| `OOMKilled` | raise the memory limit in the YAML |

---

## Later: GitHub → Jenkins → Docker Hub → Kubernetes

The repo is prepared for this; not implemented yet. Typical pipeline stages:

1. **Checkout** on push to `main`.
2. **Tag** with something unique and immutable, e.g. `GIT_SHA=$(git rev-parse --short HEAD)`.
   Avoid deploying `:latest` from CI — Kubernetes can't tell that `latest` changed, and rollbacks become impossible.
3. **Build & push** (multi-arch, because Jenkins agents are often amd64 while your Mac is arm64):
   ```bash
   docker buildx build --platform linux/amd64,linux/arm64 --build-arg API_URL= \
     -t aditya9790/demoapp-web:$GIT_SHA --push .
   docker buildx build --platform linux/amd64,linux/arm64 \
     -t aditya9790/todo-api:$GIT_SHA --push server
   ```
   Docker Hub credentials come from a Jenkins *credential* (`withCredentials` / `docker login --password-stdin`),
   never from the repo.
4. **Deploy** — update the image tags in `kustomization.yaml` and apply:
   ```bash
   cd k8s
   kustomize edit set image aditya9790/demoapp-web=aditya9790/demoapp-web:$GIT_SHA \
                            aditya9790/todo-api=aditya9790/todo-api:$GIT_SHA
   kubectl apply -k .
   kubectl rollout status deploy/api deploy/web -n todo-app --timeout=180s || kubectl rollout undo …
   ```
   Jenkins needs a kubeconfig (stored as a Jenkins credential) for a ServiceAccount limited to `todo-app`.
   Secrets stay created out-of-band (`create-secrets.sh`, or later Sealed Secrets / External Secrets).
5. Optional next steps: a NetworkPolicy so only `api` can reach `mongodb` (needs a CNI that enforces it, e.g.
   `minikube start --cni=calico`), image scanning (Docker Scout), and moving from ingress-nginx to the Gateway API.
