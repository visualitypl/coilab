#!/usr/bin/env python3
"""coilab gateway: the only way out of a project's container.

One Unix socket per project, <socket-dir>/<project>.sock, forwarded into that
project's container by coi ([[sockets]]). The socket a request arrives on is
the project, so a container can't claim to be another one.

What a request may do is in <policy-dir>/<project>.hosts, read on every
request, one destination per line:

    rubygems.org            that host, port 443
    *.githubusercontent.com every subdomain (not the bare domain), port 443
    ports.ubuntu.com:80     another port
    *                       any public host, port 443 (logged)

Requests:
- CONNECT host:port        a tunnel, when the policy allows it. On port 443
                           allowed by a specific host (not "*"), the
                           ClientHello's SNI must be that host and an
                           encrypted hello (ECH) is refused, so a tunnel to an
                           allowed host can't reach another site at the same
                           CDN address.
- GET http://host/...      plain HTTP, when the policy allows host:80
- POST /v1/messages ...    a request in origin form goes to the Anthropic
                           proxy (--anthropic-socket), which sets the token,
                           when its path is in --anthropic-paths (default:
                           anthropic.paths next to this file; one path per
                           line, the same for every project, read on every
                           request). One request per connection, so each
                           one is checked and logged here. Its JSON body is
                           read and refused when it asks Anthropic to reach
                           out on its own (mcp_servers, or a server tool
                           other than web search).

A name is resolved here, and only public addresses are connected to: an
allowed name, or "*", never reaches the VM, the Mac, another container or a
LAN. Every decision is a JSON line on stdout (the journal, under systemd).

Standard library only.
"""
import argparse
import asyncio
import ipaddress
import json
import os
import re
import socket
import time
from urllib.parse import urlsplit

MAX_HEAD = 64 * 1024      # request line + headers
HEAD_TIMEOUT = 20         # seconds to send them
CONNECT_TIMEOUT = 15
MAX_BODY = 32 * 1024 * 1024  # a request body read to inspect; Anthropic's own cap
BODY_TIMEOUT = 30            # seconds to send it
MAX_HELLO = 16384            # a TLS ClientHello read to check its SNI (one record)
HELLO_TIMEOUT = 10           # seconds to send it
NAME = re.compile(r"^[A-Za-z0-9][A-Za-z0-9._-]*$")
# A host name or an IPv4 address, nothing else: what a container sends ends up
# in the log, which people and the hub read.
HOST = re.compile(r"^[a-z0-9]([a-z0-9.-]{0,251}[a-z0-9])?$")
# A path that can be compared with the list as it is: no escapes, no "..",
# no "//", nothing a server might read differently than this script does.
PATH = re.compile(r"^(/[A-Za-z0-9_-][A-Za-z0-9._-]*)+/?$")


def parse_policy(text):
    rules = []
    for line in text.splitlines():
        line = line.split("#", 1)[0].strip().lower()
        if not line:
            continue
        host, sep, port = line.rpartition(":")
        if not sep or not port.isdigit():
            host, port = line, "443"
        rules.append((host, int(port)))
    return rules


def host_matches(pattern, host):
    if pattern == "*":
        return True
    if pattern.startswith("*."):
        return host.endswith(pattern[1:]) and len(host) > len(pattern) - 1
    return host == pattern


class _DuplicateKey(Exception):
    pass


def _reject_duplicate_keys(pairs):
    seen = {}
    for key, value in pairs:
        if key in seen:
            raise _DuplicateKey(key)
        seen[key] = value
    return seen


def anthropic_body_ok(body):
    """Whether a /v1/messages (or count_tokens) body may go on to Anthropic.

    The proxy adds the Claude token, so a body that asks Anthropic to reach
    out from its own servers is a way out of a closed or sealed project that
    the path check can't see. Two such asks: `mcp_servers` (the MCP connector,
    a server URL carried in the request) and any server-side tool other than
    web search (e.g. `web_fetch`, which returns a page's content to the
    caller). Claude Code's own tools are custom tools (name + input_schema, no
    server `type`), and its WebSearch is the `web_search` server tool, so both
    pass.

    Parsed strictly and checked on the parsed structure, so a key hidden
    behind a \\u escape, or a duplicate key, can't slip a tool past.
    """
    try:
        obj = json.loads(body, object_pairs_hook=_reject_duplicate_keys)
    except _DuplicateKey as e:
        return False, f"duplicate key {e}"
    except ValueError:
        return False, "not valid JSON"
    if not isinstance(obj, dict):
        return False, "not a JSON object"
    if obj.get("mcp_servers"):
        return False, "mcp_servers"
    tools = obj.get("tools")
    if isinstance(tools, list):
        for tool in tools:
            if isinstance(tool, dict):
                kind = tool.get("type")
                if kind is not None and kind != "custom" and not str(kind).startswith("web_search"):
                    return False, f"server tool {str(kind)[:40]!r}"
    return True, None


