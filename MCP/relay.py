"""Private single-user ipmlxd relay. MCP is loopback only; phone API is pinned TLS.
No device secrets, project data, or tokens are written to disk or logged.
Run on an owner-controlled PC, never as a public/shared service.
"""
import argparse
import hashlib
import json
import secrets
import ssl
import threading
import time
import uuid
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

MAX_BODY = 1024 * 1024
OPS = {"status", "list_files", "read_file", "write_file", "check", "build", "read_log"}
WRITES = {"write_file", "check", "build"}

class Relay:
    def __init__(self):
        self.lock = threading.RLock()
        self.session = None
        self.last_seen = 0.0
        self.writable = False
        self.jobs = {}
        self.active = None

    def _expire(self):
        now = time.monotonic()
        # A compiler may take several minutes. Do not re-deliver commands.
        if self.active and self.jobs[self.active]["state"] == "running":
            limit = 600
        else:
            limit = 20
        if now - self.last_seen > limit:
            self.session = None
            self.jobs.clear()
            self.active = None
        for k, j in list(self.jobs.items()):
            if now - j["created"] > 600:
                del self.jobs[k]
                if self.active == k:
                    self.active = None

    def connect(self, session, writable):
        if not isinstance(session, str) or len(session) != 36 or type(writable) is not bool:
            return {"ok": False}
        with self.lock:
            self._expire()
            if self.session and self.session != session:
                return {"ok": False, "error": "Another phone session is active"}
            self.session = session
            self.writable = writable
            self.last_seen = time.monotonic()
            return {"ok": True}

    def submit(self, op, args=None):
        args = args or {}
        if op not in OPS:
            return {"ok": False, "error": "Unsupported operation"}
        with self.lock:
            self._expire()
            if not self.session:
                return {"ok": False, "error": "Open MCP on the iPhone first"}
            if op in WRITES and not self.writable:
                return {"ok": False, "error": "Read-only session"}
            if self.active:
                return {"ok": False, "error": "One command already in progress", "ticket": self.active}
            if len(self.jobs) >= 32:
                oldest = min(self.jobs, key=lambda k: self.jobs[k]["created"])
                self.jobs.pop(oldest)
            ticket = str(uuid.uuid4())
            self.jobs[ticket] = {"id": ticket, "op": op, "args": args,
                                 "created": time.monotonic(), "state": "queued"}
            self.active = ticket
            return {"ok": True, "ticket": ticket, "state": "queued"}

    def poll(self, session):
        with self.lock:
            self._expire()
            if not self.session or session != self.session:
                return {"ok": False}
            self.last_seen = time.monotonic()
            job = self.jobs.get(self.active)
            if not job or job["state"] != "queued":
                return {"ok": True, "job": None}
            job["state"] = "running"
            return {"ok": True, "job": {k: job[k] for k in ("id", "op", "args")}}

    def result(self, session, ticket, result):
        with self.lock:
            self._expire()
            job = self.jobs.get(ticket) if isinstance(ticket, str) else None
            if (not self.session or session != self.session or ticket != self.active
                    or not job or job["state"] != "running" or not isinstance(result, dict)):
                return {"ok": False}
            job["state"] = "done"
            job["result"] = result
            self.last_seen = time.monotonic()
            self.active = None
            return {"ok": True}

    def get_result(self, ticket):
        with self.lock:
            self._expire()
            job = self.jobs.get(ticket)
            if not job:
                return {"ok": False, "error": "Unknown or expired ticket"}
            return {k: job[k] for k in ("id", "state", "result") if k in job}

def device_handler(relay, token):
    class Handler(BaseHTTPRequestHandler):
        def log_message(self, *args):
            pass
        def reply(self, code, body):
            data = json.dumps(body, ensure_ascii=False).encode()
            self.send_response(code)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(data)))
            self.send_header("Cache-Control", "no-store")
            self.end_headers()
            self.wfile.write(data)
        def do_POST(self):
            auth = self.headers.get("Authorization", "")
            if not secrets.compare_digest(auth.encode(), ("Bearer " + token).encode()):
                self.reply(401, {"ok": False}); return
            try:
                length = int(self.headers.get("Content-Length", "-1"))
                if not 0 < length <= MAX_BODY or self.headers.get("Transfer-Encoding"):
                    self.reply(413, {"ok": False}); return
                self.connection.settimeout(8)
                body = json.loads(self.rfile.read(length))
                if not isinstance(body, dict): raise ValueError()
                session = body.get("session")
                if self.path == "/connect":
                    result = relay.connect(session, body.get("writable"))
                elif self.path == "/poll":
                    result = relay.poll(session)
                elif self.path == "/result":
                    result = relay.result(session, body.get("id"), body.get("result"))
                else:
                    self.reply(404, {"ok": False}); return
                self.reply(200, result)
            except (ValueError, OSError, TypeError):
                self.reply(400, {"ok": False})
    return Handler

