"""Keep one local translation model loaded for sentence-by-sentence translation."""
import contextlib
import json
from inspect import signature
from pathlib import Path
import sys

from mlx_lm import generate, load
from mlx_lm.sample_utils import make_sampler


def plamo_code(code):
    return "zh-hans" if code == "zh" else code


def main():
    plamo = len(sys.argv) > 2 and sys.argv[2] in {"plamo08", "plamo2", "plamo8"}
    chat = len(sys.argv) > 2 and sys.argv[2].startswith("hf-")
    classify = chat and sys.argv[2] == "hf-classify"
    with contextlib.redirect_stdout(sys.stderr):
        options = {}
        if chat:
            options["tokenizer_config"] = {"trust_remote_code": False, "local_files_only": True}
        if plamo:
            options["tokenizer_config"] = {"trust_remote_code": True, "local_files_only": True}
            if "trust_remote_code" in signature(load).parameters:
                options["trust_remote_code"] = True
        model, tokenizer = load(Path(sys.argv[1]), **options)
    if not plamo and not chat:
        tokenizer.add_eos_token("<end_of_turn>")
    sampler = make_sampler(temp=0)
    for line in sys.stdin:
        try:
            item = json.loads(line)
            text = item["text"]
            if not isinstance(text, str) or not 0 < len(text) <= 4000:
                raise ValueError("Invalid input")
            if chat:
                task = ("Classify the topic. Return exactly one label: everyday (daily life), "
                        "specialist (technical, mathematical or medical), general (all other topics)."
                        if classify else
                        f"Translate the following from {item['source']} to {item['target']}. "
                        "Return only the translation. Preserve line breaks.")
                prompt = tokenizer.apply_chat_template(
                    [{"role": "user", "content": task + "\n\n" + text}],
                    add_generation_prompt=True, enable_thinking=False, tokenize=False)
            elif plamo:
                prompt = tokenizer.apply_chat_template(
                    [{"role": "user", "content": text}], tokenize=False, add_generation_prompt=True,
                    source_lang=plamo_code(item["source"]), target_lang=plamo_code(item["target"]),
                )
            else:
                message = [{"role": "user", "content": [{
                    "type": "text", "source_lang_code": item["source"],
                    "target_lang_code": item["target"], "text": text,
                }]}]
                prompt = tokenizer.apply_chat_template(message, add_generation_prompt=True, tokenize=False)
            with contextlib.redirect_stdout(sys.stderr):
                budget = 1536 if item.get("document") else min(768, max(160, len(text)))
                result = generate(model, tokenizer, prompt=prompt, max_tokens=12 if classify else budget, sampler=sampler)
            result = result.split("<end_of_turn>", 1)[0].strip()
            if classify:
                result = result.lower().strip(". ")
                if result not in {"everyday", "general", "specialist"}:
                    raise ValueError("Invalid label")
            elif chat and ("<think>" in result or "</think>" in result):
                raise ValueError("Unexpected reasoning")
            print(json.dumps({"text": result} if result else {"error": "empty"}), flush=True)
        except (KeyError, TypeError, ValueError, RuntimeError) as error:
            print(json.dumps({"error": type(error).__name__}), flush=True)


if __name__ == "__main__":
    main()
