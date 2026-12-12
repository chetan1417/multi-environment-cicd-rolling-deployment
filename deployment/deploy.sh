#!/bin/bash

# ==============================================================================
# DISTRIBUTED MULTI-ENVIRONMENT ROLLING DEPLOYMENT ORCHESTRATOR
#
# Author: <YOUR_NAME>
#
# Purpose:
#   Centralized orchestration system for distributed rolling deployments across
#   multiple HAProxy-managed application environments.
#
# Features:
#
#   ✅ Distributed rolling deployment
#   ✅ Zero-downtime deployment
#   ✅ HAProxy traffic draining
#   ✅ Sustained health validation
#   ✅ Automatic rollback
#   ✅ Environment isolation
#   ✅ Deployment locking
#   ✅ Resource isolation
#   ✅ Audit logging
#   ✅ Warmup traffic restoration
#   ✅ Safe image cleanup
#   ✅ Idempotent deployment
#   ✅ HAProxy validation
#   ✅ Deployment timing
#   ✅ Failure observability
#
# ==============================================================================

set -Eeuo pipefail

START_TIME=$(date +%s)

# ==============================================================================
# USAGE
# ==============================================================================
#
# ./deploy.sh <environment> <image_tag>
#
# ------------------------------------------------------------------------------
# EXAMPLE USED IN TESTED LAB:
#
# ./deploy.sh prod v2
# ./deploy.sh qa v5
#
# ------------------------------------------------------------------------------
#
# PRODUCTION EXAMPLE:
#
# ./deploy.sh prod release-2026-05
#
# ==============================================================================

ENV_NAME="${1:-}"
IMAGE_TAG="${2:-}"

if [[ -z "$ENV_NAME" || -z "$IMAGE_TAG" ]]; then
  echo "Usage: ./deploy.sh <environment> <image_tag>"
  exit 1
fi

# ==============================================================================
# VALID ENVIRONMENTS
# ==============================================================================

VALID_ENVS=(
  "dev"
  "dev2"
  "qa"
  "qa2"
  "prod"
  "pre_prod"
  "pre_prod2"
)

if [[ ! " ${VALID_ENVS[*]} " =~ (^|[[:space:]])"${ENV_NAME}"($|[[:space:]]) ]]; then
  echo "❌ Invalid environment: $ENV_NAME"
  exit 1
fi

# ==============================================================================
# SSH CONFIGURATION
# ==============================================================================
#
# Replace the values below according to your infrastructure.
#
# ------------------------------------------------------------------------------
# EXAMPLE USED IN TESTED LAB:
#
# SSH_USER="vagrant"
# SSH_KEY_PATH="/home/vagrant/.ssh/id_ed25519"
#
# ------------------------------------------------------------------------------
#
# PRODUCTION EXAMPLE:
#
# SSH_USER="deploy"
# SSH_KEY_PATH="/home/deploy/.ssh/id_ed25519"
#
# ------------------------------------------------------------------------------

SSH_USER="<YOUR_SSH_USER>"

SSH_KEY_PATH="<ABSOLUTE_PATH_TO_PRIVATE_KEY>"

# ==============================================================================
# CONTAINER REGISTRY
# ==============================================================================
#
# Replace with:
#
#   <registry-host>:<registry-port>
#
# ------------------------------------------------------------------------------
# EXAMPLE USED IN TESTED LAB:
#
# GITEA_REGISTRY="192.168.56.10:3000"
#
# ------------------------------------------------------------------------------
#
# PRODUCTION EXAMPLE:
#
# GITEA_REGISTRY="registry.company.internal:5000"
#
# ------------------------------------------------------------------------------

GITEA_REGISTRY="<REGISTRY_HOST>:<REGISTRY_PORT>"

# ==============================================================================
# IMAGE REPOSITORIES
# ==============================================================================
#
# Replace <REGISTRY_USERNAME> with your registry username/project namespace.
#
# ------------------------------------------------------------------------------
# EXAMPLE USED IN TESTED LAB:
#
# ["dev"]="chetan/dev-app"
# ["prod"]="chetan/prod-app"
#
# ------------------------------------------------------------------------------

