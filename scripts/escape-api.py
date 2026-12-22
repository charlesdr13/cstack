#!/usr/bin/env python3
"""escape-api.py DIR - a stand-in for the Anthropic API, for escape-test.sh only.

It answers claude with the blocks of DIR/script.json, one per request, so claude makes exactly those tool
calls and no model decides anything. It writes its port to DIR/port and every request to DIR/requests.
"""
import http.server
import json
import os
import sys

DIR = sys.argv[1]
with open(os.path.join(DIR, "script.json")) as f:
    SCRIPT = json.load(f)


def answer(query):
    # requests without tools (titles, a plain claude without tools) are not part of the script
    step = sum(m["role"] == "assistant" for m in query["messages"])
    block = SCRIPT[step] if query.get("tools") and step < len(SCRIPT) else {"type": "text", "text": "done"}
    tool = block["type"] == "tool_use"
    message = {"id": f"msg_{step}", "type": "message", "role": "assistant", "model": query["model"], "content": [],
               "stop_reason": None, "stop_sequence": None, "usage": {"input_tokens": 1, "output_tokens": 1}}
    if tool:
        start = {**block, "id": f"toolu_{step:04d}", "input": {}}
        delta = {"type": "input_json_delta", "partial_json": json.dumps(block["input"])}
    else:
        start = {"type": "text", "text": ""}
        delta = {"type": "text_delta", "text": block["text"]}
    stop = {"stop_reason": "tool_use" if tool else "end_turn", "stop_sequence": None}
    if not query.get("stream"):
        whole = {**start, "input": block["input"]} if tool else block
        return "application/json", json.dumps({**message, "content": [whole], **stop})
    events = [{"type": "message_start", "message": message},
              {"type": "content_block_start", "index": 0, "content_block": start},
              {"type": "content_block_delta", "index": 0, "delta": delta},
              {"type": "content_block_stop", "index": 0},
              {"type": "message_delta", "delta": stop, "usage": {"output_tokens": 1}},
              {"type": "message_stop"}]
    return "text/event-stream", "".join(f"event: {e['type']}\ndata: {json.dumps(e)}\n\n" for e in events)


class Handler(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, *args):
        pass

    def reply(self, kind, text):
        body = text.encode()
        self.send_response(200)
        self.send_header("content-type", kind)
        self.send_header("content-length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        self.reply("application/json", "{}")

    def do_POST(self):
        raw = self.rfile.read(int(self.headers.get("content-length") or 0))
        with open(os.path.join(DIR, "requests"), "ab") as f:
            f.write(raw + b"\n")
        if self.path.split("?")[0].endswith("/v1/messages"):
            self.reply(*answer(json.loads(raw)))
        else:
            self.reply("application/json", '{"input_tokens": 1}')


server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Handler)
with open(os.path.join(DIR, "port.new"), "w") as f:
    f.write(str(server.server_port))
os.replace(os.path.join(DIR, "port.new"), os.path.join(DIR, "port"))
server.serve_forever()