def parse_headers(rest):
    """Header lines (bytes, CRLF-separated) as a {lowercased name: value} dict.
    Only the few fields the body reader needs; the request is forwarded from
    the raw lines, not from this."""
    headers = {}
    for line in rest.split(b"\r\n"):
        name, sep, value = line.partition(b":")
        if sep:
            headers[name.strip().lower().decode("latin-1")] = value.strip().decode("latin-1")
    return headers


def client_hello_sni(data):
    """(sni, ech) from a TLS ClientHello in `data`.

    sni is the server_name (lowercased str) or None; ech is True when an
    encrypted_client_hello extension is present, which hides the real name.
    (None, False) when the bytes aren't a parseable ClientHello. Only reads;
    bounds-checked throughout, so malformed input returns rather than raises.
    """
    try:
        if len(data) < 5 or data[0] != 0x16:   # TLS handshake record
            return None, False
        hs = bytearray()
        i = 0
        while i + 5 <= len(data) and data[i] == 0x16:
            rlen = (data[i + 3] << 8) | data[i + 4]
            hs += data[i + 5:i + 5 + rlen]
            i += 5 + rlen
        if len(hs) < 4 or hs[0] != 0x01:        # ClientHello handshake message
            return None, False
        hlen = (hs[1] << 16) | (hs[2] << 8) | hs[3]
        body = hs[4:4 + hlen]
        p = 2 + 32                              # client_version + random
        if p + 1 > len(body):
            return None, False
        p += 1 + body[p]                        # session_id
        if p + 2 > len(body):
            return None, False
        p += 2 + ((body[p] << 8) | body[p + 1])  # cipher_suites
        if p + 1 > len(body):
            return None, False
        p += 1 + body[p]                        # compression_methods
        if p + 2 > len(body):
            return None, False
        ext_total = (body[p] << 8) | body[p + 1]
        p += 2
        end = min(p + ext_total, len(body))
        sni, ech = None, False
        while p + 4 <= end:
            etype = (body[p] << 8) | body[p + 1]
            elen = (body[p + 2] << 8) | body[p + 3]
            p += 4
            ext = body[p:p + elen]
            p += elen
            if etype == 0x0000 and len(ext) >= 5 and ext[2] == 0x00:  # host_name
                nlen = (ext[3] << 8) | ext[4]
                sni = ext[5:5 + nlen].decode("latin-1").lower()
            elif etype == 0xfe0d:               # encrypted_client_hello (ECH)
                ech = True
        return sni, ech
    except Exception:
        return None, False


