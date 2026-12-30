"""Optional read-only second window, reachable only on this PC."""

import asyncio
from collections import deque
from contextlib import suppress
import json
from pathlib import Path
import secrets
import time

from websockets.asyncio.server import serve
from websockets.exceptions import ConnectionClosed


_LOCAL = "127.0.0.1"
_LIFETIME = 300


def _snapshot(data):
    # Never forward device details, raw audio, or any extra control fields.
    turns = [{key: row.get(key) for key in ("id", "text", "answer", "question", "pending", "source")}
             for row in data.get("turns", [])[-80:] if isinstance(row, dict)]
    return json.dumps(dict(type="snapshot", status=data.get("status", ""),
                           partial=data.get("partial", ""), selected=data.get("selected"),
                           turns=turns), ensure_ascii=False)


class Pairing:
    def __init__(self, send, port=8767):
        self.send = send
        self.port = port
        self.server = self.viewer = self.expiry = None
        self.code = ""
        self.latest = None
        self.changed = asyncio.Event()
        self.failures = deque()

    async def _notify(self):
        with suppress(ConnectionClosed):
            await self.send("sharing", code=self.code, paired=self.viewer is not None)

    def _new_code(self):
        previous = self.code
        while self.code == previous:
            self.code = f"{secrets.randbelow(1_000_000):06d}"
        self.deadline = time.monotonic() + _LIFETIME
        self.expiry = asyncio.get_running_loop().call_later(
            _LIFETIME, lambda: asyncio.create_task(self._expire()))

    async def _expire(self):
        if self.server and self.viewer is None and time.monotonic() >= self.deadline:
            await self.close()
            with suppress(ConnectionClosed):
                await self.send("error", message="展示配对码已过期，请重新开启展示。")

    async def open(self):
        if self.server:
            return await self._notify()
        try:
            self.html = Path(__file__).with_name("viewer.html").read_text(encoding="utf-8")
            self.server = await serve(
                self._receive, _LOCAL, self.port, process_request=self._request,
                max_size=128, max_queue=2, compression=None,
                server_header=None, open_timeout=5, close_timeout=2, ping_interval=10, ping_timeout=10,
            )
        except OSError:
            await self.send("error", message="无法开启独立展示，请检查其他窗口是否已开启展示。")
            return
        self._new_code()
        await self._notify()

    async def close(self):
        if not self.server:
            return
        server, self.server = self.server, None
        self.expiry.cancel()
        self.code = ""
        self.viewer = self.latest = None
        self.changed.clear()
        self.failures.clear()
        server.close()
        await server.wait_closed()
        await self._notify()

    async def publish(self, snapshot):
        if self.viewer is not None and isinstance(snapshot, dict):
            self.latest = _snapshot(snapshot)
            self.changed.set()

    def _request(self, ws, request):
        host = f"{_LOCAL}:{ws.local_address[1]}"
        if ws.remote_address[0] != _LOCAL or request.headers.get_all("Host") != [host]:
            return ws.respond(403, "Forbidden")
        origin = request.headers.get_all("Origin")
        if origin != [f"http://{host}"] and (origin or request.path == "/view"):
            return ws.respond(403, "Forbidden")
        if request.path == "/view":
            return None  # The only WebSocket route, authenticated below.
        if request.path != "/":
            return ws.respond(404, "Not found")
        response = ws.respond(200, self.html)
        del response.headers["Content-Type"]
        response.headers["Content-Type"] = "text/html; charset=utf-8"
        response.headers["Cache-Control"] = "no-store"
        response.headers["Content-Security-Policy"] = (
            "default-src 'none'; frame-ancestors 'none'; base-uri 'none'; form-action 'none'; "
            f"connect-src ws://{host}; style-src 'unsafe-inline'; script-src 'unsafe-inline'"
        )
        return response

    def _check(self, ws, value):
        now = time.monotonic()
        while self.failures and now - self.failures[0] > 60:
            self.failures.popleft()
        if len(self.failures) >= 5:
            return "尝试次数过多，请稍后重试。"
        if (not self.server or self.viewer or now >= self.deadline or not isinstance(value, str)
                or not value.isascii() or not secrets.compare_digest(value, self.code)):
            self.failures.append(now)
            return "配对码无效、已使用或已过期，请查看 Relay 主窗口。"
        # Claim in the same event loop turn as validation. No second reader.
        self.viewer = ws
        self.expiry.cancel()
        return None

    async def _push(self, ws):
        # Drawing a draft in the second window must not delay audio processing.
        while self.viewer is ws:
            await self.changed.wait()
            self.changed.clear()
            if self.latest is not None:
                await ws.send(self.latest)

    async def _receive(self, ws):
        writer = None
        try:
            error = self._check(ws, await asyncio.wait_for(ws.recv(), 10))
            if error:
                await ws.send(json.dumps({"type": "error", "message": error}))
                return
            await ws.send('{"type":"paired"}')
            await self._notify()
            self.changed.set()
            writer = asyncio.create_task(self._push(ws))
            # Any further input is invalid. Never accept commands from a viewer.
            await ws.recv()
            await ws.close(1008)
        except (ConnectionClosed, asyncio.TimeoutError):
            pass
        finally:
            if writer:
                writer.cancel()
                await asyncio.gather(writer, return_exceptions=True)
            if self.viewer is ws:
                # The host sends a new snapshot on each pairing. Never replay
                # content that may have been cleared while the viewer was away.
                self.viewer = self.latest = None
                self.changed.clear()
                self._new_code()
                await self._notify()
