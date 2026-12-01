"""Mock OpenAI chat-completions endpoint that returns questions in qa_app.py's format after a calibrated delay.

Delay per call = MOCK_DELAY_S + MOCK_DELAY_PER_QUESTION_S * questions asked + MOCK_DELAY_PER_KCHAR_S * prompt kchars
"""
import itertools
import json
import os
import random
import re
import threading
import time
import uuid
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

DELAY_S = float(os.getenv("MOCK_DELAY_S", "3"))
DELAY_PER_KCHAR_S = float(os.getenv("MOCK_DELAY_PER_KCHAR_S", "0"))
DELAY_PER_QUESTION_S = float(os.getenv("MOCK_DELAY_PER_QUESTION_S", "0"))
PORT = int(os.getenv("PORT", "8081"))
MAX_QUESTIONS = 100

# qa_app.py strips "Q" and ":" from question lines
WORDS = ("cell membrane enzyme protein energy gradient osmosis diffusion nucleus ribosome "
         "glucose oxygen carbon photosynthesis respiration mitochondria transport signal").split()

question_counter = itertools.count(1)
counter_lock = threading.Lock()


def make_questions(question_count, difficulty):
    """Return question_count multiple-choice blocks in the format qa_app.py expects."""
    assert 0 < question_count <= MAX_QUESTIONS
    blocks = []
    for index in range(1, question_count + 1):
        # Unique text; qa_app.py drops duplicates
        with counter_lock:
            serial = next(question_counter)
        topic = " ".join(random.sample(WORDS, 3))
        blocks.append(
            f"Q{index}: Which statement about {topic} is true, item {serial} ({difficulty})\n"
            f"A) Option one about {topic}\n"
            f"B) Option two about {topic}\n"
            f"C) Option three about {topic}\n"
            f"D) Option four about {topic}\n"
            f"Answer: {random.choice('ABCD')}"
        )
    return "\n\n".join(blocks)


def parse_prompt(prompt):
    """Read the requested question count and difficulty out of the qa_app.py prompt."""
    count_match = re.search(r"Create exactly (\d+)", prompt)
    difficulty_match = re.search(r"difficulty level for all questions is: (\w+)", prompt)
    question_count = int(count_match.group(1)) if count_match else 5
    difficulty = difficulty_match.group(1) if difficulty_match else "Easy"
    return min(max(question_count, 1), MAX_QUESTIONS), difficulty


def completion_body(model, text, prompt):
    """Wrap text in an OpenAI chat.completion response object."""
    return {
        "id": f"chatcmpl-mock-{uuid.uuid4().hex[:12]}",
        "object": "chat.completion",
        "created": int(time.time()),
        "model": model,
        "choices": [{"index": 0, "message": {"role": "assistant", "content": text}, "finish_reason": "stop"}],
        "usage": {
            "prompt_tokens": len(prompt) // 4,
            "completion_tokens": len(text) // 4,
            "total_tokens": (len(prompt) + len(text)) // 4,
        },
    }


class MockHandler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, format, *args):
        """Silence per-request logging."""

    def send_json(self, status, payload):
        """Send payload as a JSON response with the given status code."""
        body = json.dumps(payload).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        """Health check that also reports the configured delay."""
        if self.path in ("/", "/health"):
            self.send_json(200, {"ok": True, "delay_s": DELAY_S, "delay_per_question_s": DELAY_PER_QUESTION_S,
                                 "delay_per_kchar_s": DELAY_PER_KCHAR_S})
        else:
            self.send_json(404, {"error": "not found"})

    def do_POST(self):
        """Answer a chat-completions request after the configured delay."""
        if not self.path.endswith("/chat/completions"):
            self.send_json(404, {"error": "not found"})
            return
        try:
            length = int(self.headers.get("Content-Length", 0))
            request = json.loads(self.rfile.read(length) or b"{}")
            prompt = "".join(str(message.get("content", "")) for message in request.get("messages", []))
        except (ValueError, AttributeError) as error:
            self.send_json(400, {"error": f"invalid request body: {error}"})
            return

        question_count, difficulty = parse_prompt(prompt)
        time.sleep(DELAY_S + DELAY_PER_QUESTION_S * question_count + DELAY_PER_KCHAR_S * len(prompt) / 1000)
        text = make_questions(question_count, difficulty)
        self.send_json(200, completion_body(request.get("model", "mock"), text, prompt))


if __name__ == "__main__":
    if min(DELAY_S, DELAY_PER_QUESTION_S, DELAY_PER_KCHAR_S) < 0:
        raise SystemExit("MOCK_DELAY_S, MOCK_DELAY_PER_QUESTION_S and MOCK_DELAY_PER_KCHAR_S must not be negative")
    server = ThreadingHTTPServer(("0.0.0.0", PORT), MockHandler)
    server.daemon_threads = True
    print(f"mock LLM on :{PORT}, delay {DELAY_S}s + {DELAY_PER_QUESTION_S}s per question"
          f" + {DELAY_PER_KCHAR_S}s per 1k prompt chars", flush=True)
    server.serve_forever()
