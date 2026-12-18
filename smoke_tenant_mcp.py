"""Check local tenant restrictions over stdio. No account or network needed."""

import json
import os
import subprocess

# The demo prefix selects tenant mode. It cannot authorize an API query.
messages = [
    {
        "id": 1,
        "method": "initialize",
        "params": {
            "protocolVersion": "2025-06-18",
            "capabilities": {},
            "clientInfo": {"name": "tenant-smoke", "version": "1"},
        },
    },
    {"method": "notifications/initialized"},
    {"id": 2, "method": "tools/list", "params": {}},
    {
        "id": 3,
        "method": "tools/call",
        "params": {"name": "enzan.summary", "arguments": {"window": "7d"}},
    },
]

# Send one JSON object per line. Closing stdin lets the server exit.
wire = "".join(json.dumps({"jsonrpc": "2.0", **msg}) + "\n" for msg in messages)
server = subprocess.run(
    ["mcp-server"],
    env={**os.environ, "KAIZEN_API_KEY": "kzt_v1.demo", "KAIZEN_API_BASE_URL": "http://127.0.0.1:1"},
    input=wire,
    stdout=subprocess.PIPE,
    text=True,
    timeout=10,
    check=True,
)
init, listing, blocked = map(json.loads, server.stdout.splitlines())
if [init["id"], listing["id"], blocked["id"]] != [1, 2, 3]:
    raise SystemExit("Unexpected response IDs.")
if init["result"]["protocolVersion"] != "2025-06-18":
    raise SystemExit("Unexpected protocol version.")

tools = listing["result"]["tools"]
if [tool["name"] for tool in tools] != ["akuma.query_interactive"]:
    raise SystemExit("Unexpected tenant tool list.")
properties = tools[0]["inputSchema"]["properties"]
if properties["dialect"]["enum"] != ["postgres"]:
    raise SystemExit("Expected PostgreSQL only.")
if blocked.get("error", {}).get("code") != -32602:
    raise SystemExit("Expected enzan.summary to be refused with -32602.")
print("PASS: only akuma.query_interactive (postgres), enzan.summary refused (-32602)")