def make_mcp(relay):
    from mcp.server.fastmcp import FastMCP
    from mcp.types import ToolAnnotations
    mcp = FastMCP("ipmlxd private device", host="127.0.0.1", port=8765,
                  stateless_http=True, json_response=True)
    ro = ToolAnnotations(readOnlyHint=True, destructiveHint=False, openWorldHint=False)
    rw = ToolAnnotations(readOnlyHint=False, destructiveHint=False, openWorldHint=False)
    edit = ToolAnnotations(readOnlyHint=False, destructiveHint=True, openWorldHint=False)

    @mcp.tool(annotations=ro)
    def device_status() -> dict:
        """Queue a status check of the selected iPhone project. Then call command_result with its ticket."""
        return relay.submit("status")

    @mcp.tool(annotations=ro)
    def list_files() -> dict:
        """List source files of the selected project with SHA256 revisions. Then call command_result."""
        return relay.submit("list_files")

    @mcp.tool(annotations=ro)
    def read_file(filename: str, offset: int = 0, length: int = 16000) -> dict:
        """Read a source chunk using UTF-16 offsets. Result includes full-file SHA256 and next_offset."""
        if not 0 <= offset <= 2_000_000 or not 1 <= length <= 32000 or not 1 <= len(filename) <= 100:
            return {"ok": False, "error": "Invalid file request"}
        return relay.submit("read_file", {"filename": filename, "offset": offset, "length": length})

    @mcp.tool(annotations=edit)
    def write_file(filename: str, source: str, expected_sha256: str) -> dict:
        """Replace one source with a backup and optimistic revision check. For a new file use expected_sha256='new'. Does not delete files."""
        if not 1 <= len(filename) <= 100 or len(source.encode()) > 256*1024 or len(expected_sha256) not in (3, 64):
            return {"ok": False, "error": "Invalid file request"}
        return relay.submit("write_file", {"filename": filename, "source": source, "expected_sha256": expected_sha256})

    @mcp.tool(annotations=rw)
    def check_project() -> dict:
        """Typecheck selected Swift project without building an IPA. Requires edit/build session."""
        return relay.submit("check")

    @mcp.tool(annotations=rw)
    def build_project() -> dict:
        """Start a local compile/build on iPhone. Does not sign, install or run generated code."""
        return relay.submit("build")

    @mcp.tool(annotations=ro)
    def read_build_log() -> dict:
        """Read the most recent check/build log generated during this session."""
        return relay.submit("read_log")

    @mcp.tool(annotations=ro)
    def command_result(ticket: str) -> dict:
        """Return a queued command's state and its result when finished. Do not repeat write/build commands while running."""
        return relay.get_result(ticket)

    return mcp

def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--bind", required=True, help="PC LAN IP, not a public address")
    parser.add_argument("--port", type=int, default=8766)
    parser.add_argument("--cert", required=True)
    parser.add_argument("--key", required=True)
    args = parser.parse_args()
    import ipaddress
    addr = ipaddress.ip_address(args.bind)
    if not addr.is_private or addr.is_unspecified or addr.is_loopback or addr.version != 4:
        parser.error("--bind must be the owner's private LAN IPv4 address")
    token = secrets.token_urlsafe(32)
    cert = ssl.PEM_cert_to_DER_cert(Path(args.cert).read_text())
    pin = hashlib.sha256(cert).hexdigest()
    relay = Relay()
    # Load MCP SDK before opening the device listener.
    mcp = make_mcp(relay)
    httpd = ThreadingHTTPServer((args.bind, args.port), device_handler(relay, token))
    context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    context.minimum_version = ssl.TLSVersion.TLSv1_2
    context.load_cert_chain(args.cert, args.key)
    httpd.socket = context.wrap_socket(httpd.socket, server_side=True)
    threading.Thread(target=httpd.serve_forever, daemon=True).start()
    print("Enter these values on your iPhone only (never in chat):", flush=True)
    print(f"URL: https://{args.bind}:{args.port}\nToken: {token}\nCertificate SHA256: {pin}", flush=True)
    print("MCP: http://127.0.0.1:8765/mcp (private Secure MCP Tunnel only)", flush=True)
    try:
        mcp.run(transport="streamable-http")
    finally:
        httpd.shutdown()
        httpd.server_close()

if __name__ == "__main__":
    main()
