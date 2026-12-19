# Architecture

```
                         HTTPS on every hop ─────────────────────────────────────────────────────────────▶

 ┌──────────┐    ┌──────────── Project A │ VPC A (consumer) ────────────┐        ┌──────────────── Project B │ VPC B (producer) ─────────────────────────────┐
 │ external │    │                                                       │        │                                                                        │
 │   user   │──▶ │  Cloud Armor ──▶ Global external ALB ──▶ PSC NEG ─────┼─ PSC ─┼─▶ Service ──▶ Regional internal ──▶ NGINX Ingress ──▶ Flask app        │
 └──────────┘    │  (WAF, rate)     (HTTPS, managed cert)   (10.100.0.x) │        │   attachment   ALB (HTTPS)          (GKE pods,        (GKE pods,      │
                 │                                                       │        │   (psc-nat)    (proxy-only subnet)  standalone NEG)   gunicorn TLS)    │
                 └───────────────────────────────────────────────────────┘        └────────────────────────────────────────────────────────────────────────┘
```

## The life of one request

| # | From → To | What happens | TLS cert presented | Where in code |
|---|-----------|--------------|--------------------|---------------|
| 1 | User → global external ALB | DNS `<ip>.sslip.io` resolves to the anycast IP. A Google Front End (GFE) near the user terminates TLS. Cloud Armor evaluates the request (WAF, rate limit) *before* it reaches any backend. Port 80 only returns a 301 to HTTPS. | Google-managed public cert (auto-renewed) | `terraform/4-consumer-edge` |
| 2 | External ALB → internal ALB | The backend service's only backend is a **PSC NEG**. Traffic leaves Project A through Private Service Connect, gets source-NATed into Project B's `psc-nat` subnet and lands on the **service attachment**, which forwards to the internal ALB's forwarding rule. Backend protocol is HTTPS. | Internal ALB cert from the private CA | `terraform/3-producer-publish`, `terraform/2-producer-workloads/pki.tf` |
| 3 | Internal ALB → NGINX | Envoy proxies (running with IPs from the `ilb-proxy-only` subnet) open a new TLS connection directly to the **NGINX pod IPs**, which are the endpoints of a standalone zonal NEG. | NGINX: cert-manager cert for the host (default-server cert if no SNI) | `terraform/2-producer-workloads/main.tf` |
| 4 | NGINX → Flask | NGINX matches the Ingress rule on the Host header and proxies over HTTPS (`nginx.org/ssl-services`) to the app Service. A NetworkPolicy allows only the NGINX namespace. | gunicorn: cert-manager cert for `flask-app.app.svc` | `k8s/charts/flask-app` |

The app returns `"scheme": "https"`, which proves hop 4 was TLS. The end-to-end test checks every hop: `scripts/test-e2e.sh`.

### Reading a real response

```json
"via": "1.1 google, 1.1 google",
"x_forwarded_for": "<client IP>,136.69.37.61,35.191.113.53,10.10.0.6, 10.10.2.2",
"x_forwarded_proto": "https",
"scheme": "https"
```
- `via`: two Google proxies handled the request, the external ALB and then the internal ALB.
- `x_forwarded_for`: the hops in order:
  1. the user;
  2. the public anycast IP;
  3. a Google Front End (35.191.x.x);
  4. the internal ALB's forwarding rule (10.10.0.6, `gke-nodes` subnet);
  5. the Envoy proxy that called NGINX (10.10.2.2, `ilb-proxy-only` subnet).
- `scheme: https`: gunicorn terminated TLS, so NGINX → app (hop 4) was encrypted.

At the network level, PSC source-NATs consumer connections into the producer's `psc-nat` range (10.10.4.0/24), so VPC B never routes to VPC A. The `X-Forwarded-For` header is different: it is HTTP metadata written by the Google proxies. It records the GFE address (35.191.x.x), not the NAT address, so do not use it to reason about the PSC NAT. To see the NAT range in use, look at the producer's service attachment and the internal ALB's logs.

## Components, in plain words

**Cloud Armor** is Google's WAF and DDoS protection. It is a *security policy* attached to the external ALB's backend service. Our rules:
- The OWASP Core Rule Set 3.3 groups (SQLi, XSS, LFI, RFI, RCE, scanners, protocol attacks, session fixation) return 403.
- Each client IP may send 100 requests per minute; above that it gets 429.

Logging is verbose, so each block shows which signature matched.