declare -A ENV_IMAGES=(
  ["dev"]="<REGISTRY_USERNAME>/dev-app"
  ["dev2"]="<REGISTRY_USERNAME>/dev2-app"
  ["qa"]="<REGISTRY_USERNAME>/qa-app"
  ["qa2"]="<REGISTRY_USERNAME>/qa2-app"
  ["prod"]="<REGISTRY_USERNAME>/prod-app"
  ["pre_prod"]="<REGISTRY_USERNAME>/preprod-app"
  ["pre_prod2"]="<REGISTRY_USERNAME>/preprod2-app"
)

IMAGE_REPO="${ENV_IMAGES[$ENV_NAME]}"

FULL_IMAGE="${GITEA_REGISTRY}/${IMAGE_REPO}:${IMAGE_TAG}"

# ==============================================================================
# ENVIRONMENT PORTS
# ==============================================================================

declare -A ENV_PORTS=(
  ["dev"]=3001
  ["dev2"]=3002
  ["qa"]=3003
  ["qa2"]=3004
  ["prod"]=3005
  ["pre_prod"]=3006
  ["pre_prod2"]=3007
)

APP_PORT="${ENV_PORTS[$ENV_NAME]}"

# ==============================================================================
# CONTAINER CONFIGURATION
# ==============================================================================

CONTAINER_NAME="${ENV_NAME}"

# ==============================================================================
# ENVIRONMENT CONFIG FILES
# ==============================================================================
#
# These files must exist on ALL deployment nodes.
#
# ------------------------------------------------------------------------------
# EXAMPLE USED IN TESTED LAB:
#
# /opt/apps/prod.env
# /opt/apps/qa.env
#
# Example prod.env:
#
# ENV_DISPLAY=PRODUCTION ENVIRONMENT
# NODE_ENV=production
#
# ------------------------------------------------------------------------------

declare -A ENV_CONFIGS=(
  ["dev"]="/opt/apps/dev.env"
  ["dev2"]="/opt/apps/dev2.env"
  ["qa"]="/opt/apps/qa.env"
  ["qa2"]="/opt/apps/qa2.env"
  ["prod"]="/opt/apps/prod.env"
  ["pre_prod"]="/opt/apps/pre_prod.env"
  ["pre_prod2"]="/opt/apps/pre_prod2.env"
)

ENV_FILE="${ENV_CONFIGS[$ENV_NAME]}"

# ==============================================================================
# RESOURCE LIMITS
# ==============================================================================

declare -A CPU_LIMITS=(
  ["dev"]="0.5"
  ["dev2"]="0.5"
  ["qa"]="1"
  ["qa2"]="1"
  ["prod"]="2"
  ["pre_prod"]="1"
  ["pre_prod2"]="1"
)

declare -A MEMORY_LIMITS=(
  ["dev"]="256m"
  ["dev2"]="256m"
  ["qa"]="512m"
  ["qa2"]="512m"
  ["prod"]="2g"
  ["pre_prod"]="1g"
  ["pre_prod2"]="1g"
)

CPU_LIMIT="${CPU_LIMITS[$ENV_NAME]}"
MEMORY_LIMIT="${MEMORY_LIMITS[$ENV_NAME]}"

# ==============================================================================
# CLUSTER NODES
# ==============================================================================
#
# Replace the IP addresses below with your actual deployment node IPs.
#
# ------------------------------------------------------------------------------
# EXAMPLE USED IN TESTED LAB:
#
# ["server1"]="192.168.56.11"
# ["server2"]="192.168.56.12"
# ["server3"]="192.168.56.13"
#
# ------------------------------------------------------------------------------

declare -A SERVER_IPS=(
  ["server1"]="<SERVER1_IP>"
  ["server2"]="<SERVER2_IP>"
  ["server3"]="<SERVER3_IP>"
)

