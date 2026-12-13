"""Expose selected authenticated Codex tools over stdio MCP, without a model turn."""

import json
import subprocess
import sys
from itertools import count

# Never forward arbitrary calls to codex_apps. Only these reads are shared.
READS = {
    "gmail": (
        "get_profile list_labels list_drafts search_email_ids search_emails read_email "
        "read_email_thread batch_read_email batch_read_email_threads read_attachment"
    ),
    "slack": (
        "slack_get_reactions slack_list_channel_members slack_list_user_channels "
        "slack_read_canvas slack_read_channel slack_read_file slack_read_list slack_read_thread "
        "slack_read_user_profile slack_search_channels slack_search_emojis slack_search_public "
        "slack_search_public_and_private slack_search_users"
    ),
}


def send(stream, **message):
    print(json.dumps({"jsonrpc": "2.0", **message}), file=stream, flush=True)


def serve(proc, servers):
    ids = count(1)

    def rpc(method, **params):
        seq = next(ids)
        send(proc.stdin, id=seq, method=method, params=params)
        for line in proc.stdout:
            reply = json.loads(line)
            if "method" in reply:
                if "id" in reply:
                    send(
                        proc.stdin,
                        id=reply["id"],
                        error={"code": -32601, "message": "Noninteractive"},
                    )
                continue
            if reply.get("id") == seq:
                if "error" in reply:
                    raise RuntimeError(reply["error"]["message"])
                return reply["result"]
        raise EOFError("Codex app server exited")

    rpc(
        "initialize",
        clientInfo={"name": "codex_mcp", "version": "1"},
        capabilities={"experimentalApi": True},
    )
    send(proc.stdin, method="initialized")
    thread = rpc(
        "thread/start", ephemeral=True, sandbox="read-only", approvalPolicy="never"
    )["thread"]["id"]

    def catalog():
        tools = {}
        for server, allowed in servers.items():
            status = rpc("mcpServerStatus/list", threadId=thread, serverName=server)
            for entry in status["data"]:
                for name, schema in entry["tools"].items():
                    if allowed is not None and name not in allowed:
                        continue
                    public = (
                        name.replace(".", "_")
                        if server == "codex_apps"
                        else f"{server}_{name}"
                    )
                    tools[public] = (server, name, {**schema, "name": public})
        return tools

    # MCP clients may have cached tools/list from a previous process.
    tools = {}
    for request in map(json.loads, sys.stdin):
        if "id" not in request:
            continue
        method, params = request["method"], request.get("params", {})
        try:
            if method == "initialize":
                result = {
                    "protocolVersion": "2025-06-18",
                    "capabilities": {"tools": {}},
                    "serverInfo": {"name": "codex-mcp", "version": "1"},
                }
            elif method == "ping":
                result = {}
            elif method == "tools/list":
                tools = catalog()
                result = {"tools": [schema for _, _, schema in tools.values()]}
            elif method == "tools/call":
                if not tools:
                    tools = catalog()
                if params.get("name") not in tools:
                    raise ValueError("Unknown tool")
                server, name, _ = tools[params["name"]]
                result = rpc(
                    "mcpServer/tool/call",
                    threadId=thread,
                    server=server,
                    tool=name,
                    arguments=params.get("arguments", {}),
                )
                # Codex serializes absent optional fields as null. MCP requires omission.
                result = {k: v for k, v in result.items() if v is not None}
            else:
                raise ValueError("Unknown method or tool")
            send(sys.stdout, id=request["id"], result=result)
        except (ValueError, RuntimeError) as exc:
            send(
                sys.stdout,
                id=request["id"],
                error={"code": -32603, "message": str(exc)},
            )


if __name__ == "__main__":
    servers = json.loads(sys.argv[1])
    apps = [
        f"{app}.{tool}"
        for app, reads in READS.items()
        if app in servers
        for tool in reads.split()
    ]
    for app in READS:
        servers.pop(app, None)
    if apps:
        servers["codex_apps"] = apps
    # Local servers already run in the caller. Do not start them again in Codex.
    cmd = ["codex", "app-server"]
    for name in sys.argv[2:]:
        cmd.extend(["-c", f"mcp_servers.{name}.enabled=false"])
    with subprocess.Popen(
        cmd, stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True
    ) as proc:
        try:
            serve(proc, servers)
        finally:
            proc.terminate()
