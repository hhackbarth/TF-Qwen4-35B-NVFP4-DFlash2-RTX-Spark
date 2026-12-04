"""greedy-check.py LABEL OUT.jsonl [URL]: are greedy replies token-identical across draft modes, and alone vs. together?

Seven prompts (code, maths, factual, translation, essay, ~2.3k and ~15k-token summarisation) run greedy one by one,
then all seven at once. tensorfold.token_sha256 hashes the generated token ids. Run it once per server mode
(serve.ps1 start -Mode dflash2 | mtp | plain) with LABEL naming the mode, then compare the hashes."""
import json, sys, time, urllib.request, inspect, textwrap, argparse, threading
mode, out = sys.argv[1], sys.argv[2]  # mode: a label only
URL = sys.argv[3] if len(sys.argv) > 3 else "http://127.0.0.1:8000"
P = {"code": "Write a Rust function that reverses a singly linked list in place, with tests.",
     "maths": "Solve step by step: a train leaves at 9:40 at 84 km/h, a second one leaves the same station at 10:05 at 112 km/h on the same track. When and where does the second catch up?",
     "factual": "Explain how the Haber-Bosch process works and why it mattered for the 20th century.",
     "translation": "Translate into German, keeping the tone: 'The committee, having weighed every objection, reluctantly agreed that the bridge would have to wait another year.'",
     "essay": "Write a 300-word essay on why public libraries matter.",
     "summary2k": "Summarise what this Python module does in five bullet points.\n\n" + inspect.getsource(textwrap)[:9000],
     "long16k": "Summarise what this Python module does in five bullet points.\n\n" + inspect.getsource(argparse)[:70000]}

def chat(text):
    b = {"messages": [{"role": "user", "content": text}], "max_tokens": 600, "temperature": 0}
    req = urllib.request.Request(URL + "/v1/chat/completions", json.dumps(b).encode(), {"Content-Type": "application/json"})
    with urllib.request.urlopen(req, timeout=3600) as r:
        return json.loads(r.read())

def row(name, phase, r):
    tf, sp, u = r.get("tensorfold", {}), r.get("speculative") or {}, r.get("usage", {})
    return {"mode": mode, "phase": phase, "prompt": name, "prompt_tokens": u.get("prompt_tokens"),
            "completion_tokens": u.get("completion_tokens"), "token_sha256": tf.get("token_sha256"),
            "drafts": tf.get("drafts"), "tokens_per_round": sp.get("tokens_per_round"),
            "decode_tok_s": round(tf.get("tokens_per_second", 0), 2),
            "head": (r["choices"][0]["message"].get("content") or r["choices"][0]["message"].get("reasoning_content") or "")[:80]}

chat("Say hi.")  # the kernels' first launches
rows = [row(n, "solo", chat(t)) for n, t in P.items()]
res = {}
th = [threading.Thread(target=lambda n=n, t=t: res.__setitem__(n, chat(t))) for n, t in P.items()]
t0 = time.perf_counter()
for t in th: t.start()
for t in th: t.join()
wall = time.perf_counter() - t0
rows += [row(n, "concurrent", res[n]) for n in P]
with open(out, "w", encoding="utf-8", newline="\n") as f:
    for r in rows: f.write(json.dumps(r, ensure_ascii=False) + "\n")
solo = {r["prompt"]: r["token_sha256"] for r in rows if r["phase"] == "solo"}
for r in rows:
    print(f'{r["phase"]:10} {r["prompt"]:12} {r["completion_tokens"]:4} tok  {r["token_sha256"][:12]}  '
          f'{"same as solo" if r["phase"] == "concurrent" and solo[r["prompt"]] == r["token_sha256"] else ("DIFFERS" if r["phase"] == "concurrent" else "")}'
          f'  {r["tokens_per_round"] or "-"} tok/round  {r["decode_tok_s"]} tok/s')
print(f"concurrent: 7 requests in {wall:.1f} s, {sum(r['completion_tokens'] for r in rows if r['phase'] == 'concurrent') / wall:.0f} tok/s total")
