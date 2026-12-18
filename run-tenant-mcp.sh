#!/usr/bin/env bash
# Run on a trusted backend with a column_scope policy and a verified tenant.
set -euo pipefail
: "${KAIZEN_API_KEY:?Set the owner key}"
: "${KAIZEN_SOURCE_ID:?Set the PostgreSQL source ID}"
: "${KAIZEN_TENANT_VALUE:?Set the organization from the authenticated session}"
export KAIZEN_API_BASE_URL="${KAIZEN_API_BASE_URL:-https://api.kaizenaisystems.com}"

# The source ID becomes part of the request URL, so accept only a UUID.
uuid='^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$'
if [[ ! "$KAIZEN_SOURCE_ID" =~ $uuid ]]; then
  echo "KAIZEN_SOURCE_ID must be a source UUID." >&2
  exit 1
fi
# The owner key travels in a header. Plain HTTP is for local mock servers only.
python3 - <<'PY'
import os
from urllib.parse import urlparse

url = urlparse(os.environ["KAIZEN_API_BASE_URL"])
local_http = (
    os.getenv("KAIZEN_ALLOW_INSECURE_HTTP") == "true"
    and url.scheme == "http"
    and url.hostname in ("127.0.0.1", "localhost", "::1")
)
if not url.hostname or (url.scheme != "https" and not local_http):
    raise SystemExit("KAIZEN_API_BASE_URL must start with https:// unless loopback HTTP is enabled.")
PY

# Command lines are visible to other local users (ps). Python writes curl's
# options to a pipe that curl reads with -K -, so neither the owner key nor the
# tenant value appears in any command line.
curl_config() {
  python3 - <<'PY'
import json
import os
import sys


def quoted(text):
    # A curl config string: escape backslashes and double quotes.
    if any(ord(char) < 32 or ord(char) == 127 for char in text):
        sys.exit("Remove control characters from the owner key and base URL.")
    return '"' + text.replace("\\", "\\\\").replace('"', '\\"') + '"'


base = os.environ["KAIZEN_API_BASE_URL"].rstrip("/")
body = {"tenantValue": os.environ["KAIZEN_TENANT_VALUE"], "ttlSeconds": 300}
print("url =", quoted(f"{base}/v1/akuma/sources/{os.environ['KAIZEN_SOURCE_ID']}/tenant-tokens"))
print("header =", quoted("Authorization: Bearer " + os.environ["KAIZEN_API_KEY"]))
print("header =", quoted("Content-Type: application/json"))
print("data =", quoted(json.dumps(body)))  # json.dumps escapes the tenant value
PY
}
response=$(curl_config | curl -q -fsS --globoff --max-time 30 -K -) || {
  echo "Mint failed. Check the owner key, source and tenant policy (403/404)." >&2
  exit 1
}

# Never start in owner mode. Continue only with a well-formed tenant token
# (kzt_v1.<payload>.<signature>) that was minted for this source.
token=$(printf '%s' "$response" | python3 -c 'import json, os, re, sys
reply = json.load(sys.stdin)
token = reply.get("token") if isinstance(reply, dict) else None
if not isinstance(token, str) or not re.fullmatch(r"kzt_v1\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+", token):
    sys.exit("Expected a tenant token.")
source = reply.get("sourceId")
if not isinstance(source, str) or source != os.environ["KAIZEN_SOURCE_ID"]:
    sys.exit("Expected a tenant token for this source.")
print(token)')

# Preserve stdin and stdout for the MCP client's JSON-RPC messages.
unset KAIZEN_TENANT_VALUE KAIZEN_SOURCE_ID
export KAIZEN_API_KEY="$token"
exec mcp-server