SERVERS=(
  "server1"
  "server2"
  "server3"
)

# ==============================================================================
# HAPROXY CONFIGURATION
# ==============================================================================
#
# To enable HAProxy socket:
#
# global
#     stats socket /run/haproxy/admin.sock mode 660 level admin
#
# ------------------------------------------------------------------------------

BACKEND_NAME="${ENV_NAME}_backend"

HAPROXY_SOCKET="/run/haproxy/admin.sock"

declare -A HAPROXY_SERVER_NAMES=(
  ["server1"]="s1-${ENV_NAME}"
  ["server2"]="s2-${ENV_NAME}"
  ["server3"]="s3-${ENV_NAME}"
)

# ==============================================================================
# HEALTH CHECK CONFIGURATION
# ==============================================================================

HEALTH_ENDPOINT="/health"

EXPECTED_HEALTH_RESPONSE="healthy"

HEALTH_RETRIES=30

HEALTH_INTERVAL=5

SUSTAINED_HEALTH_CHECKS=12

# ==============================================================================
# DRAIN CONFIGURATION
# ==============================================================================

DRAIN_TIMEOUT=90

POLL_INTERVAL=2

# ==============================================================================
# WARMUP CONFIGURATION
# ==============================================================================

WARMUP_WEIGHTS=(10 50 100)

WARMUP_DELAY=5

# ==============================================================================
# LOCK FILE
# ==============================================================================

LOCK_FILE="/tmp/${ENV_NAME}-deploy.lock"

# ==============================================================================
# AUDIT LOGGING
# ==============================================================================

LOG_DIR="$HOME/rolling-deploy-logs"

mkdir -p "$LOG_DIR"

LOG_FILE="${LOG_DIR}/${ENV_NAME}-$(date +%F).log"

# ==============================================================================
# GLOBAL STATE
# ==============================================================================

DRAINED_NODES=()

ROLLBACK_HANDLED=false

CLEANUP_DONE=false

# ==============================================================================
# LOGGING
# ==============================================================================

log() {

  local message="[$(date +'%F %T')] $*"

  echo "$message" | tee -a "$LOG_FILE" >&2

}

fail_exit() {

  log "❌ $1"

  exit 1

}

# ==============================================================================
# LOCKING
# ==============================================================================

acquire_lock() {

  exec 9>"$LOCK_FILE"

  if ! flock -n 9; then
    fail_exit "Another ${ENV_NAME} deployment is already running"
  fi

  log "🔒 Deployment lock acquired"

}

# ==============================================================================
# SSH HELPERS
# ==============================================================================

ssh_cmd() {

  local host=$1
  shift

  ssh \
    -i "$SSH_KEY_PATH" \
    -o BatchMode=yes \
    -o StrictHostKeyChecking=no \
    -o ConnectTimeout=5 \
    -o ServerAliveInterval=5 \
    -o ServerAliveCountMax=3 \
    "$SSH_USER@$host" "$@"

}

# ==============================================================================
# RETRY LOGIC
# ==============================================================================

retry() {

  local attempts=$1
  shift

  local count=0

  until "$@"; do

    ((count+=1))

    if (( count >= attempts )); then
      return 1
    fi

    log "🔁 Retry $count/$attempts"

    sleep 2

  done

  return 0

}

# ==============================================================================
# HAPROXY VALIDATION
# ==============================================================================

validate_haproxy() {

  local ip=$1

  ssh_cmd "$ip" \
    "sudo haproxy -c -f /etc/haproxy/haproxy.cfg >/dev/null"

}

# ==============================================================================
# HAPROXY COMMANDS
# ==============================================================================

haproxy_cmd() {

  local host=$1
  local cmd=$2

  ssh_cmd "$host" \
    "echo '$cmd' | sudo socat stdio $HAPROXY_SOCKET"

}

# ==============================================================================
# IDEMPOTENCY CHECK
# ==============================================================================