class Gateway:
    def __init__(self, args):
        self.socket_dir = args.socket_dir
        self.policy_dir = args.policy_dir
        self.anthropic_socket = args.anthropic_socket
        self.anthropic_paths = args.anthropic_paths
        self.servers = {}

    def log(self, project, **fields):
        fields = {"ts": time.strftime("%Y-%m-%dT%H:%M:%S%z"), "project": project, **fields}
        print(json.dumps(fields), flush=True)

    def allowed(self, project, host, port):
        try:
            with open(os.path.join(self.policy_dir, project + ".hosts")) as f:
                rules = parse_policy(f.read())
        except OSError:
            return False
        return any(p == port and host_matches(pattern, host) for pattern, p in rules)

    def anthropic_allowed(self, path):
        """Whether a request path goes on to Anthropic. No list: nothing does."""
        if not PATH.match(path):
            return False
        try:
            with open(self.anthropic_paths) as f:
                listed = {line.split("#", 1)[0].strip() for line in f}
        except OSError:
            return False
        return path in listed

    async def public_addresses(self, host, port):
        loop = asyncio.get_running_loop()
        try:
            infos = await loop.getaddrinfo(host, port, family=socket.AF_INET, type=socket.SOCK_STREAM)
        except OSError:
            return None
        return [a[4][0] for a in infos if ipaddress.ip_address(a[4][0]).is_global]

    async def open_upstream(self, project, host, port):
        """A connection to host:port, or (None, reason)."""
        if not self.allowed(project, host, port):
            return None, "not on this project's list"
        addresses = await self.public_addresses(host, port)
        if addresses is None:
            return None, "name not found"
        if not addresses:
            return None, "not a public address"
        for address in addresses:
            try:
                return await asyncio.wait_for(asyncio.open_connection(address, port), CONNECT_TIMEOUT), None
            except (OSError, asyncio.TimeoutError):
                continue
        return None, "connection failed"

    async def read_body(self, reader, writer, headers):
        """The request body (bytes) when the request declares one, else b"".

        Returns (body, declared, reason): `declared` is whether the request
        said it carries a body (Content-Length or chunked), so the forwarded
        request keeps a body only then; `reason` is set when a declared body
        can't be read, and then body is None.
        """
        te = headers.get("transfer-encoding", "").lower()
        expect = headers.get("expect", "").lower()
        if "chunked" in te:
            if expect == "100-continue":
                writer.write(b"HTTP/1.1 100 Continue\r\n\r\n")
                await writer.drain()
            body = bytearray()
            try:
                while True:
                    line = await asyncio.wait_for(reader.readuntil(b"\r\n"), BODY_TIMEOUT)
                    size = int(line.split(b";", 1)[0].strip(), 16)
                    if size == 0:
                        await asyncio.wait_for(reader.readuntil(b"\r\n"), BODY_TIMEOUT)
                        break
                    if len(body) + size > MAX_BODY:
                        return None, True, "body too large"
                    body += await asyncio.wait_for(reader.readexactly(size), BODY_TIMEOUT)
                    await asyncio.wait_for(reader.readexactly(2), BODY_TIMEOUT)  # CRLF
            except (asyncio.IncompleteReadError, asyncio.LimitOverrunError,
                    asyncio.TimeoutError, ValueError):
                return None, True, "bad chunked body"
            return bytes(body), True, None
        length = headers.get("content-length")
        if length is not None:
            if not length.isdigit():
                return None, True, "bad content-length"
            n = int(length)
            if n > MAX_BODY:
                return None, True, "body too large"
            if expect == "100-continue":
                writer.write(b"HTTP/1.1 100 Continue\r\n\r\n")
                await writer.drain()
            try:
                body = await asyncio.wait_for(reader.readexactly(n), BODY_TIMEOUT) if n else b""
            except (asyncio.IncompleteReadError, asyncio.TimeoutError):
                return None, True, "short body"
            return body, True, None
        return b"", False, None

    def open_wildcard(self, project, port):
        """Whether the policy allows this port with `*` (an open project). Then
        any name is already allowed, so the SNI of a tunnel needn't be checked."""
        try:
            with open(os.path.join(self.policy_dir, project + ".hosts")) as f:
                rules = parse_policy(f.read())
        except OSError:
            return False
        return any(pattern == "*" and p == port for pattern, p in rules)

    async def read_client_hello(self, reader):
        """The client's first TLS record (the ClientHello), or b"" if none
        arrives. One record is read; a ClientHello far larger than that doesn't
        occur from the clients here, and a non-handshake first byte is returned
        so the caller refuses it."""
        try:
            header = await asyncio.wait_for(reader.readexactly(5), HELLO_TIMEOUT)
        except (asyncio.IncompleteReadError, asyncio.TimeoutError):
            return b""
        if header[0] != 0x16:
            return bytes(header)
        rlen = (header[3] << 8) | header[4]
        if rlen == 0 or rlen > MAX_HELLO:
            return bytes(header)
        try:
            record = await asyncio.wait_for(reader.readexactly(rlen), HELLO_TIMEOUT)
        except (asyncio.IncompleteReadError, asyncio.TimeoutError):
            return b""
        return bytes(header) + record

    async def handle(self, project, reader, writer):
        upstream = None
        try:
            try:
                head = await asyncio.wait_for(reader.readuntil(b"\r\n\r\n"), HEAD_TIMEOUT)
            except (asyncio.IncompleteReadError, asyncio.LimitOverrunError, asyncio.TimeoutError):
                return
            # Lines end with CRLF and nothing else: a server that also takes a
            # bare LF would see other lines than this script checks.
            bare = head.replace(b"\r\n", b"")
            if b"\n" in bare or b"\r" in bare:
                return await self.refuse(writer, 400, "bad request")
            first, _, rest = head.partition(b"\r\n")
            parts = first.decode("latin-1").split(" ")
            if len(parts) != 3:
                return await self.refuse(writer, 400, "bad request")
            method, target, _version = parts

            if method == "CONNECT":
                host, _, port = target.rpartition(":")
                host = host.lower()
                if not HOST.match(host) or not port.isdigit():
                    return await self.refuse(writer, 400, "bad CONNECT target")
                port = int(port)
                upstream, reason = await self.open_upstream(project, host, port)
                self.log(project, kind="connect", host=host, port=port, allowed=upstream is not None,
                         **({"reason": reason} if reason else {}))
                if upstream is None:
                    return await self.refuse(writer, 403, f"{host}:{port}: {reason}")
                writer.write(b"HTTP/1.1 200 Connection established\r\n\r\n")
                # When a specific host (not "*") allowed this tunnel, the name
                # inside it must be that host: the policy allows a name, but a
                # connection reaches an address, and allowed hosts share CDN
                # addresses with the rest of the internet. Read the ClientHello,
                # require its SNI to be the CONNECT host, and refuse an encrypted
                # hello (ECH), which hides the real name. A CONNECT here carries
                # TLS (HTTPS), so this runs on 443 and on any other TLS port a
                # project allows — a host allowed on, say, 8443 is pinned the
                # same way. Skipped for "*" (open: any name is allowed anyway)
                # and for SSH on port 22, which carries no TLS hello (git over
                # SSH; the server speaks first, so there is no ClientHello to
                # read). A non-22 port that isn't TLS (e.g. SSH on a custom
                # port) fails closed here: "no TLS ClientHello".
                if port != 22 and not self.open_wildcard(project, port):
                    hello = await self.read_client_hello(reader)
                    sni, ech = client_hello_sni(hello)
                    if not hello:
                        bad = "no TLS ClientHello"
                    elif ech:
                        bad = "encrypted ClientHello (ECH) hides the server name"
                    elif sni != host:
                        bad = "the name inside the tunnel is not the CONNECT host"
                    else:
                        bad = None
                    shown_sni = re.sub(r"[^A-Za-z0-9._-]", "?", sni)[:120] if sni else None
                    self.log(project, kind="sni", host=host, port=port, allowed=bad is None,
                             **({"reason": bad} if bad else {}),
                             **({"sni": shown_sni} if shown_sni else {}))
                    if bad:
                        return   # past "200", so no HTTP error: the finally closes both
                    upstream[1].write(hello)
            elif target.startswith("/"):
                path = target.split("?", 1)[0]
                shown = {"method": re.sub(r"[^A-Z]", "?", method)[:16],
                         "path": re.sub(r"[^A-Za-z0-9/_.-]", "?", path)[:120]}
                if not self.anthropic_allowed(path):
                    self.log(project, kind="anthropic", allowed=False, reason="path not on the list", **shown)
                    return await self.refuse(writer, 403, f"{shown['path']}: not a path that goes on to Anthropic")
                body, declared, reason = await self.read_body(reader, writer, parse_headers(rest))
                if reason:
                    self.log(project, kind="anthropic", allowed=False, reason=reason, **shown)
                    return await self.refuse(writer, 413 if reason == "body too large" else 400, reason)
                if body:
                    ok, why = anthropic_body_ok(body)
                    if not ok:
                        self.log(project, kind="anthropic", allowed=False, reason="body: " + why, **shown)
                        return await self.refuse(
                            writer, 403,
                            f"request body: {why} would ask Anthropic to reach out on its own")
                try:
                    upstream = await asyncio.open_unix_connection(self.anthropic_socket)
                except OSError:
                    self.log(project, kind="anthropic", allowed=False, reason="proxy down", **shown)
                    return await self.refuse(writer, 502, "the Anthropic proxy isn't running")
                self.log(project, kind="anthropic", allowed=True, **shown)
                # One request per connection: the next one comes back here, to
                # be checked and logged like this one. The body is read in full
                # above (so it can be inspected) and sent on with a fresh
                # Content-Length.
                forward = [h for h in rest.split(b"\r\n") if h and not h.lower().startswith(
                    (b"connection:", b"keep-alive:", b"expect:",
                     b"transfer-encoding:", b"content-length:"))]
                if declared:
                    forward.append(b"Content-Length: " + str(len(body)).encode())
                forward.append(b"Connection: close")
                upstream[1].write(first + b"\r\n" + b"\r\n".join(forward) + b"\r\n\r\n" + body)
            elif target.lower().startswith("http://"):
                url = urlsplit(target)
                host, port = (url.hostname or "").lower(), url.port or 80
                if not HOST.match(host):
                    return await self.refuse(writer, 400, "bad host")
                upstream, reason = await self.open_upstream(project, host, port)
                self.log(project, kind="http", host=host, port=port, allowed=upstream is not None,
                         **({"reason": reason} if reason else {}))
                if upstream is None:
                    return await self.refuse(writer, 403, f"{host}:{port}: {reason}")
                # One request per connection, so it can't be reused for another host.
                path = (url.path or "/") + ("?" + url.query if url.query else "")
                headers = [h for h in rest.split(b"\r\n") if h and
                           not h.lower().startswith((b"proxy-", b"connection:"))]
                upstream[1].write(f"{method} {path} HTTP/1.1\r\n".encode("latin-1") +
                                  b"\r\n".join(headers + [b"Connection: close"]) + b"\r\n\r\n")
            else:
                return await self.refuse(writer, 400, "unsupported request")
            await self.splice(reader, writer, *upstream)
        except (ConnectionError, OSError):
            pass
        finally:
            for w in (writer, upstream[1] if upstream else None):
                if w is not None:
                    try:
                        w.close()
                    except Exception:
                        pass

    async def refuse(self, writer, status, message):
        body = f"coilab gateway: {message}\n".encode()
        writer.write(f"HTTP/1.1 {status} Refused\r\nContent-Type: text/plain\r\n"
                     f"Content-Length: {len(body)}\r\nConnection: close\r\n\r\n".encode() + body)
        try:
            await writer.drain()
        except ConnectionError:
            pass

    async def splice(self, reader, writer, up_reader, up_writer):
        async def pipe(src, dst):
            try:
                while True:
                    data = await src.read(65536)
                    if not data:
                        break
                    dst.write(data)
                    await dst.drain()
            except (ConnectionError, OSError):
                pass
        tasks = [asyncio.ensure_future(pipe(reader, up_writer)), asyncio.ensure_future(pipe(up_reader, writer))]
        _done, pending = await asyncio.wait(tasks, return_when=asyncio.FIRST_COMPLETED)
        # One side is finished; let the other deliver what is in flight.
        if pending:
            await asyncio.wait(pending, timeout=5)
        for t in tasks:
            t.cancel()

    async def sync_sockets(self):
        """A socket for every <project>.hosts, none for a policy that's gone."""
        wanted = set()
        for f in os.listdir(self.policy_dir):
            if f.endswith(".hosts") and NAME.match(f[:-6]):
                wanted.add(f[:-6])
        for project in wanted - set(self.servers):
            path = os.path.join(self.socket_dir, project + ".sock")
            try:
                os.unlink(path)
            except FileNotFoundError:
                pass
            self.servers[project] = await asyncio.start_unix_server(
                lambda r, w, p=project: self.handle(p, r, w), path=path, limit=MAX_HEAD)
            self.log(project, kind="socket", state="listening")
        for project in set(self.servers) - wanted:
            self.servers.pop(project).close()
            try:
                os.unlink(os.path.join(self.socket_dir, project + ".sock"))
            except FileNotFoundError:
                pass
            self.log(project, kind="socket", state="closed")

    async def run(self):
        while True:
            await self.sync_sockets()
            await asyncio.sleep(2)


def main():
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    parser.add_argument("--socket-dir", required=True)
    parser.add_argument("--policy-dir", required=True)
    parser.add_argument("--anthropic-socket", required=True)
    parser.add_argument("--anthropic-paths",
                        default=os.path.join(os.path.dirname(os.path.abspath(__file__)), "anthropic.paths"))
    args = parser.parse_args()
    os.umask(0o077)   # the sockets: this user only (Incus connects as root)
    os.makedirs(args.socket_dir, exist_ok=True)
    asyncio.run(Gateway(args).run())


if __name__ == "__main__":
    main()
