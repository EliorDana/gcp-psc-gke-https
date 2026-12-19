# GCP: HTTPS end-to-end through Private Service Connect to GKE

External users reach a Flask app on GKE in **Project B**. The path goes through:
- **Cloud Armor** and a **global external HTTPS load balancer** in **Project A**;
- **Private Service Connect** into Project B;
- a **regional internal HTTPS load balancer** and the **NGINX Ingress** in Project B.

Every hop is TLS. Everything is Terraform, built on [Cloud Foundation Fabric](https://github.com/GoogleCloudPlatform/cloud-foundation-fabric) modules `v61.0.0`.

```
user ─▶ Cloud Armor ─▶ External ALB (HTTPS) ─▶ PSC ─▶ Internal ALB (HTTPS) ─▶ GKE ─▶ NGINX Ingress ─▶ Flask (TLS)
        └──────────── Project A / VPC A ──────────┘    └─────────────────── Project B / VPC B ──────────────────┘
```

- How it works, hop by hop: [docs/architecture.md](docs/architecture.md)

## Repository layout

```
terraform/
  0-foundation/          projects A+B, state bucket, public IP (+ sslip.io hostname)
  1-producer-infra/      VPC B (nodes, proxy-only, PSC NAT), Cloud NAT, firewall, GKE, Artifact Registry
  2-producer-workloads/  private CA, cert-manager, F5 NGINX Ingress (standalone NEG), Flask app
  3-producer-publish/    regional internal HTTPS ALB + PSC service attachment
  4-consumer-edge/       VPC A, Cloud Armor, global external HTTPS ALB, PSC NEG, HTTP->HTTPS redirect
k8s/charts/              flask-app and internal-ca-issuer Helm charts
app/                     Flask app (gunicorn serves TLS)
scripts/test-e2e.sh      end-to-end verification
```

## Prerequisites

- Terraform ≥ 1.12.2, Helm 3+, Docker, and the gcloud CLI with `gke-gcloud-auth-plugin`.
- `gcloud auth login` and `gcloud auth application-default login`.
- An **open** billing account, and permission to create projects.

## Deploy

```bash
cp terraform/0-foundation/terraform.tfvars.example terraform/0-foundation/terraform.tfvars
# edit: billing_account, prefix (unique), region, zone

make foundation                  # stage 0 on local state
make foundation-migrate-state    # move stage 0 state into the new GCS bucket
make apply-1-producer-infra      # VPC B + GKE (~10 min)
make image                       # build & push the Flask image
make apply-2-producer-workloads  # cert-manager, NGINX, app
make apply-3-producer-publish    # internal ALB + service attachment
make apply-4-consumer-edge       # Cloud Armor + external ALB + PSC NEG
```

The Google-managed certificate can take 15–60 minutes to become `ACTIVE` after stage 4.

## Test

```bash
make test
```

The script checks:
- DNS, the managed certificate and the HTTP→HTTPS redirect;
- a trusted HTTPS 200 from the app, with `scheme=https` reported by Flask (the last hop is TLS);
- Cloud Armor blocking SQL injection and XSS (403);
- the PSC connection being `ACCEPTED`;
- both backend services using HTTPS, with NGINX endpoints `HEALTHY`.

To use kubectl:
```bash
gcloud container clusters get-credentials gke-app --zone <zone> --project <producer-project> --dns-endpoint
```

## Teardown

```bash
make destroy   # stages 4 -> 1 (stage 0 kept; instructions printed to remove it)
```

GKE's NEG controller deletes the `nginx-ingress-443` NEG when the NGINX Service is removed, during stage 2's destroy. If destroying stage 1 fails because the VPC is still in use, check for a leftover NEG:
`gcloud compute network-endpoint-groups list --project <producer-project>`, then delete it.

## If the managed certificate stays `PROVISIONING`

Issuing a certificate on the shared sslip.io domain can occasionally stall. To switch the edge to a self-signed certificate, run `make apply-4-consumer-edge` with `TF_VAR_edge_certificate_mode=self-signed`. Every hop is still TLS, but clients must then use `curl -k`, and the test's "certificate ACTIVE" check will fail by design.

## Cost (approximate, while running)

Mainly 2 × e2-standard-2 nodes, two load balancers' forwarding rules, Cloud NAT and the Cloud Armor policy plus its rules. That's a few US dollars per day; the zonal GKE control plane is covered by the free tier. Destroy after testing.

## Known limitations and next steps

- Zonal cluster with one node pool: a zone outage takes the app down. Next: a regional cluster.
- No monitoring or alerting yet. Next: uptime check and alert on the public URL, budget alert, and a log-based metric for Cloud Armor denies.
- No CI. Next: `terraform fmt`/`validate`/`tflint`/`checkov` on pull requests, and `plan` posted as a PR comment.
