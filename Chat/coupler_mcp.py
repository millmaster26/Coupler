#!/usr/bin/env python3
"""Lets an AI chat read the plots Coupler has shared. Read-only, and it opens no network connection.

Coupler writes to the Chat folder only while "Share Plots with AI Chats" is on.
It speaks MCP over standard input and output, and needs only Python 3.
"""
import base64, json, os, sys
from pathlib import Path

ROOT = Path(os.environ.get("COUPLER_CHAT", Path.home() / "Library/Application Support/T3ForPlasmaCodes/Chat"))

NAME = {"simulation": {"type": "string", "description": "Title or id from list_simulations"}}
TOOLS = [
    {"name": "list_simulations", "description": "List the Coupler simulations that are shared, with their folder and plots.",
     "inputSchema": {"type": "object", "properties": {}}},
    {"name": "get_plot", "description": "Get one plot as a picture, with its legend, what its colors mean, and the numbers of each line.",
     "inputSchema": {"type": "object", "properties": {**NAME, "plot": {"type": "string", "description": "Name of the plot"}}, "required": ["simulation", "plot"]}},
    {"name": "get_input_deck", "description": "Get the input deck of a simulation.",
     "inputSchema": {"type": "object", "properties": NAME, "required": ["simulation"]}},
]
for t in TOOLS:
    t["annotations"] = {"readOnlyHint": True, "openWorldHint": False}


class Problem(Exception):
    pass


def runs():
    out = []
    for f in sorted(ROOT.glob("*/info.json")):
        try:
            out.append((f.parent, json.loads(f.read_text())))
        except (OSError, ValueError):
            pass  # Coupler may be writing it right now.
    return out


def find(name):
    hits = [r for r in runs() if r[1]["id"] == name] or [r for r in runs() if r[1]["title"].lower() == str(name).lower()]
    if not hits:
        raise Problem(f"No shared simulation is called {name}. Use list_simulations.")
    if len(hits) > 1:
        raise Problem("Several have that title. Use one of these ids: " + ", ".join(r[1]["id"] for r in hits))
    return hits[0]


def text(v):
    return {"type": "text", "text": v if isinstance(v, str) else json.dumps(v)}


def call(name, args):
    if name == "list_simulations":
        all_ = [{**{k: i.get(k) for k in ("id", "title", "folder", "code", "endTime", "finished")}, "plots": [p["name"] for p in i["plots"]]} for _, i in runs()]
        return [text(all_ or "Nothing is shared. In Coupler, turn on Simulation > Share Plots with AI Chats, then open or run a simulation.")]
    folder, info = find(args.get("simulation", ""))
    if name == "get_input_deck":
        return [text(info["deck"])]
    if name == "get_plot":
        p = next((p for p in info["plots"] if p["name"].lower() == str(args.get("plot", "")).lower()), None)
        if not p:
            raise Problem("It has these plots: " + ", ".join(p["name"] for p in info["plots"]))
        out = [text({k: v for k, v in p.items() if k != "file"})]
        png = folder / Path(p["file"]).name
        if png.is_file():
            out.append({"type": "image", "data": base64.b64encode(png.read_bytes()).decode(), "mimeType": "image/png"})
        return out
    raise Problem(f"There is no tool called {name}.")


def answer(m):
    method, p = m.get("method"), m.get("params") or {}
    if method == "initialize":
        return {"protocolVersion": p.get("protocolVersion", "2025-06-18"), "capabilities": {"tools": {}}, "serverInfo": {"name": "coupler", "version": "0.1"}}
    if method == "ping":
        return {}
    if method == "tools/list":
        return {"tools": TOOLS}
    if method == "tools/call":
        try:
            return {"content": call(p.get("name"), p.get("arguments") or {})}
        except Problem as e:
            return {"content": [text(str(e))], "isError": True}
    return None


def main():
    for line in sys.stdin:
        try:
            m = json.loads(line)
        except ValueError:
            continue
        if not isinstance(m, dict) or "id" not in m or "method" not in m:
            continue
        r = answer(m)
        body = {"result": r} if r is not None else {"error": {"code": -32601, "message": "Unknown method"}}
        print(json.dumps({"jsonrpc": "2.0", "id": m["id"], **body}), flush=True)


if __name__ == "__main__":
    main()