**The global external Application Load Balancer** is Envoy-based (`EXTERNAL_MANAGED`). It runs on Google's edge network, behind one anycast IP. It is made of:
- a forwarding rule, which binds the IP and port 443;
- a target HTTPS proxy, which holds the certificate and the SSL policy (TLS 1.2+, MODERN ciphers);
- a URL map, which does the routing;
- a backend service, which carries the protocol, Cloud Armor and logging;
- the backend itself, which is a NEG.

**Private Service Connect (PSC)** exposes one service from one VPC to another without peering, VPN or shared routing. Each side has its part:
- The *producer* (Project B) publishes a **service attachment** in front of an internal load balancer.
- The *consumer* (Project A) connects to it, here through a **PSC NEG** used as a load-balancer backend.

Because traffic is NATed into the producer's `psc-nat` range, the two VPCs may even use overlapping IPs. Access is explicit: `ACCEPT_MANUAL` with Project A on the accept list.

**The regional internal Application Load Balancer** is Envoy-based (`INTERNAL_MANAGED`) and gets a private IP in VPC B.
- It needs a **proxy-only subnet**, which is where its Envoy proxies get their IPs.
- It must have **global access** enabled, so the global consumer load balancer can reach it through PSC.

**GKE (Standard, private).** The nodes have no public IPs, and Cloud NAT gives them egress. The control plane has no IP endpoint at all: kubectl and Terraform reach it through its **DNS endpoint**, which IAM authorizes. Other features:
- **Workload Identity:** pods get IAM identities without node keys.
- **Dataplane V2:** eBPF networking that also enforces NetworkPolicy.
- **Shielded nodes**.
- A dedicated node service account with minimal roles.
- The REGULAR release channel, with auto-upgrade and auto-repair.

**Standalone NEG.** The annotation `cloud.google.com/neg: {"exposed_ports":{"443":{"name":"nginx-ingress-443"}}}` on the NGINX Service makes GKE's NEG controller keep a zonal network endpoint group. That group holds the NGINX **pod IPs** and is updated as pods come and go. Terraform then uses the group as the internal load balancer's backend. This is called *container-native load balancing*: there's no node hop, and no kube-proxy hop.

**The F5 NGINX Ingress Controller** is the "Nginx Ingress" box. It turns Ingress objects into NGINX configuration. We use F5's controller because the community `kubernetes/ingress-nginx` project was retired in March 2026.

**cert-manager** issues and renews certificates inside the cluster. It uses a `ClusterIssuer` of type CA, backed by the private CA that Terraform creates.

**The Flask app** runs under gunicorn, which serves TLS on port 8443. The pod is locked down to Pod Security "restricted":
- it runs as non-root with a read-only root filesystem;
- it drops all Linux capabilities and uses the RuntimeDefault seccomp profile;
- it mounts no service account token.

## Networks

| VPC | Subnet | Range | Purpose |
|-----|--------|-------|---------|
| A | `psc-backends` | 10.100.0.0/24 | IP of the PSC NEG endpoint (consumer side) |
| B | `gke-nodes` | 10.10.0.0/24 | Nodes and the internal LB forwarding rule |
| B | `gke-nodes` / `pods` (secondary) | 10.20.0.0/16 | Pod IPs (VPC-native) |
| B | `gke-nodes` / `services` (secondary) | 10.30.0.0/20 | ClusterIP services |
| B | `ilb-proxy-only` | 10.10.2.0/23 | Envoy proxies of the internal ALB |
| B | `psc-nat` | 10.10.4.0/24 | Source NAT for PSC consumer traffic |

Firewall rules in VPC B: everything is denied by default. Only two ingress flows are allowed, both to the nodes tagged `gke-app-nodes` on TCP 443:
1. from the proxy-only range;
2. from Google's health-check ranges.

## Terraform layout: why five stages

| Stage | Project | Creates | Why it is separate |
|-------|---------|---------|--------------------|
| `0-foundation` | both | Both projects, the state bucket, the public IP | Everything else needs these. It starts on local state, then migrates into the bucket it created. |
| `1-producer-infra` | B | VPC B, NAT, firewall, service account, registry, GKE | The cluster must exist before any Kubernetes provider can be configured. |
| `2-producer-workloads` | B | PKI, cert-manager, NGINX, the app | The Kubernetes and Helm providers are configured from stage 1's outputs. |
| `3-producer-publish` | B | Internal ALB and service attachment | Its backend (the NEG) exists only after NGINX is running. |
| `4-consumer-edge` | A | VPC A, Cloud Armor, external ALB, PSC NEG | It consumes the service attachment that stage 3 publishes. |

Stages pass values through read-only `terraform_remote_state` outputs. All state lives in one versioned, private GCS bucket, under a different prefix for each stage.