is_already_deployed() {

  local server=$1

  local ip="${SERVER_IPS[$server]}"

  local current_image

  current_image=$(
    ssh_cmd "$ip" \
      "docker inspect -f '{{.Config.Image}}' $CONTAINER_NAME 2>/dev/null || true"
  )

  [[ "$current_image" == "$FULL_IMAGE" ]]

}

# ==============================================================================
# HEALTH CHECKS
# ==============================================================================

is_healthy() {

  local ip=$1

  ssh_cmd "$ip" \
    "curl -fs http://localhost:${APP_PORT}${HEALTH_ENDPOINT} | grep -qi '$EXPECTED_HEALTH_RESPONSE'"

}

wait_for_health() {

  local server=$1

  local ip="${SERVER_IPS[$server]}"
  local target_name="${HAPROXY_SERVER_NAMES[$server]}"

  local consecutive_success=0

  log "🩺 Waiting for sustained health on $target_name"

  for ((i=1; i<=HEALTH_RETRIES; i++)); do

    if is_healthy "$ip"; then

      ((consecutive_success+=1))

      log "✅ Health success ${consecutive_success}/${SUSTAINED_HEALTH_CHECKS}"

      if (( consecutive_success >= SUSTAINED_HEALTH_CHECKS )); then

        log "✅ Sustained health achieved on $target_name"

        return 0

      fi

    else

      consecutive_success=0

      log "❌ Health failed, resetting sustained counter"

    fi

    sleep "$HEALTH_INTERVAL"

  done

  return 1

}

# ==============================================================================
# PRE-FLIGHT CHECKS
# ==============================================================================

preflight() {

  log "🔍 Running pre-flight checks"

  for server in "${SERVERS[@]}"; do

    local ip="${SERVER_IPS[$server]}"
    local target_name="${HAPROXY_SERVER_NAMES[$server]}"

    retry 3 ssh_cmd "$ip" \
      "docker --version >/dev/null" \
      || fail_exit "Docker missing on $target_name"

    retry 3 validate_haproxy "$ip" \
      || fail_exit "Invalid HAProxy config on $target_name"

    retry 3 ssh_cmd "$ip" \
      "sudo test -S $HAPROXY_SOCKET" \
      || fail_exit "HAProxy socket missing on $target_name"

    retry 3 ssh_cmd "$ip" \
      "test -f $ENV_FILE" \
      || fail_exit "Missing env file on $target_name"

    retry 3 ssh_cmd "$ip" \
      "docker pull -q $FULL_IMAGE >/dev/null" \
      || fail_exit "Cannot pull image on $target_name"

  done

  log "✅ Pre-flight checks passed"

}

# ==============================================================================
# GLOBAL TRAFFIC DRAIN
# ==============================================================================

drain_node() {

  local server=$1

  local target_name="${HAPROXY_SERVER_NAMES[$server]}"

  log "🔻 Draining $target_name globally"

  for haproxy_server in "${SERVERS[@]}"; do

    local haproxy_ip="${SERVER_IPS[$haproxy_server]}"

    retry 3 haproxy_cmd "$haproxy_ip" \
      "set server $BACKEND_NAME/$target_name state drain" \
      || fail_exit "Failed draining $target_name"

  done

  DRAINED_NODES+=("$server")

  log "✅ $target_name drained globally"

}

# ==============================================================================
# ACTIVE CONNECTION MONITORING
# ==============================================================================

get_active_connections() {

  local server=$1

  local target_name="${HAPROXY_SERVER_NAMES[$server]}"

  local total=0

  for haproxy_server in "${SERVERS[@]}"; do

    local haproxy_ip="${SERVER_IPS[$haproxy_server]}"

    local count

    count=$(
      haproxy_cmd "$haproxy_ip" "show stat" \
      | awk -F, \
          -v backend="$BACKEND_NAME" \
          -v name="$target_name" \
          '
            $1 == backend && $2 == name {
              print $5
            }
          ' \
      | head -n1
    )

    total=$(( total + ${count:-0} ))

  done

  echo "$total"

}

