"""The viewer server is tested on ephemeral loopback ports only."""

import asyncio
import json
import unittest

from websockets.asyncio.client import connect
from websockets.exceptions import ConnectionClosed, InvalidStatus

import pairing


class PairingTests(unittest.IsolatedAsyncioTestCase):
    async def asyncSetUp(self):
        self.events = asyncio.Queue()

        async def send(kind, **fields):
            self.events.put_nowait(dict(type=kind, **fields))

        self.share = pairing.Pairing(send, port=0)
        await self.share.open()
        self.addAsyncCleanup(self.share.close)
        self.assertEqual([s.getsockname()[0] for s in self.share.server.sockets], ["127.0.0.1"])
        self.port = self.share.server.sockets[0].getsockname()[1]
        self.host = f"127.0.0.1:{self.port}"
        self.origin = "http://" + self.host
        event = await self.event()
        self.assertEqual(set(event), {"type", "code", "paired"})
        self.code = event["code"]
        self.assertRegex(self.code, r"^\d{6}$")

    def client(self, origin="default"):
        return connect("ws://" + self.host + "/view", origin=self.origin if origin == "default" else origin,
                       proxy=None, close_timeout=1)

    async def event(self):
        return await asyncio.wait_for(self.events.get(), 2)

    async def receive(self, ws):
        return json.loads(await asyncio.wait_for(ws.recv(), 2))

    async def get(self, path="/", host=None):
        reader, writer = await asyncio.open_connection("127.0.0.1", self.port)
        writer.write(f"GET {path} HTTP/1.1\r\nHost: {host or self.host}\r\n\r\n".encode())
        result = (await asyncio.wait_for(reader.read(), 2)).decode()
        writer.close()
        await writer.wait_closed()
        return result

    async def test_page_and_isolation(self):
        page = await self.get()
        self.assertTrue(page.startswith("HTTP/1.1 200"))
        self.assertIn("text/html; charset=utf-8", page)
        self.assertIn("Relay", page)
        self.assertIn("frame-ancestors 'none'", page)
        self.assertTrue((await self.get("/relay")).startswith("HTTP/1.1 404"))
        self.assertTrue((await self.get(host="other.test")).startswith("HTTP/1.1 403"))
        self.assertTrue((await self.get(host=f"192.0.2.1:{self.port}")).startswith("HTTP/1.1 403"))
        for origin in [None, "https://other.test"]:
            with self.assertRaises(InvalidStatus):
                async with self.client(origin):
                    self.fail("cross-origin viewer")

    async def test_stream_single_viewer_repair_and_end(self):
        share = self.share
        data = dict(status="收音中", partial="test", selected=1, turns=[
            dict(id=1, text="why?", answer="because", pending=False, question=True,
                 source="model", audio="must never leave")], device="private")
        await share.publish(data)
        self.assertIsNone(share.latest)
        async with self.client() as first:
            await first.send(self.code)
            self.assertEqual(await self.receive(first), {"type": "paired"})
            self.assertTrue((await self.event())["paired"])
            await share.publish(data)
            event = await self.receive(first)
            self.assertNotIn("device", event)
            self.assertNotIn("audio", event["turns"][0])
            self.assertEqual(event["turns"][0]["answer"], "because")
            self.assertEqual(event["selected"], 1)
            await share.publish(dict(data, status="已停止"))
            self.assertEqual((await self.receive(first))["status"], "已停止")
            async with self.client() as second:
                await second.send(self.code)
                self.assertEqual((await self.receive(second))["type"], "error")
            await first.send("unexpected command")
            with self.assertRaises(ConnectionClosed):
                await first.recv()
        replacement = await self.event()
        self.assertIsNone(share.latest)
        self.assertFalse(replacement["paired"])
        self.assertNotEqual(replacement["code"], self.code)
        async with self.client() as old:
            await old.send(self.code)
            self.assertEqual((await self.receive(old))["type"], "error")
        async with self.client() as new:
            await new.send(replacement["code"])
            self.assertEqual((await self.receive(new))["type"], "paired")
            self.assertTrue((await self.event())["paired"])
            await share.publish({"status": "已清空", "turns": []})
            self.assertEqual((await self.receive(new))["turns"], [])
            await share.close()
            await asyncio.wait_for(new.wait_closed(), 2)
        self.assertEqual(await self.event(), dict(type="sharing", paired=False, code=""))
        self.assertIsNone(share.latest)
        self.assertIsNone(share.server)

    async def test_invalid_attempt_limit_and_expiry(self):
        for _ in range(5):
            async with self.client() as reader:
                await reader.send("invalid")
                self.assertEqual((await self.receive(reader))["type"], "error")
        async with self.client() as reader:
            await reader.send(self.code)
            self.assertIn("次数", (await self.receive(reader))["message"])
        self.share.deadline = 0
        await self.share._expire()
        self.assertEqual((await self.event())["code"], "")
        self.assertIn("过期", (await self.event())["message"])


if __name__ == "__main__":
    unittest.main()
