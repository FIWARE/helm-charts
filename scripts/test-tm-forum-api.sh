#!/usr/bin/env bash
#
# Render tests for the storage backends of charts/tm-forum-api.
#
# Renders every values fixture under charts/tm-forum-api/ci/ and checks the env of the
# rendered Deployments against the EXPECTATIONS table, then checks that the invalid value sets
# in FAILURES make `helm template` fail with the expected message. Valid renders are also fed
# to kubeconform when it is on PATH or in ./bin (where .github/build/install-kubeconform.sh puts it).
#
# Usage: bash scripts/test-tm-forum-api.sh
# Exits with the number of failed checks (0 == success).
#
set -o errexit
set -o nounset
set -o pipefail

readonly SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
readonly REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
readonly CHART_DIR="${REPO_ROOT}/charts/tm-forum-api"
readonly FIXTURE_DIR="${CHART_DIR}/ci"
readonly FIXTURE_SUFFIX="-values.yaml"

readonly RELEASE_NAME="test-release"
readonly NAMESPACE="test-ns"
readonly DEPLOYMENT_PREFIX="${RELEASE_NAME}-tm-forum-api-"
# Selects every Deployment of a render.
readonly ALL_DEPLOYMENTS="*"

# Each row: fixture (without -values.yaml) | Deployment name without DEPLOYMENT_PREFIX, or
# ALL_DEPLOYMENTS | check | argument.
#   env   NAME=VALUE  every selected Deployment has env NAME exactly once, with VALUE as rendered;
#                     a Secret reference reads `secretKeyRef:<secret>/<key>`.
#   noenv NAME        no selected Deployment has env NAME.
readonly EXPECTATIONS=(
    'storage-postgresql|*|env|MICRONAUT_ENVIRONMENTS=in-memory,postgresql'
    'storage-postgresql|*|env|POSTGRES_HOST="postgres.db.svc.cluster.local"'
    'storage-postgresql|*|env|POSTGRES_PORT="5432"'
    'storage-postgresql|*|env|POSTGRES_DB="tmforum"'
    'storage-postgresql|*|env|POSTGRES_PASSWORD=secretKeyRef:tmforum-postgres/password'
    'storage-postgresql|*|env|POSTGRES_USER=secretKeyRef:tmforum-postgres/username'
    'storage-postgresql|*|env|POSTGRES_POOL_INITIAL_SIZE="5"'
    'storage-postgresql|*|env|POSTGRES_POOL_MAX_SIZE="20"'
    'storage-postgresql|*|env|POSTGRES_POOL_MAX_ACQUIRE_TIME="PT10S"'
    'storage-postgresql|*|env|POSTGRES_POOL_MAX_CREATE_CONNECTION_TIME="PT5S"'
    'storage-postgresql|*|env|POSTGRES_STATEMENT_TIMEOUT="1000000"'
    'storage-postgresql|*|env|TMFORUM_OUTBOX_LEASE="20m"'
    'storage-postgresql|*|noenv|MICRONAUT_HTTP_SERVICES_READ_TIMEOUT'
    'storage-postgresql|*|noenv|MICRONAUT_HTTP_SERVICES_NGSI_PATH'
    'storage-postgresql|*|noenv|MICRONAUT_HTTP_SERVICES_NGSI_URL'
    'storage-postgresql|*|noenv|MICRONAUT_HTTP_SERVICES_NGSIHEALTH_URL'
    'storage-postgresql|*|noenv|MICRONAUT_HTTP_SERVICES_NGSIHEALTH_PATH'
    'storage-postgresql|*|noenv|ENDPOINTS_HEALTH_BROKER_ENABLED'
    'storage-postgresql|*|noenv|ENDPOINTS_HEALTH_BROKER_ALLOWED_RESPONSE_CODES'

    'storage-default|all-in-one|env|MICRONAUT_ENVIRONMENTS=in-memory,scorpio'
    'storage-default|all-in-one|env|MICRONAUT_HTTP_SERVICES_NGSI_URL="http://context-broker:1026"'
    'storage-default|all-in-one|noenv|POSTGRES_HOST'

    'storage-none|*|env|MICRONAUT_ENVIRONMENTS=in-memory'
    'storage-none|*|env|MICRONAUT_HTTP_SERVICES_NGSI_URL="http://context-broker:1026"'
    'storage-none|*|noenv|POSTGRES_HOST'

    'storage-orion-ld|*|env|MICRONAUT_ENVIRONMENTS=in-memory,orion-ld'
    'storage-orion-ld|*|env|MICRONAUT_HTTP_SERVICES_NGSI_URL="http://context-broker:1026"'
    'storage-orion-ld|*|env|MICRONAUT_HTTP_SERVICES_NGSIHEALTH_URL="http://context-broker:1026"'
    "storage-orion-ld|*|env|ENDPOINTS_HEALTH_BROKER_ENABLED='true'"
    'storage-orion-ld|*|noenv|POSTGRES_HOST'
    'storage-orion-ld|*|noenv|POSTGRES_PASSWORD'

    'storage-scorpio|*|env|MICRONAUT_ENVIRONMENTS=redis,scorpio,foo'
    'storage-scorpio|*|env|MICRONAUT_HTTP_SERVICES_NGSI_URL="http://context-broker:1026"'
    'storage-scorpio|*|noenv|POSTGRES_HOST'

    'storage-per-api-override|party-catalog|env|MICRONAUT_ENVIRONMENTS=in-memory,orion-ld'
    'storage-per-api-override|party-catalog|env|MICRONAUT_HTTP_SERVICES_NGSI_URL="http://context-broker:1026"'
    'storage-per-api-override|party-catalog|noenv|POSTGRES_HOST'
    'storage-per-api-override|customer-bill-management|env|MICRONAUT_ENVIRONMENTS=in-memory,postgresql'
    'storage-per-api-override|customer-bill-management|env|POSTGRES_DB="billing"'
    'storage-per-api-override|customer-bill-management|env|POSTGRES_HOST="postgres.db.svc.cluster.local"'
    'storage-per-api-override|customer-bill-management|env|POSTGRES_USER="tmforum"'
    'storage-per-api-override|customer-bill-management|noenv|MICRONAUT_HTTP_SERVICES_NGSI_URL'
    'storage-per-api-override|customer-management|env|POSTGRES_DB="tmforum"'
    'storage-per-api-override|customer-management|env|POSTGRES_HOST="postgres.db.svc.cluster.local"'
    'storage-per-api-override|customer-management|env|POSTGRES_PASSWORD=secretKeyRef:tmforum-postgres/password'

    'storage-all-in-one-postgresql|all-in-one|env|MICRONAUT_ENVIRONMENTS=in-memory,postgresql'
    'storage-all-in-one-postgresql|all-in-one|env|POSTGRES_HOST="postgres.db.svc.cluster.local"'
    'storage-all-in-one-postgresql|all-in-one|env|POSTGRES_DB="tmforum"'
    'storage-all-in-one-postgresql|all-in-one|env|POSTGRES_PASSWORD=secretKeyRef:tmforum-postgres/password'
    'storage-all-in-one-postgresql|all-in-one|noenv|MICRONAUT_HTTP_SERVICES_NGSI_URL'
    'storage-all-in-one-postgresql|all-in-one|noenv|TMFORUM_OUTBOX_LEASE'
)

