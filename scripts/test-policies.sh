#!/usr/bin/env bash
# Offer the cluster good and bad pods and check which it accepts. Nothing is created (dry run).
set -uo pipefail
good=ghcr.io/collinschuster/shortenurl-app:1d7a0cd18ca9672593a9515429fe7e9292639d56
redis=redis:8-alpine@sha256:7c001f908c1ff6b7cb87fabf75dce17abea4de0f4a4a1e26d94a43a7c2a4ddb2
failed=0

try() { # expected result, description, image, memory limit, allow extra privileges
  local limits="" out result=refused
  [[ -n $4 ]] && limits="limits: { memory: $4 }"
  if out=$(kubectl --context kind-gitops -n dev create --dry-run=server -f - 2>&1 <<YAML
apiVersion: v1
kind: Pod
metadata: { generateName: policy-test- }
spec:
  containers:
    - name: test
      image: $3
      resources: { requests: { cpu: 10m, memory: 16Mi }, $limits }
      securityContext: { allowPrivilegeEscalation: $5 }
YAML
  ); then result=accepted; fi
  if [[ $result == "$1" ]]; then echo "ok    $2: $result"; else echo "WRONG $2: $result"; failed=1; fi
  [[ $result == refused ]] && echo "        $(tail -1 <<<"$out" | grep -oE '(This image|Images|Every|Containers|failed|no such|MANIFEST).*' | head -1 | cut -c1-140)"
}

try accepted "signed image"                  "$good" 32Mi false
try accepted "Redis pinned by digest"        "$redis" 32Mi false
try refused  "our image, tag latest"         ghcr.io/collinschuster/shortenurl-app:latest 32Mi false
try refused  "our image, no such version"    ghcr.io/collinschuster/shortenurl-app:0000000 32Mi false
try refused  "outside image, not pinned"     nginx:1.29 32Mi false
try refused  "no memory limit"               "$good" "" false
try refused  "may gain extra privileges"     "$good" 32Mi true
exit $failed
