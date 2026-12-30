"""Run against npm run dev. Uses bundled recordings, never the microphone."""

import json
import time
from websockets.sync.client import connect


def page():
    return connect("ws://127.0.0.1:8766/relay", origin="http://127.0.0.1:5173")


def wait(socket, kind, timeout=75):
    end = time.monotonic() + timeout
    while time.monotonic() < end:
        msg = json.loads(socket.recv(timeout=max(.1, end - time.monotonic())))
        if msg["type"] == kind:
            return msg
        if msg["type"] == "error":
            raise RuntimeError(msg["message"])
    raise TimeoutError(kind)


def start(socket):
    socket.send(json.dumps(dict(type="start", device="sample", listen="en", language="en")))


def main():
    with page() as first, page() as second:
        wait(first, "ready")
        wait(second, "ready")
        start(first)
        wait(first, "loading")
        start(second)
        assert "已有页面" in wait(second, "error")["message"]
        wait(second, "stopped")
        first.send('{"type":"stop"}')
        wait(first, "stopped")
        start(second)
        wait(second, "listening")
        second.close()
        print("Parallel pages, cancellation and disconnect passed.", flush=True)

        start(first)
        wait(first, "listening")
        wait(first, "partial")
        first.send('{"type":"stop"}')
        wait(first, "stopped")
        start(first)
        backend = wait(first, "listening")["backend"]
        wait(first, "partial")
        turn = wait(first, "transcript")
        assert turn["question"] and "repeated number" in turn["text"].lower(), turn
        answer = wait(first, "answer")
        assert not answer["done"]
        while not answer["done"]:
            answer = wait(first, "answer")
        assert answer["source"] == "model" and "def " in answer["text"]
        wait(first, "stopped")
        print(f"{backend}: Whisper partial + final, question detection and streamed Qwen answer passed.")

        profile = dict(resume="I am Sam, a computer science student.",
                       education="I studied computer science at Willow College.",
                       projects=[dict(name="Sprout", description="I built a soil moisture dashboard in Python using SQLite.")])
        first.send(json.dumps(dict(type="start", device="sample", listen="en", language="en", background=profile)))
        turn = wait(first, "transcript")
        assert turn["question"] and "introduction" in turn["text"].lower()
        answer = wait(first, "answer")
        while not answer["done"]:
            answer = wait(first, "answer")
        assert answer["source"] == "model"
        assert any(word in answer["text"].lower() for word in ("willow", "sprout", "soil", "sam"))
        wait(first, "stopped")
        print(f"{backend}: Introduction clip and synthetic candidate context passed.")


if __name__ == "__main__":
    main()
