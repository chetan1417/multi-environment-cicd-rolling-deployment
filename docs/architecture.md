# Distributed Multi-Environment Orchestration Platform — Architecture

## Overview

This platform combines an internal CI/CD build pipeline (**GitLab → TeamCity → Gitea Container Registry**) with a **Distributed Load-Balancing Mesh** controlled by a Bash deployment orchestrator:

* **CI/CD Separation:** Developers push source code to **GitLab**. **TeamCity** builds Docker images and pushes versioned artifacts to the **Gitea Container Registry**.
* **Distributed Ingress:** Every application server runs HAProxy as an independent L7 ingress router capable of routing traffic to all 7 environments across all 3 servers (21 container targets total).
* **Service-Granular Rollouts:** Deployments operate at the individual service-instance level (e.g., `s1-prod`), never taking down an entire host or disrupting sibling environments.

---

## 1. End-to-End CI/CD Pipeline

```text
Developer pushes code
        │
        ▼
GitLab (Source Repository)
        │  (VCS trigger)
        ▼
TeamCity (CI Build Server)
├── Build Docker Image
└── Push Image to Gitea Registry
        │
        ▼
Gitea Container Registry (:3000)
(Versioned Artifact Storage)
        │
        ▼
Deployer Node — Rolling Deployment Orchestrator (deploy.sh)
├── Acquire per-environment lock (/tmp/<env>-deploy.lock)
├── Pre-flight checks (Docker, HAProxy config/socket, .env file, image pre-pull)
└── Sequential rollout (server1 → server2 → server3):
    ├── Skip if target image is already running (idempotency)
    ├── Drain target instance across all 3 HAProxy nodes
    ├── Wait for active connections to reach 0
    ├── Replace container with CPU/RAM limits and environment file
    ├── Sustained health validation (12 consecutive /health checks)
    │     └── On failure: roll back node to previous image & halt rollout
    ├── Restore traffic with stepped warmup weights (10% → 50% → 100%)
    └── Clean up old local images & move to next server
```

---

## 2. Cluster Topology

| Node | IP Address | Role |
|---|---|---|
| `deployer` | `192.168.56.10` | Orchestration Control Plane & Gitea Container Registry |
| `server1` | `192.168.56.11` | Distributed HAProxy Ingress + 7 Environment Containers |
| `server2` | `192.168.56.12` | Distributed HAProxy Ingress + 7 Environment Containers |
| `server3` | `192.168.56.13` | Distributed HAProxy Ingress + 7 Environment Containers |

---

## 3. Deployer Node Responsibilities (`192.168.56.10`)

The deployer VM acts strictly as the **infrastructure control plane** and never serves application traffic:

| Responsibility | Description |
|---|---|
| **Deployment Orchestrator** | Executes `./deploy.sh <env> <tag>` rolling updates |
| **SSH Control Plane** | Remotely manages Docker daemons and HAProxy sockets across nodes |
| **Container Registry** | Hosts the Gitea Container Registry (`:3000`) storing images pushed by TeamCity |
| **Global Traffic Coordinator** | Drains, monitors active sessions, and warms up backend weights across all HAProxy nodes |
| **Health & Rollback Engine** | Enforces sustained health checks and triggers automatic per-node rollback on failure |

---

## 4. Application Node & Environment Matrix

Each application server (`server1`, `server2`, `server3`) acts simultaneously as an **L7 Ingress Node** (HAProxy on port `80`) and an **Application Host** running 7 isolated environment containers:

| Environment | Container Name | Example Image | Host Port | Container Port | CPU / RAM Limit |
|---|---|---|---|---|---|
| `dev` | `dev` | `dev-app:v3` | `3001` | `3000` | `0.5 CPU / 256m` |
| `dev2` | `dev2` | `dev2-app:v5` | `3002` | `3000` | `0.5 CPU / 256m` |
| `qa` | `qa` | `qa-app:v2` | `3003` | `3000` | `1.0 CPU / 512m` |
| `qa2` | `qa2` | `qa2-app:v4` | `3004` | `3000` | `1.0 CPU / 512m` |
| `prod` | `prod` | `prod-app:v10` | `3005` | `3000` | `2.0 CPU / 2g` |
| `pre_prod` | `pre_prod` | `preprod-app:v7` | `3006` | `3000` | `1.0 CPU / 1g` |
| `pre_prod2` | `pre_prod2` | `preprod2-app:v8` | `3007` | `3000` | `1.0 CPU / 1g` |

### Total Cluster Footprint

| Resource | Count |
|---|---|
| Application Servers | 3 |
| Distributed HAProxy Instances | 3 |
| Isolated Environments | 7 |
| Running Application Containers | 21 |
| Distributed HAProxy Backend Pools | 7 |
| Total HAProxy Backend Targets | 21 |

---

## 5. Visual Architecture

