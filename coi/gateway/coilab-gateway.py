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
- CONNECT host:port        a tunnel, when the policy allows it
- GET http://host/...      plain HTTP, when the policy allows host:80
- POST /v1/messages ...    a request in origin form goes to the Anthropic
                           proxy (--anthropic-socket), which sets the token,
                           when its path is in --anthropic-paths (default:
                           anthropic.paths next to this file; one path per
                           line, the same for every project, read on every
                           request). One request per connection, so each
                           one is checked and logged here.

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
                upstream, reason = await self.open_upstream(project, host, int(port))
                self.log(project, kind="connect", host=host, port=int(port), allowed=upstream is not None,
                         **({"reason": reason} if reason else {}))
                if upstream is None:
                    return await self.refuse(writer, 403, f"{host}:{port}: {reason}")
                writer.write(b"HTTP/1.1 200 Connection established\r\n\r\n")
            elif target.startswith("/"):
                path = target.split("?", 1)[0]
                shown = {"method": re.sub(r"[^A-Z]", "?", method)[:16],
                         "path": re.sub(r"[^A-Za-z0-9/_.-]", "?", path)[:120]}
                if not self.anthropic_allowed(path):
                    self.log(project, kind="anthropic", allowed=False, reason="path not on the list", **shown)
                    return await self.refuse(writer, 403, f"{shown['path']}: not a path that goes on to Anthropic")
                try:
                    upstream = await asyncio.open_unix_connection(self.anthropic_socket)
                except OSError:
                    self.log(project, kind="anthropic", allowed=False, reason="proxy down", **shown)
                    return await self.refuse(writer, 502, "the Anthropic proxy isn't running")
                self.log(project, kind="anthropic", allowed=True, **shown)
                # One request per connection: the next one comes back here,
                # to be checked and logged like this one.
                headers = [h for h in rest.split(b"\r\n") if h and
                           not h.lower().startswith((b"connection:", b"keep-alive:"))]
                upstream[1].write(first + b"\r\n" + b"\r\n".join(headers + [b"Connection: close"]) + b"\r\n\r\n")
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