wait_for_drain() {

  local server=$1

  local target_name="${HAPROXY_SERVER_NAMES[$server]}"

  log "⏳ Waiting for traffic drain on $target_name"

  local start_time

  start_time=$(date +%s)

  while true; do

    local current_conns

    current_conns=$(get_active_connections "$server")

    log "📊 Active connections: $current_conns"

    if [[ "$current_conns" -eq 0 ]]; then

      log "✅ Traffic drained"

      return 0

    fi

    if (( $(date +%s) - start_time > DRAIN_TIMEOUT )); then

      log "⚠️ Drain timeout reached"

      return 0

    fi

    sleep "$POLL_INTERVAL"

  done

}

# ==============================================================================
# RESTORE NODE
# ==============================================================================

ready_node() {

  local server=$1

  local target_name="${HAPROXY_SERVER_NAMES[$server]}"

  log "🟢 Restoring traffic to $target_name"

  for weight in "${WARMUP_WEIGHTS[@]}"; do

    log "🔥 Warmup weight $weight"

    for haproxy_server in "${SERVERS[@]}"; do

      local haproxy_ip="${SERVER_IPS[$haproxy_server]}"

      retry 3 haproxy_cmd "$haproxy_ip" \
        "set server $BACKEND_NAME/$target_name weight $weight"

      retry 3 haproxy_cmd "$haproxy_ip" \
        "set server $BACKEND_NAME/$target_name state ready"

    done

    sleep "$WARMUP_DELAY"

  done

  remove_drained "$server"

  log "✅ $target_name restored globally"

}

# ==============================================================================
# DEPLOY CONTAINER
# ==============================================================================

deploy_container() {

  local server=$1

  local ip="${SERVER_IPS[$server]}"
  local target_name="${HAPROXY_SERVER_NAMES[$server]}"
  local SERVER_NAME=$server

  log "🚀 Deploying on $target_name"

  local previous_image

  previous_image=$(
    ssh_cmd "$ip" \
      "docker inspect -f '{{.Config.Image}}' $CONTAINER_NAME 2>/dev/null || true"
  )

  log "📦 Previous image: ${previous_image:-none}"

  retry 3 ssh_cmd "$ip" \
    "docker pull -q $FULL_IMAGE" \
    || rollback "$server" "$previous_image"

  ssh_cmd "$ip" \
    "docker stop $CONTAINER_NAME || true"

  ssh_cmd "$ip" \
    "docker rm $CONTAINER_NAME || true"

  local run_cmd="
docker run -d \
  --name $CONTAINER_NAME \
  --restart unless-stopped \
  --cpus=$CPU_LIMIT \
  --memory=$MEMORY_LIMIT \
  --env-file $ENV_FILE \
  -e ENV_NAME=$ENV_NAME \
  -e SERVER_NAME=$SERVER_NAME \
  -e IMAGE_VERSION=$IMAGE_TAG \
  -p ${APP_PORT}:3000 \
  $FULL_IMAGE
"

  retry 3 ssh_cmd "$ip" "$run_cmd" || {

    ssh_cmd "$ip" \
      "docker logs --tail 20 $CONTAINER_NAME" >&2 || true

    rollback "$server" "$previous_image"

  }

  log "🔎 Verifying container startup on $target_name"

  if wait_for_health "$server"; then

    log "✅ Deployment healthy on $target_name"

  else

    ssh_cmd "$ip" \
      "docker logs --tail 20 $CONTAINER_NAME" >&2 || true

    rollback "$server" "$previous_image"

  fi

  log "🧹 Cleaning old local Docker images on $target_name"

  ssh_cmd "$ip" "
    docker images ${GITEA_REGISTRY}/${IMAGE_REPO} \
      --format '{{.ID}}' \
      | uniq \
      | tail -n +3 \
      | xargs -r docker rmi -f >/dev/null 2>&1 || true
  "

  log "✅ Old local image cleanup completed"

}

# ==============================================================================
# ROLLBACK
# ==============================================================================

