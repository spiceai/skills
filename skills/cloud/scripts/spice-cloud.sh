#!/bin/bash
set -e

# Spice.ai Cloud Management API helper script
# Usage: bash scripts/spice-cloud.sh <command> [args...]
# Calls the canonical /v1/projects routes (apps were renamed to projects; the
# legacy /v1/apps routes and the *-app command names below still work).

BASE_URL="https://api.spice.ai"
USER_AGENT="spice-skills/2.4.5 (cloud; +https://github.com/spiceai/skills)"

# Authenticated calls go through `spice cloud api` (Spice CLI v2.5.0+), which signs each
# request with the CLI's own sign-in (`spice cloud login`) and acts on its active org
# (`--org` via SPICE_CLOUD_ORG, or `spice cloud org use`). This script never reads,
# holds, or passes a token.
SPICE_BIN="$(command -v spice 2>/dev/null || true)"
if [ -z "$SPICE_BIN" ] && [ -x "$HOME/.spice/bin/spice" ]; then
  SPICE_BIN="$HOME/.spice/bin/spice"
fi

require_cli() {
  if [ -z "$SPICE_BIN" ]; then
    echo "Error: the Spice CLI is not installed or not on PATH (https://spiceai.org/docs/installation)" >&2
    exit 1
  fi
  if ! "$SPICE_BIN" cloud api --help >/dev/null 2>&1; then
    echo "Error: this Spice CLI has no \`spice cloud api\`; it needs Spice CLI v2.5.0 or later (check \`spice version\`)" >&2
    exit 1
  fi
}

# Build a JSON object from key/value pairs, skipping empty values. Values are passed as
# arguments only for non-secret fields; secrets are read from standard input instead.
json_object() {
  python3 -c 'import json, sys
args = sys.argv[1:]
print(json.dumps({k: v for k, v in zip(args[::2], args[1::2]) if v}))' "$@"
}

api_get() {
  "$SPICE_BIN" cloud api "$1"
}

api_send() {
  # api_send METHOD PATH: the JSON body comes from standard input.
  "$SPICE_BIN" cloud api -X "$1" "$2" --input -
}

api_delete() {
  "$SPICE_BIN" cloud api -X DELETE "$1"
}

usage() {
  echo "Usage: spice-cloud.sh <command> [args...]" >&2
  echo "" >&2
  echo "Commands (aliases in parentheses):" >&2
  echo "  health                                  Check API health (no sign-in needed)" >&2
  echo "  list-regions                            List available regions" >&2
  echo "  list-projects                           List projects (list-apps)" >&2
  echo "  get-project <projectId>                 Get project details (get-app)" >&2
  echo "  create-project <name> <region> [desc]   Create a project, region us-east-1|us-west-2 (create-app)" >&2
  echo "  update-project <projectId> <json>       Update project with JSON body (update-app)" >&2
  echo "  delete-project <projectId>              Delete a project (delete-app)" >&2
  echo "  fork-project <projectId> [name] [region] Fork a project; the fork is not deployed" >&2
  echo "  list-forks <projectId>                  List the forks of a project" >&2
  echo "  list-deployments <projectId> [status]   List deployments" >&2
  echo "  deploy <projectId> [branch] [message]   Create a deployment" >&2
  echo "  list-secrets <projectId>                List secrets (values masked)" >&2
  echo "  add-secret <projectId> <name>           Create or update a secret; the value is read from stdin" >&2
  echo "  delete-secret <projectId> <name>        Delete a secret" >&2
  echo "  get-api-keys <projectId>                Get API keys" >&2
  echo "  rotate-key <projectId> [key_number]     Regenerate API key (1|2|0)" >&2
  echo "  list-members                            List org members" >&2
  echo "  add-member <username>                   Add org member" >&2
  echo "  remove-member <memberId>                Remove org member" >&2
  echo "  list-images [channel]                   List runtime image tags (stable|enterprise)" >&2
  echo "" >&2
  echo "Every command but health runs through \`spice cloud api\` (Spice CLI v2.5.0+) with the" >&2
  echo "CLI's sign-in: run \`spice cloud login\` first. Set SPICE_CLOUD_ORG to act on another org." >&2
  exit 1
}

case "${1:-}" in
  ""|health|-h|--help|help) ;;
  *) require_cli ;;
esac

