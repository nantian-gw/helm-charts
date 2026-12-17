#!/usr/bin/env bash
set -euo pipefail

chart_dir="${CHART_DIR:-charts/nantian-gw}"
tmp_dir="$(mktemp -d)"
trap 'rm -rf "$tmp_dir"' EXIT

render="$tmp_dir/default.yaml"
helm template nantian-gw "$chart_dir" --namespace nantian-gw > "$render"

python3 - "$render" <<'PY'
import sys
from pathlib import Path

import yaml

# Mirrors the yaml tags of gateway/internal/config AdminRuntimeConfig and
# DataplaneAdminAggregationConfig. Unknown keys are silently ignored by the
# gateway's non-strict YAML loader, so reject them here before drift ships.
ADMIN_RUNTIME_KEYS = {
    "readHeaderTimeout",
    "readTimeout",
    "writeTimeout",
    "idleTimeout",
    "dataplaneAggregation",
}
DATAPLANE_AGGREGATION_KEYS = {
    "serviceName",
    "namespace",
    "portName",
    "timeout",
    "bearerTokenFile",
}

EXPECTED_MOUNT_PATH = "/etc/nantian-gw/dataplane-admin-auth"
EXPECTED_TOKEN_PATH = f"{EXPECTED_MOUNT_PATH}/token"
EXPECTED_SECRET_NAME = "nantian-gw-dataplane-admin-auth"

docs = [
    doc
    for doc in yaml.safe_load_all(Path(sys.argv[1]).read_text())
    if isinstance(doc, dict)
]
configmap = next(
    doc
    for doc in docs
    if doc.get("kind") == "ConfigMap"
    and doc.get("metadata", {}).get("name") == "nantian-gw-controlplane-config"
)
config = yaml.safe_load(configmap["data"]["config.yaml"])

if "dashboardApi" in config:
    raise SystemExit(
        "controlplane config renders dashboardApi, which the gateway config does not define"
    )
admin_runtime = config.get("adminRuntime")
if not isinstance(admin_runtime, dict):
    raise SystemExit("controlplane config missing adminRuntime")
unknown = sorted(set(admin_runtime) - ADMIN_RUNTIME_KEYS)
if unknown:
    raise SystemExit(f"adminRuntime keys ignored by the gateway config: {unknown}")
if admin_runtime.get("idleTimeout") != "2m":
    raise SystemExit(
        f"adminRuntime.idleTimeout mismatch: {admin_runtime.get('idleTimeout')!r}"
    )
aggregation = admin_runtime.get("dataplaneAggregation")
if not isinstance(aggregation, dict):
    raise SystemExit("controlplane config missing adminRuntime.dataplaneAggregation")
unknown = sorted(set(aggregation) - DATAPLANE_AGGREGATION_KEYS)
if unknown:
    raise SystemExit(
        f"dataplaneAggregation keys ignored by the gateway config: {unknown}"
    )
if aggregation.get("bearerTokenFile") != EXPECTED_TOKEN_PATH:
    raise SystemExit(
        "dataplaneAggregation.bearerTokenFile mismatch: "
        f"{aggregation.get('bearerTokenFile')!r} != {EXPECTED_TOKEN_PATH!r}"
    )

deployment = next(
    doc
    for doc in docs
    if doc.get("kind") == "Deployment"
    and doc.get("metadata", {}).get("name") == "nantian-gw-controlplane"
)
pod_spec = deployment["spec"]["template"]["spec"]
mount = next(
    (m for m in pod_spec["containers"][0].get("volumeMounts", []) if m.get("name") == "dataplane-admin-auth"),
    None,
)
if mount is None or mount.get("mountPath") != EXPECTED_MOUNT_PATH:
    raise SystemExit(
        f"controlplane dataplane-admin-auth mount path must be {EXPECTED_MOUNT_PATH}"
    )
volume = next(
    (v for v in pod_spec.get("volumes", []) if v.get("name") == "dataplane-admin-auth"),
    None,
)
if volume is None:
    raise SystemExit("controlplane deployment missing dataplane-admin-auth volume")
secret_spec = volume.get("secret") or {}
if secret_spec.get("secretName") != EXPECTED_SECRET_NAME:
    raise SystemExit(
        f"controlplane dataplane-admin-auth Secret must be {EXPECTED_SECRET_NAME}"
    )
items = secret_spec.get("items") or []
if not any(
    item.get("path") == "token" and item.get("key") == "token" for item in items
):
    raise SystemExit(
        "controlplane dataplane-admin-auth Secret must project key token to path token"
    )
PY