# Each row: --set argument | substring of the expected error message.
readonly FAILURES=(
    'defaultConfig.storageBackend=postgresql,defaultConfig.environments={scorpio}|storageBackend "postgresql" conflicts with "scorpio" in defaultConfig.environments'
    'defaultConfig.storageBackend=foo|storageBackend "foo" is not one of: postgresql, orion-ld, scorpio'
    'allInOne.enabled=true,defaultConfig.storageBackend=foo|storageBackend "foo" is not one of: postgresql, orion-ld, scorpio'
    'defaultConfig.storageBackend=postgresql,defaultConfig.postgresql.userKey=username|postgresql.userKey requires postgresql.existingSecret'
    'allInOne.enabled=true,defaultConfig.storageBackend=postgresql,defaultConfig.postgresql.userKey=username|postgresql.userKey requires postgresql.existingSecret'
)

readonly GREEN="\033[1;32m"
readonly BLUE="\033[1;34m"
readonly RED="\033[1;31m"
readonly WHITE="\033[1;37m"
readonly RESET="\033[0m"

log_info() { echo -e "${BLUE}[tm-forum-api-tests]${RESET} ${WHITE}$*${RESET}"; }
log_pass() { echo -e "${BLUE}[tm-forum-api-tests]${RESET} ${GREEN}✔ PASS $*${RESET}"; }
log_fail() { echo -e "${BLUE}[tm-forum-api-tests]${RESET} ${RED}✖ FAIL $*${RESET}"; }

HELM_CMD="$(command -v helm || true)"
if [[ -z "${HELM_CMD}" ]]; then
    log_fail "helm is not on PATH"
    exit 2
fi
KC_CMD="$(command -v kubeconform || true)"
if [[ -z "${KC_CMD}" && -x "${REPO_ROOT}/bin/kubeconform" ]]; then
    KC_CMD="${REPO_ROOT}/bin/kubeconform"
fi

WORK_DIR="$(mktemp -d)"
trap 'rm -rf "${WORK_DIR}"' EXIT

failures=0
fail() { log_fail "$*"; failures=$((failures + 1)); }

# Prints the Deployments of a rendered manifest, all of them or only the one named $2, each
# preceded by a `---` line.
select_deployments() {
    awk -v wanted="$2" -v all="${ALL_DEPLOYMENTS}" '
        function flush() { if (is_deployment && (wanted == all || name == wanted)) printf "---\n%s", doc }
        /^---/ { flush(); doc = ""; is_deployment = 0; name = ""; next }
        /^kind: Deployment$/ { is_deployment = 1 }
        /^  name: / && name == "" { name = $2 }
        { doc = doc $0 "\n" }
        END { flush() }
    ' "$1"
}

