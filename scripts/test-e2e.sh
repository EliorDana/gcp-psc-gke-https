#!/usr/bin/env bash
# End-to-end checks: proves every box and arrow of the diagram works.
# Usage: make test   (or ./scripts/test-e2e.sh after all stages are applied)
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)/terraform"
out() { terraform -chdir="$ROOT/$1" output -raw "$2"; }

FQDN=$(out 0-foundation edge_fqdn)
EDGE_IP=$(out 0-foundation edge_address)
CONSUMER=$(out 0-foundation consumer_project_id)
PRODUCER=$(out 0-foundation producer_project_id)
REGION=$(out 0-foundation region)
BACKEND=$(out 3-producer-publish backend_service_name)
URL="https://${FQDN}"

pass=0; fail=0
check() { # check "<description>" <command...>
  local desc=$1; shift
  if "$@"; then echo "  PASS  $desc"; pass=$((pass+1)); else echo "  FAIL  $desc"; fail=$((fail+1)); fi
}

echo "Target: $URL  (edge IP $EDGE_IP)"
echo
echo "[1] Edge: DNS, certificate, redirect"
check "DNS $FQDN resolves to $EDGE_IP" \
  bash -c "dig +short $FQDN | grep -qx $EDGE_IP"
check "Google-managed certificate is ACTIVE" \
  bash -c "gcloud compute ssl-certificates list --project $CONSUMER --format='value(managed.status)' | grep -qx ACTIVE"
check "HTTP redirects to HTTPS (301)" \
  bash -c "[ \"\$(curl -s -o /dev/null -w '%{http_code}' http://$FQDN/)\" = 301 ]"

echo
echo "[2] Full path: user -> Cloud Armor -> XLB -> PSC -> ILB -> NGINX -> Flask"
BODY=$(curl -sS --fail "$URL/" 2>&1)
echo "      response: $BODY"
check "HTTPS 200 with a publicly trusted certificate (no -k)" \
  bash -c "curl -sS --fail -o /dev/null $URL/"
check "Flask saw the request over TLS (scheme=https, hop 4)" \
  bash -c "echo '$BODY' | grep -q '\"scheme\": *\"https\"'"

echo
echo "[3] Cloud Armor (WAF)"
check "SQL injection is blocked (403)" \
  bash -c "[ \"\$(curl -s -o /dev/null -w '%{http_code}' \"$URL/?id=1%27%20OR%20%271%27=%271\")\" = 403 ]"
check "XSS is blocked (403)" \
  bash -c "[ \"\$(curl -s -o /dev/null -w '%{http_code}' \"$URL/?q=%3Cscript%3Ealert(1)%3C/script%3E\")\" = 403 ]"

echo
echo "[4] Private Service Connect"
check "Consumer connection to the service attachment is ACCEPTED" \
  bash -c "gcloud compute service-attachments describe app-ilb --region $REGION --project $PRODUCER \
    --format='value(connectedEndpoints[].status)' | grep -q ACCEPTED"

echo
echo "[5] Internal hops are HTTPS"
check "XLB backend service protocol is HTTPS (hop 2)" \
  bash -c "gcloud compute backend-services list --global --project $CONSUMER \
    --filter='loadBalancingScheme=EXTERNAL_MANAGED AND protocol=HTTPS' --format='value(name)' | grep -q ."
check "ILB backend service protocol is HTTPS (hop 3)" \
  bash -c "[ \"\$(gcloud compute backend-services describe $BACKEND --region $REGION --project $PRODUCER --format='value(protocol)')\" = HTTPS ]"
check "ILB sees NGINX endpoints HEALTHY over HTTPS" \
  bash -c "gcloud compute backend-services get-health $BACKEND --region $REGION --project $PRODUCER \
    --format='value(status.healthStatus[].healthState)' | grep -q HEALTHY"

echo
echo "Result: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
