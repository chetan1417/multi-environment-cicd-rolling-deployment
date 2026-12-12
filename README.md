# Multi-Environment CI/CD Rolling Deployment

A distributed multi-environment CI/CD orchestration platform designed to automate container deployments using Docker, Bash, and HAProxy, with controlled traffic draining, health checks, progressive traffic restoration, and rollback mechanisms.

## Architecture Overview

The deployment pipeline follows this flow:

**GitLab (Source Code) → TeamCity (CI Build & Push) → Gitea (Container Registry) → Deployer Node (Bash Orchestrator) → HAProxy → Application Servers**

### Key Components

- **GitLab:** Source code management.
- **TeamCity:** CI pipeline for building container images and pushing them to the registry.
- **Gitea:** Private container registry.
- **Bash Orchestrator:** Coordinates deployments across multiple environments and application servers.
- **Docker:** Runs containerized application instances.
- **HAProxy:** Handles HTTP routing, load balancing, traffic draining, and progressive traffic restoration.

## Deployment Features

- Multi-environment container deployment.
- Centralized deployment orchestration.
- HAProxy runtime traffic management.
- Controlled rolling deployment across application servers.
- Application health validation.
- Progressive traffic restoration.
- Previous-image rollback on deployment failure.

## Project Documentation

- [Architecture Documentation](docs/architecture.md)
- [Deployment Orchestrator](deployment/deploy.sh)
- [HAProxy Configuration](haproxy/haproxy.cfg)

## Usage

Navigate to the deployment directory:

```bash
cd deployment
```

Execute the deployment script:

```bash
./deploy.sh <environment> <image_tag>
```

Example:

```bash
./deploy.sh prod v3
```

**Note:** Configure the required server IPs, SSH credentials, registry details, and deployment settings in the script before execution.

## Technology Stack

GitLab | TeamCity | Gitea | Docker | Bash | HAProxy | Linux | SSH