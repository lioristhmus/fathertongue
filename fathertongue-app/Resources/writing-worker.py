"""Offline MLX writing assistant. Only accepts local model directories."""
import contextlib
import json
from pathlib import Path
import sys

from mlx_lm import load, stream_generate
from mlx_lm.sample_utils import make_sampler

with contextlib.redirect_stdout(sys.stderr):
    model, tokenizer = load(Path(sys.argv[1]), tokenizer_config={"local_files_only": True, "trust_remote_code": False})
for line in sys.stdin:
    try:
        item = json.loads(line)
        messages = [{"role": "system", "content": item["instructions"]},
                    {"role": "user", "content": item["text"]}]
        prompt = tokenizer.apply_chat_template(messages, add_generation_prompt=True,
                                               enable_thinking=False, tokenize=False)
        output = []
        with contextlib.redirect_stdout(sys.stderr):
            for part in stream_generate(model, tokenizer, prompt=prompt, max_tokens=2048,
                                        sampler=make_sampler(temp=0)):
                output.append(part.text)
        text = "".join(output).strip() if part.finish_reason == "stop" else ""
        if "<think>" in text or "</think>" in text:
            text = ""
        print(json.dumps({"text": text}, ensure_ascii=False), flush=True)
    except (KeyError, ValueError, RuntimeError, TypeError):
        print('{"error":"generation"}', flush=True)