# Flattens every env entry of the input into NAME=VALUE lines, VALUE as rendered. Entries read
# from a Secret become NAME=secretKeyRef:<secret>/<key>. `---` document separators pass through.
flatten_env() {
    awk '
        /^---$/ { print; pending = ""; from = 0; next }
        /^[[:space:]]*- name: / { pending = $3; from = 0; next }
        pending != "" && /^[[:space:]]*value: / {
            sub(/^[[:space:]]*value: /, ""); print pending "=" $0; pending = ""; next
        }
        pending != "" && /^[[:space:]]*(valueFrom|secretKeyRef):/ { from = 1; next }
        from && /^[[:space:]]*name: / { secret = $2; gsub(/"/, "", secret); next }
        from && /^[[:space:]]*key: / {
            key = $2; gsub(/"/, "", key); print pending "=secretKeyRef:" secret "/" key
            pending = ""; from = 0; next
        }
        { pending = ""; from = 0 }
    '
}

# Runs one EXPECTATIONS row against the rendered fixture $1.
check_expectation() {
    local rendered="$1" deployment="$2" check="$3" argument="$4"
    local selector="${deployment}"
    [[ "${deployment}" == "${ALL_DEPLOYMENTS}" ]] || selector="${DEPLOYMENT_PREFIX}${deployment}"

    local selected="${WORK_DIR}/selected.yaml"
    select_deployments "${rendered}" "${selector}" > "${selected}"
    grep -q '^kind: Deployment$' "${selected}" || return 1

    local env_name="${argument%%=*}"
    case "${check}" in
        env)
            # Every selected Deployment must carry env NAME exactly once, with exactly VALUE.
            flatten_env < "${selected}" | awk -v prefix="${env_name}=" -v wanted="${argument}" '
                /^---$/ { docs++; next }
                index($0, prefix) == 1 { named[docs]++; if ($0 == wanted) matched[docs]++ }
                END {
                    for (i = 1; i <= docs; i++) if (named[i] != 1 || matched[i] != 1) exit 1
                }
            '
            ;;
        noenv)
            # Not a pipe: grep -q exiting early would SIGPIPE awk and, with pipefail, invert the result.
            ! grep -q -- "^${env_name}=" <<< "$(flatten_env < "${selected}")"
            ;;
        *)
            log_fail "unknown check '${check}'"
            return 1
            ;;
    esac
}

log_info "helm dependency update ${CHART_DIR}"
"${HELM_CMD}" dependency update "${CHART_DIR}" > /dev/null

[[ -n "${KC_CMD}" ]] || log_info "kubeconform not found, skipping schema validation"

shopt -s nullglob
fixtures=("${FIXTURE_DIR}"/*"${FIXTURE_SUFFIX}")
if [[ ${#fixtures[@]} -eq 0 ]]; then
    log_fail "no fixtures under ${FIXTURE_DIR}"
    exit 2
fi

for fixture in "${fixtures[@]}"; do
    fixture_name="$(basename "${fixture}" "${FIXTURE_SUFFIX}")"
    rendered="${WORK_DIR}/${fixture_name}.yaml"
    if ! "${HELM_CMD}" template "${RELEASE_NAME}" "${CHART_DIR}" --namespace "${NAMESPACE}" \
            -f "${fixture}" > "${rendered}"; then
        fail "${fixture_name}: helm template failed"
        continue
    fi
    log_pass "${fixture_name}: renders"

    if [[ -n "${KC_CMD}" ]]; then
        if "${KC_CMD}" -strict -ignore-missing-schemas < "${rendered}"; then
            log_pass "${fixture_name}: kubeconform"
        else
            fail "${fixture_name}: kubeconform"
        fi
    fi
done

for row in "${EXPECTATIONS[@]}"; do
    IFS='|' read -r fixture_name deployment check argument <<< "${row}"
    rendered="${WORK_DIR}/${fixture_name}.yaml"
    label="${fixture_name} [${deployment}] ${check} ${argument}"
    if [[ ! -s "${rendered}" ]]; then
        fail "${label}: no render of ${fixture_name}${FIXTURE_SUFFIX}"
    elif check_expectation "${rendered}" "${deployment}" "${check}" "${argument}"; then
        log_pass "${label}"
    else
        fail "${label}"
    fi
done

for row in "${FAILURES[@]}"; do
    IFS='|' read -r set_argument expected_message <<< "${row}"
    label="--set ${set_argument} fails with '${expected_message}'"
    if output="$("${HELM_CMD}" template "${RELEASE_NAME}" "${CHART_DIR}" --namespace "${NAMESPACE}" \
            --set "${set_argument}" 2>&1)"; then
        fail "${label}: helm template succeeded"
    elif grep -qF -- "${expected_message}" <<< "${output}"; then
        log_pass "${label}"
    else
        fail "${label}: got ${output}"
    fi
done

if [[ ${failures} -ne 0 ]]; then
    log_fail "${failures} check(s) failed"
else
    log_info "all checks passed"
fi
exit "${failures}"
