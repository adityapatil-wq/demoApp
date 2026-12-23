# Helm: Charts, Templates & Microservices

The same to-do app as `k8s/*.yaml`, packaged as Helm charts. It installs into its **own namespace `todo-helm`**
with its own MongoDB, so the kubectl-managed app in `todo-app` (and its data) is never touched.

```
k8s/helm/
├── charts/
│   ├── todo-lib/        LIBRARY chart: named templates only (name, fullname, labels, image, securityContext)
│   ├── microservice/    ONE generic chart for any stateless service: Deployment, Service, ConfigMap, HPA
│   └── mongodb/         StatefulSet + headless Service + PVC
└── todo-app/            UMBRELLA chart = the whole app as one release
    ├── Chart.yaml       dependencies: microservice (alias api), microservice (alias web), mongodb, todo-lib
    ├── values.yaml      per-microservice settings under api: / web: / mongodb:
    ├── values-dev.yaml  environment override (1 replica, no HPA)
    └── templates/       Secret (generated password), Ingress, NOTES.txt, tests/ (helm test)
```

## Concepts shown

| Concept | Where |
|---|---|
| Chart / release / revision | `helm upgrade --install todo ./todo-app` → release `todo`, `helm history todo` |
| Values & overrides | `values.yaml` → `-f values-dev.yaml` → `--set` (last one wins) |
| Template functions & pipelines | `default`, `required`, `quote`, `toYaml \| nindent`, `b64enc`, `urlquery`, `sha256sum` |
| Control flow | `if` (optional HPA/ConfigMap/TLS), `with`, `range` (ConfigMap data) |
| Named templates (`define` / `include`) | `charts/todo-lib/templates/_helpers.tpl` |
| Library chart | `todo-lib` (`type: library`), used by every chart |
| Reusing one chart for many microservices | `microservice` installed twice via `alias: api` and `alias: web` |
| Subcharts / umbrella / `condition` | `todo-app/Chart.yaml` (`api.enabled`, `web.enabled`, `mongodb.enabled`) |
| `tpl` (templates inside values) | `'{{ .Release.Name }}-db-auth'` in `values.yaml` |
| `lookup` + `randAlphaNum` | `templates/secret.yaml`: random password on install, re-used on upgrade |
| Auto-rollout on config change | `checksum/config` annotation in `microservice/templates/deployment.yaml` |
| Hooks / chart tests | `templates/tests/test-connection.yaml` → `helm test todo` |
| `helm.sh/resource-policy: keep` | the DB Secret survives `helm uninstall`, like the PVC |
| Microservice start-up order | `wait-for-mongodb` initContainer in `api` |

## Commands (run in `k8s/helm/`)

```bash
helm dependency update charts/microservice && helm dependency update charts/mongodb && helm dependency update todo-app
helm lint todo-app
helm template todo todo-app -n todo-helm          # render locally, nothing sent to the cluster
helm upgrade --install todo ./todo-app -n todo-helm --create-namespace --wait --timeout 5m
helm test todo -n todo-helm --logs

# change something -> new revision -> roll back
helm upgrade todo ./todo-app -n todo-helm --reuse-values --set web.replicaCount=3 --wait
helm history todo -n todo-helm
helm rollback todo 1 -n todo-helm --wait

# environment override
helm upgrade todo ./todo-app -n todo-helm -f todo-app/values-dev.yaml --wait

helm get values todo -n todo-helm --all           # effective values
helm get manifest todo -n todo-helm               # what was applied

# open the app
kubectl port-forward -n ingress-nginx svc/ingress-nginx-controller 8089:80
curl -s --resolve todo-helm.local:8089:127.0.0.1 http://todo-helm.local:8089/todos
# browser: echo "127.0.0.1 todo-helm.local" | sudo tee -a /etc/hosts  ->  http://todo-helm.local:8089
```

## Remove

```bash
helm uninstall todo -n todo-helm        # keeps PVC data-todo-mongodb-0 and Secret todo-db-auth
kubectl delete ns todo-helm             # deletes everything, INCLUDING the Helm copy's database
```

The `charts/*.tgz` files are build output (git-ignored); `Chart.lock` records the resolved versions.