```text
                             CLIENTS
                                │
                         DNS / DOMAIN
                                │
          ┌─────────────────────┼─────────────────────┐
          │                     │                     │
          ▼                     ▼                     ▼
   ┌──────────────┐      ┌──────────────┐      ┌──────────────┐
   │   SERVER 1   │      │   SERVER 2   │      │   SERVER 3   │
   │ 192.168.56.11│      │ 192.168.56.12│      │ 192.168.56.13│
   │--------------│      │--------------│      │--------------│
   │   HAProxy    │      │   HAProxy    │      │   HAProxy    │
   │ (L7 Ingress) │      │ (L7 Ingress) │      │ (L7 Ingress) │
   │--------------│      │--------------│      │--------------│
   │ dev    :3001 │      │ dev    :3001 │      │ dev    :3001 │
   │ dev2   :3002 │      │ dev2   :3002 │      │ dev2   :3002 │
   │ qa     :3003 │      │ qa     :3003 │      │ qa     :3003 │
   │ qa2    :3004 │      │ qa2    :3004 │      │ qa2    :3004 │
   │ prod   :3005 │      │ prod   :3005 │      │ prod   :3005 │
   │ pre1   :3006 │      │ pre1   :3006 │      │ pre1   :3006 │
   │ pre2   :3007 │      │ pre2   :3007 │      │ pre2   :3007 │
   └──────────────┘      └──────────────┘      └──────────────┘
          ▲                     ▲                     ▲
          └─────────────────────┼─────────────────────┘
                                │
             SSH + Socat Control Plane & Image Pulls
                                │
                     ┌─────────────────────┐
                     │    DEPLOYER NODE    │
                     │    192.168.56.10    │
                     │  deploy.sh + Gitea  │
                     │  Container Registry │
                     └─────────────────────┘
                                ▲
                                │  Docker Image Push
                     ┌─────────────────────┐
                     │      TeamCity       │
                     │   (CI Build Node)   │
                     └─────────────────────┘
                                ▲
                                │  VCS Trigger
                     ┌─────────────────────┐
                     │       GitLab        │
                     │ (Source Repository) │
                     └─────────────────────┘
```

*Note: Each HAProxy instance runs independently without peer state-syncing. Every instance holds the full backend pool for all 3 servers and is coordinated simultaneously by the Deployer Node over SSH + `socat`.*

---

## 6. Distributed Traffic Flow

1. **Ingress Entry:** A user requests `http://<domain>/prod`. DNS resolves to any of the three ingress nodes (`server1`, `server2`, or `server3`).
2. **Global Backend Evaluation:** Regardless of which server receives the request, its HAProxy instance evaluates `prod_backend`, which tracks the health and weights of `s1-prod`, `s2-prod`, and `s3-prod`.
3. **Cross-Node Load Balancing:** HAProxy strips the `/prod` prefix and forwards the request via round-robin to `server1:3005`, `server2:3005`, or `server3:3005`.

---

## 7. Service-Granular Rolling Deployment Workflow (`./deploy.sh prod v11`)

Unlike host-level draining (which takes down an entire server and disrupts all environments), deployments target **one specific `(server, environment)` pair at a time**:

1. **Lock & Pre-Flight Validation:** The deployer acquires `/tmp/prod-deploy.lock`, validates `/etc/haproxy/haproxy.cfg`, checks the admin socket (`/run/haproxy/admin.sock`), verifies `/opt/apps/prod.env`, and pre-pulls `prod-app:v11` from the Gitea Container Registry on all 3 nodes.
2. **Idempotency Check:** If a server is already running the target image, it is skipped cleanly.
3. **Global Instance Drain (`s1-prod`):** The deployer instructs **all three** HAProxy instances (`server1`, `server2`, `server3`) via `socat` to set `prod_backend/s1-prod` to `state drain`.
4. **Zero-Downtime Session Drain:** The deployer polls active sessions across all three HAProxy instances until `s1-prod` reaches `0` active connections (or hits the `90s` drain timeout). `s2-prod` and `s3-prod` seamlessly absorb all production traffic, while sibling environments (`dev`, `qa`, etc.) on `server1` remain untouched.
5. **Container Replacement:** On `server1` only, the `prod` container is stopped, removed, and recreated with `prod-app:v11` and strict CPU/memory limits (`2 CPU`, `2g RAM`).
6. **Sustained Health Gating & Per-Node Rollback:** The deployer polls `http://localhost:3005/health` on `server1` until it achieves **12 consecutive healthy responses** (`5s` interval, `60s` total). If health validation fails, the script automatically rolls `s1-prod` back to its previous image, restores traffic, and halts the rollout immediately so remaining servers stay untouched (blast-radius containment).
7. **Graduated Traffic Warmup & Cleanup:** All three HAProxy instances restore `prod_backend/s1-prod` to `state ready` using stepped weights (`10% -> 50% -> 100%`, `5s` per step) to prevent cold-start latency spikes. Old local images beyond the 2 most recent are pruned on the node.
8. **Sequential Rollout:** Steps 2–7 repeat for `s2-prod` (`server2`) and finally `s3-prod` (`server3`).

### Environment Isolation During `prod` Rollout

| Environment | Status During `prod` Deployment |
|---|---|
| `dev` / `dev2` | 🟢 100% Uninterrupted |
| `qa` / `qa2` | 🟢 100% Uninterrupted |
| `pre_prod` / `pre_prod2` | 🟢 100% Uninterrupted |
| `prod` | 🔄 Zero-Downtime Rolling Rotation (`s1 -> s2 -> s3`) |