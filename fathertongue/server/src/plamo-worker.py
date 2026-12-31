"""Local English-to-Japanese worker. One JSON request and reply per line."""
import json
from inspect import signature
from pathlib import Path
from hashlib import sha256
import re
import sys
from html import escape, unescape

from mlx_lm import load, stream_generate
from mlx_lm.sample_utils import make_sampler

PART = re.compile(r"<ft(\d+)>(.*?)</ft\1>", re.DOTALL)
SPAN = re.compile(r'<span id="(\d+)">(.*?)</span>', re.DOTALL)
PROTECTED = {"[code]", "[math]"}


def translate(source, model, tokenizer, context_size, sampler):
    prompt = tokenizer.apply_chat_template(
        [{"role": "user", "content": source}],
        tokenize=False,
        add_generation_prompt=True,
        source_lang="en",
        target_lang="ja",
    )
    tokens = tokenizer.encode(prompt, add_special_tokens=False)
    limit = min(4096, context_size - len(tokens))
    if limit < 1:
        return None
    chunks = []
    finish = None
    for chunk in stream_generate(model, tokenizer, tokens, max_tokens=limit, sampler=sampler):
        chunks.append(chunk.text)
        finish = chunk.finish_reason
    text = "".join(chunks).strip()
    return text if finish == "stop" and text else None


def translate_segment(source, infer):
    parts = PART.findall(source)
    if not parts:
        return infer(source)
    if PART.sub("", source):
        return None

    protected = {i: f"⟦FT{i}⟧" for i, raw in parts if raw in PROTECTED}
    marked = "".join(f'<span id="{i}">{escape(protected.get(i, raw), quote=False)}</span>' for i, raw in parts)
    translated = infer(marked) or ""
    spans = [(i, unescape(value)) for i, value in SPAN.findall(translated)]
    # The model can keep a formula's marker while putting it and its particle
    # into each other's spans. Restore those two IDs for "Let [math] be ...".
    if len(parts) > 1 and parts[0][1].strip().lower() == "let" and parts[1][1] == "[math]":
        first, formula = parts[0][0], parts[1][0]
        values = dict(spans)
        if values.get(first, "").strip() == protected[formula] and values.get(formula, "").strip() == "を":
            spans = [(formula if i == first else first if i == formula else i, value) for i, value in spans]
    valid = (
        not SPAN.sub("", translated).strip()
        and sorted(i for i, _ in spans) == sorted(i for i, _ in parts)
        and all(value.strip() == protected[i] if i in protected
                else value.strip() and "⟦FT" not in value and "<span" not in value
                for i, value in spans)
    )
    if valid:
        original = dict(parts)
        result = [(i, original[i] if i in protected else value) for i, value in spans]
    else:
        # When span boundaries are lost, keep the original DOM order and
        # translate each prose run. Opaque items and punctuation stay intact.
        result = [(i, raw if i in protected or not any(c.isalpha() for c in raw)
                   else infer(raw)) for i, raw in parts]
    if any(value is None for _, value in result):
        return None
    return "".join(f"<ft{i}>{value}</ft{i}>" for i, value in result)


def main():
    # Only the bundled catalog's pinned PLaMo revisions use custom MLX classes.
    path = Path(sys.argv[1])
    expected = {
        "modeling_plamo_mlx.py": "eb6a576df1c20e9d40653671c8e63ded584661aa3f858ff5bee620357b479367",
        "tokenization_plamo.py": "68b769d516541603857ce9d2813e48193efe41abb64c1091311b973d491724d9",
    }
    if (json.loads((path / "config.json").read_text()).get("model_file") != "modeling_plamo_mlx.py" or
            json.loads((path / "tokenizer_config.json").read_text()).get("auto_map") !=
            {"AutoTokenizer": ["tokenization_plamo.Plamo3Tokenizer", None]} or
            any(sha256((path / name).read_bytes()).hexdigest() != digest for name, digest in expected.items())):
        raise ValueError("Unrecognized PLaMo model implementation")
    options = {"trust_remote_code": True} if "trust_remote_code" in signature(load).parameters else {}
    model, tokenizer, config = load(
        path,
        **options,
        tokenizer_config={"trust_remote_code": True, "local_files_only": True},
        return_config=True,
    )
    context_size = config.get("max_position_embeddings", 32768)
    sampler = make_sampler(temp=0)
    def infer(source):
        return translate(source, model, tokenizer, context_size, sampler)

    for line in sys.stdin:
        segments = json.loads(line)
        output = [translate_segment(source, infer) for source in segments]
        print(json.dumps(output if all(output) else None, ensure_ascii=False), flush=True)


if __name__ == "__main__":
    main()
