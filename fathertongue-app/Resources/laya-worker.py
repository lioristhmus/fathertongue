"""Offline, one JSON request per line. Only return a routing label."""
import json
import math
import sys
from pathlib import Path

TOPICS = ["greetings and daily life", "news and business",
          "mathematics and science", "engineering, law or medicine"]
QUESTION = {"topic": {"type": "choice", "instructions": "Which topic is the text about?",
                      "criteria": TOPICS}}


def classify(agent, text):
    if not isinstance(text, str) or not text.strip():
        raise ValueError("missing text")
    sample = " ".join(text[:600].split())
    probabilities = agent.predict(sample, QUESTION)["answers"]["topic"]["probabilities"]
    daily, news, science, technical = (probabilities[key] for key in TOPICS)
    if not all(math.isfinite(p) and 0 <= p <= 1 for p in (daily, news, science, technical)):
        raise ValueError("invalid score")
    if science + technical >= 0.80:
        return "specialist"
    if daily >= 0.60:
        return "everyday"
    return "general"


if __name__ == "__main__":
    import laya_mlx
    model = laya_mlx.load(str(Path(sys.argv[1]).resolve()))
    if "--check" in sys.argv:
        classify(model, "Hello, good morning!")
        sys.exit(0)
    for line in sys.stdin:
        try:
            result = {"text": classify(model, json.loads(line)["text"])}
        except Exception:
            result = {"error": "classification"}
        print(json.dumps(result), flush=True)