rollback() {

  local server=$1
  local previous_image=$2

  local ip="${SERVER_IPS[$server]}"
  local target_name="${HAPROXY_SERVER_NAMES[$server]}"
  local SERVER_NAME=$server

  log "⚠️ Rolling back $target_name"

  [[ -z "$previous_image" ]] && fail_exit "No rollback image available"

  ssh_cmd "$ip" \
    "docker stop $CONTAINER_NAME || true"

  ssh_cmd "$ip" \
    "docker rm $CONTAINER_NAME || true"

  local rollback_cmd="
docker run -d \
  --name $CONTAINER_NAME \
  --restart unless-stopped \
  --cpus=$CPU_LIMIT \
  --memory=$MEMORY_LIMIT \
  --env-file $ENV_FILE \
  -e ENV_NAME=$ENV_NAME \
  -e SERVER_NAME=$SERVER_NAME \
  -e IMAGE_VERSION=rollback \
  -p ${APP_PORT}:3000 \
  $previous_image
"

  retry 3 ssh_cmd "$ip" "$rollback_cmd" \
    || fail_exit "Rollback failed"

  wait_for_health "$server" \
    || fail_exit "Rollback unhealthy"

  ready_node "$server"

  ROLLBACK_HANDLED=true

  exit 1

}

# ==============================================================================
# HELPERS
# ==============================================================================

remove_drained() {

  local target_server=$1

  local updated=()

  for server in "${DRAINED_NODES[@]}"; do

    [[ "$server" != "$target_server" ]] && updated+=("$server")

  done

  DRAINED_NODES=("${updated[@]}")

}

restore_all() {

  [[ "$CLEANUP_DONE" == true ]] && return

  CLEANUP_DONE=true

  for server in "${DRAINED_NODES[@]}"; do

    local target_name="${HAPROXY_SERVER_NAMES[$server]}"

    for haproxy_server in "${SERVERS[@]}"; do

      local haproxy_ip="${SERVER_IPS[$haproxy_server]}"

      retry 3 haproxy_cmd "$haproxy_ip" \
        "set server $BACKEND_NAME/$target_name state ready"

    done

  done

}

cleanup_handler() {

  local exit_code=$?

  if [[ "$exit_code" -ne 0 &&
        "$ROLLBACK_HANDLED" != true &&
        ${#DRAINED_NODES[@]} -gt 0 ]]; then

    restore_all

  fi

  END_TIME=$(date +%s)

  DURATION=$((END_TIME - START_TIME))

  log "⏱️ Total deployment time: ${DURATION}s"

  exit "$exit_code"

}

trap cleanup_handler EXIT INT TERM

# ==============================================================================
# PROCESS NODE
# ==============================================================================

process_node() {

  local server=$1

  local ip="${SERVER_IPS[$server]}"
  local target_name="${HAPROXY_SERVER_NAMES[$server]}"

  log "================================================"
  log "🚀 PROCESSING $target_name ($ip)"
  log "================================================"

  if is_already_deployed "$server"; then

    log "⏭️ $target_name already running $FULL_IMAGE"

    return 0

  fi

  drain_node "$server"

  wait_for_drain "$server"

  deploy_container "$server"

  ready_node "$server"

  log "✅ Deployment complete on $target_name"

  echo ""

}

# ==============================================================================
# MAIN
# ==============================================================================

main() {

  log "🌐 Starting distributed rolling deployment"
  log "🌍 Environment: $ENV_NAME"
  log "🏷️ Image: $FULL_IMAGE"

  acquire_lock

  preflight

  for server in "${SERVERS[@]}"; do

    process_node "$server"

  done

  log "================================================"
  log "✅ Deployment Summary"
  log "🌍 Environment: $ENV_NAME"
  log "🏷️ Version: $IMAGE_TAG"
  log "🖥️ Servers Updated: ${#SERVERS[@]}"
  log "================================================"

  log "🎉 Rolling deployment completed successfully"

}

main