case "${1:-}" in
  health)
    curl -sf -A "$USER_AGENT" "$BASE_URL/v1/health"
    ;;
  list-regions)
    api_get "/v1/regions"
    ;;
  list-projects|list-apps)
    api_get "/v1/projects"
    ;;
  get-project|get-app)
    [ -z "${2:-}" ] && { echo "Error: projectId required" >&2; exit 1; }
    api_get "/v1/projects/$2"
    ;;
  create-project|create-app)
    [ -z "${2:-}" ] || [ -z "${3:-}" ] && { echo "Error: name and region required" >&2; exit 1; }
    echo "Creating project '$2' in region '$3'..." >&2
    json_object name "$2" region "$3" description "${4:-}" | api_send POST "/v1/projects"
    ;;
  update-project|update-app)
    [ -z "${2:-}" ] || [ -z "${3:-}" ] && { echo "Error: projectId and JSON body required" >&2; exit 1; }
    echo "Updating project $2..." >&2
    printf '%s' "$3" | api_send PUT "/v1/projects/$2"
    ;;
  delete-project|delete-app)
    [ -z "${2:-}" ] && { echo "Error: projectId required" >&2; exit 1; }
    echo "Deleting project $2..." >&2
    api_delete "/v1/projects/$2"
    echo "Project $2 deleted" >&2
    ;;
  fork-project)
    [ -z "${2:-}" ] && { echo "Error: projectId required" >&2; exit 1; }
    echo "Forking project $2..." >&2
    json_object name "${3:-}" region "${4:-}" | api_send POST "/v1/projects/$2/forks"
    ;;
  list-forks)
    [ -z "${2:-}" ] && { echo "Error: projectId required" >&2; exit 1; }
    api_get "/v1/projects/$2/forks"
    ;;
  list-deployments)
    [ -z "${2:-}" ] && { echo "Error: projectId required" >&2; exit 1; }
    STATUS_FILTER=""
    [ -n "${3:-}" ] && STATUS_FILTER="?status=$3"
    api_get "/v1/projects/$2/deployments$STATUS_FILTER"
    ;;
  deploy)
    [ -z "${2:-}" ] && { echo "Error: projectId required" >&2; exit 1; }
    echo "Deploying project $2..." >&2
    json_object branch "${3:-}" commit_message "${4:-}" | api_send POST "/v1/projects/$2/deployments"
    ;;
  list-secrets)
    [ -z "${2:-}" ] && { echo "Error: projectId required" >&2; exit 1; }
    api_get "/v1/projects/$2/secrets"
    ;;
  add-secret)
    [ -z "${2:-}" ] || [ -z "${3:-}" ] && { echo "Error: projectId and secret name required" >&2; exit 1; }
    [ -n "${4:-}" ] && { echo "Error: pass the value on standard input, not as an argument" >&2; exit 1; }
    [ -t 0 ] && echo "Type the value for '$3', then press Ctrl-D:" >&2
    echo "Setting secret '$3' for project $2..." >&2
    # The value goes stdin -> JSON -> stdin: never an argument, a file, or the environment.
    python3 -c 'import json, sys
value = sys.stdin.read()
value = value[:-2] if value.endswith("\r\n") else value[:-1] if value.endswith("\n") else value
if not value:
    sys.exit("Error: the secret value on standard input is empty")
print(json.dumps({"name": sys.argv[1], "value": value}))' "$3" | api_send POST "/v1/projects/$2/secrets"
    ;;
  delete-secret)
    [ -z "${2:-}" ] || [ -z "${3:-}" ] && { echo "Error: projectId and secret name required" >&2; exit 1; }
    echo "Deleting secret '$3' from project $2..." >&2
    api_delete "/v1/projects/$2/secrets/$3"
    echo "Secret '$3' deleted" >&2
    ;;
  get-api-keys)
    [ -z "${2:-}" ] && { echo "Error: projectId required" >&2; exit 1; }
    api_get "/v1/projects/$2/api-keys"
    ;;
  rotate-key)
    [ -z "${2:-}" ] && { echo "Error: projectId required" >&2; exit 1; }
    KEY_NUM="${3:-1}"
    case "$KEY_NUM" in 0|1|2) ;; *) echo "Error: key_number must be 0, 1, or 2" >&2; exit 1 ;; esac
    echo "Regenerating API key $KEY_NUM for project $2..." >&2
    printf '{"key_number":%s}' "$KEY_NUM" | api_send POST "/v1/projects/$2/api-keys"
    ;;
  list-members)
    api_get "/v1/members"
    ;;
  add-member)
    [ -z "${2:-}" ] && { echo "Error: username required" >&2; exit 1; }
    echo "Adding member '$2'..." >&2
    python3 -c 'import json, sys; print(json.dumps({"username": sys.argv[1], "roles": ["member"]}))' "$2" \
      | api_send POST "/v1/members"
    ;;
  remove-member)
    [ -z "${2:-}" ] && { echo "Error: memberId required" >&2; exit 1; }
    echo "Removing member $2..." >&2
    api_delete "/v1/members/$2"
    echo "Member $2 removed" >&2
    ;;
  list-images)
    CHANNEL="${2:-stable}"
    api_get "/v1/container-images?channel=$CHANNEL"
    ;;
  *)
    usage
    ;;
esac
