# Distributed Multi-Environment Orchestration Platform — Architecture

## Overview

Rather than relying on a single centralized load balancer routing only to local containers, this platform implements a **Distributed Load-Balancing Mesh**:

* **Every application node runs HAProxy as a distributed ingress router.**
* **Every HAProxy instance can route traffic to all 7 environments across all 3 servers (21 container targets total).**
* **Deployments operate at the individual service-instance level (`s1-prod`), never taking down an entire host or disrupting sibling environments.**

---

## 1. Cluster Topology

| Node | IP Address | Role |
|---|---|---|
| `deployer` | `192.168.56.10` | Orchestration Control Plane, Gitea & Container Registry |
| `server1` | `192.168.56.11` | Distributed HAProxy Ingress + 7 Environment Containers |
| `server2` | `192.168.56.12` | Distributed HAProxy Ingress + 7 Environment Containers |
| `server3` | `192.168.56.13` | Distributed HAProxy Ingress + 7 Environment Containers |

---

## 2. Deployer Node Responsibilities (`192.168.56.10`)

The deployer VM acts strictly as the **infrastructure control plane** and never serves application traffic:

| Responsibility | Description |
|---|---|
| **Deployment Orchestrator** | Executes `./deploy.sh <env> <tag>` rolling updates |
| **SSH Control Plane** | Remotely manages Docker daemons and HAProxy sockets across nodes |
| **Container Registry & Git** | Hosts Gitea source repositories and container registry (`:3000`) |
| **Global Traffic Coordinator** | Drains, monitors active sessions, and warms up backend weights across all HAProxy nodes |
| **Health & Rollback Engine** | Enforces sustained health checks and triggers automatic rollback on failure |

---

## 3. Application Node & Environment Matrix

Each application server (`server1`, `server2`, `server3`) acts simultaneously as an **L7 Ingress Node** (HAProxy on port `80`) and an **Application Host** running 7 isolated environment containers:

| Environment | Container Name | Example Image | Host Port | Container Port | CPU / RAM Limit |
|---|---|---|---|---|
| `dev` | `dev` | `dev-app:v3` | `3001` | `3000` (`0.5 CPU / 256m`) |
| `dev2` | `dev2` | `dev2-app:v5` | `3002` | `3000` (`0.5 CPU / 256m`) |
| `qa` | `qa` | `qa-app:v2` | `3003` | `3000` (`1.0 CPU / 512m`) |
| `qa2` | `qa2` | `qa2-app:v4` | `3004` | `3000` (`1.0 CPU / 512m`) |
| `prod` | `prod` | `prod-app:v10` | `3005` | `3000` (`2.0 CPU / 2g`) |
| `pre_prod` | `pre_prod` | `preprod-app:v7` | `3006` | `3000` (`1.0 CPU / 1g`) |
| `pre_prod2` | `pre_prod2` | `preprod2-app:v8` | `3007` | `3000` (`1.0 CPU / 1g`) |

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

## 4. Visual Architecture

```text
                          CLIENTS
                             │
                      DNS / DOMAIN
                             │
       ┌─────────────────────┼─────────────────────┐
       │                     │                     │
       ▼                     ▼                     ▼
  ┌────────────┐       ┌────────────┐       ┌────────────┐
  │  SERVER 1  │       │  SERVER 2  │       │  SERVER 3  │
  │ 192.168.   │       │ 192.168.   │       │ 192.168.   │
  │   56.11    │       │   56.12    │       │   56.13    │
  │------------│       │------------│       │------------│
  │  HAProxy   │◄─────►│  HAProxy   │◄─────►│  HAProxy   │
  │------------│       │------------│       │------------│
  │ dev  :3001 │       │ dev  :3001 │       │ dev  :3001 │
  │ dev2 :3002 │       │ dev2 :3002 │       │ dev2 :3002 │
  │ qa   :3003 │       │ qa   :3003 │       │ qa   :3003 │
  │ qa2  :3004 │       │ qa2  :3004 │       │ qa2  :3004 │
  │ prod :3005 │       │ prod :3005 │       │ prod :3005 │
  │ pre1 :3006 │       │ pre1 :3006 │       │ pre1 :3006 │
  │ pre2 :3007 │       │ pre2 :3007 │       │ pre2 :3007 │
  └────────────┘       └────────────┘       └────────────┘
        ▲                    ▲                    ▲
        └────────────────────┼────────────────────┘
                             │
                 SSH + Socat Control Plane
                             │
                     ┌───────────────┐
                     │ DEPLOYER NODE │
                     │ 192.168.56.10 │
                     └───────────────┘
```

---

## 5. Distributed Traffic Flow

1. **Ingress Entry:** A user requests `http://<domain>/prod`. DNS resolves to any of the three ingress nodes (`server1`, `server2`, or `server3`).
2. **Global Backend Evaluation:** Even if the request lands on `server2`'s HAProxy, `server2` evaluates `prod_backend`, which tracks the health and weights of `s1-prod`, `s2-prod`, and `s3-prod`.
3. **Cross-Node Load Balancing:** `server2`'s HAProxy strips the `/prod` prefix and forwards the request via round-robin to `server1:3005`, `server2:3005`, or `server3:3005`.

---

## 6. Service-Granular Rolling Deployment Workflow (`./deploy.sh prod v11`)

Unlike host-level draining (which takes down an entire server and disrupts all environments), deployments target **one specific `(server, environment)` pair at a time**:

1. **Lock & Pre-Flight Validation:** The deployer acquires `/tmp/prod-deploy.lock`, validates `haproxy.cfg`, checks the admin socket (`/run/haproxy/admin.sock`), verifies `/opt/apps/prod.env`, and pre-pulls `prod-app:v11` on all nodes.
2. **Global Instance Drain (`s1-prod`):** The deployer instructs **all three** HAProxy instances (`server1`, `server2`, `server3`) via `socat` to set `prod_backend/s1-prod` to `state drain`.
3. **Zero-Downtime Session Drain:** The deployer polls active sessions across all three HAProxy instances until `s1-prod` reaches `0` active connections. `s2-prod` and `s3-prod` seamlessly absorb all production traffic, while `s1-dev`, `s1-qa`, etc. on `server1` remain untouched.
4. **Container Replacement:** On `server1` only, the `prod` container is stopped, removed, and recreated with `prod-app:v11` and strict CPU/memory limits (`2 CPU`, `2g RAM`).
5. **Sustained Health Gating:** The deployer polls `http://localhost:3005/health` on `server1` until it achieves **12 consecutive healthy responses** (`60s` total). If health validation fails, the script automatically rolls `s1-prod` back to the previous image.
6. **Graduated Traffic Warmup:** All three HAProxy instances restore `prod_backend/s1-prod` to `state ready` using stepped weights (`10% -> 50% -> 100%`) to prevent cold-start latency spikes.
7. **Sequential Rollout:** Steps 2–6 repeat for `s2-prod` (`server2`) and finally `s3-prod` (`server3`).

### Environment Isolation During `prod` Rollout

| Environment | Status During `prod` Deployment |
|---|---|
| `dev` / `dev2` | 🟢 100% Uninterrupted |
| `qa` / `qa2` | 🟢 100% Uninterrupted |
| `pre_prod` / `pre_prod2` | 🟢 100% Uninterrupted |
| `prod` | 🔄 Zero-Downtime Rolling Rotation (`s1 -> s2 -> s3`) |