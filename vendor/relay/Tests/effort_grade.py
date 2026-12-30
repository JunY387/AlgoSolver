"""Grade an effort-bench run.

  python3 -I Tests/effort_grade.py prepare DIR   # run hidden code tests, format checks, write blind.md + key.json
  python3 -I Tests/effort_grade.py report DIR    # join grades.json with key.json and write summary.md

Generated code runs in a subprocess with a timeout and no network use expected.
"""
import json
import random
import re
import statistics
import subprocess
import sys
import tempfile
from pathlib import Path

HIDDEN = {
    "X1": """
R = ns['RateLimiter']
r = R(2, 10)
seq = [('a', 0, True), ('a', 1, True), ('a', 2, False), ('a', 5, False), ('b', 5, True), ('a', 10.5, True),
       ('a', 10.8, False), ('a', 11.5, True), ('b', 14, True), ('b', 14.5, False)]
for cid, t, want in seq:
    got = r.allow(cid, t)
    assert bool(got) == want, (cid, t, got, want)
r = R(1, 1)
assert r.allow('x', 0) and not r.allow('x', 0.5) and r.allow('x', 1.5)
""",
    "X2": """
f = ns['top_endpoints']
lines = [
    "2026-12-01T10:00:03Z GET /api/users 200 123ms",
    "2026-12-01T10:00:04Z GET /api/users?id=3 200 80ms",
    "2026-12-01T10:00:05Z POST /api/orders 201 200ms",
    "2026-12-01T10:00:06Z GET /api/orders 503 10ms",
    "2026-12-01T10:00:07Z GET /api/orders?page=2 500 12ms",
    "2026-12-01T10:00:08Z GET /api/items 404 5ms",
    "2026-12-01T10:00:09Z GET /api/items?q=a&b=c 200 7ms",
    "2026-12-01T10:00:10Z DELETE /api/carts 204 9ms",
    "2026-12-01T10:00:11Z GET /api/carts 200 9ms",
]
assert list(f(lines, 1)) == ['/api/carts'], f(lines, 1)
assert list(f(lines, 3)) == ['/api/carts', '/api/items', '/api/users'], f(lines, 3)
assert list(f(lines, 10)) == ['/api/carts', '/api/items', '/api/users', '/api/orders'], f(lines, 10)
assert list(f([], 2)) == []
""",
    "X3": """
f = ns['insert']
cases = [([[1, 3], [6, 9]], [2, 5], [[1, 5], [6, 9]]), ([], [1, 2], [[1, 2]]), ([[1, 5]], [2, 3], [[1, 5]]),
         ([[1, 2], [3, 4], [5, 6]], [0, 7], [[0, 7]]), ([[1, 2]], [2, 4], [[1, 2], [2, 4]]),
         ([[1, 2], [3, 5]], [2, 3], [[1, 2], [2, 3], [3, 5]]), ([[3, 5]], [1, 2], [[1, 2], [3, 5]]),
         ([[1, 2], [3, 5], [6, 7], [8, 10], [12, 16]], [4, 8], [[1, 2], [3, 8], [8, 10], [12, 16]])]
for intervals, new, want in cases:
    got = [list(x) for x in f([list(x) for x in intervals], list(new))]
    assert got == want, (intervals, new, got, want)
""",
    "X4": """
C = ns['TTLCache']
c = C(2, 10)
c.put(1, 1, 0); c.put(2, 2, 5)
assert c.get(1, 9) == 1
assert c.get(1, 10) == -1
c.put(3, 3, 11)
assert c.get(2, 11) == 2
c.put(4, 4, 12)
assert c.get(3, 12) == -1
assert c.get(2, 12) == 2 and c.get(4, 12) == 4
assert c.get(2, 15) == -1
c = C(2, 5)
c.put(1, 1, 0); c.put(2, 2, 1); assert c.get(1, 2) == 1
c.put(3, 3, 5.5)
assert c.get(2, 5.5) == 2 and c.get(3, 5.5) == 3 and c.get(1, 5.5) == -1
""",
    "X5": """
f = ns['largest_island']
assert f([]) == 0
assert f(["0"]) == 0
assert f(["11000", "11000", "00100", "00011"]) == 4
assert f(["101", "010", "101"]) == 1
assert f(["111", "101", "111"]) == 8
assert f(["1" * 1000 for _ in range(1000)]) == 1000000
""",
    "X6": """
f = ns['order']
assert list(f({'b': ['a'], 'c': ['a'], 'a': []})) == ['a', 'b', 'c']
assert list(f({'app': ['lib', 'cfg'], 'lib': ['cfg']})) == ['cfg', 'lib', 'app']
assert list(f({'d': [], 'c': [], 'b': ['d'], 'a': ['d']})) == ['c', 'd', 'a', 'b']
assert list(f({})) == []
for bad in [{'x': ['y'], 'y': ['x']}, {'a': ['a']}, {'a': ['b'], 'b': ['c'], 'c': ['a'], 'd': []}]:
    try:
        f(bad)
    except ValueError:
        pass
    else:
        raise AssertionError(('no ValueError', bad))
""",
    "X7": """
import random
f = ns['longest_twice']
def ref(s):
    best = ""
    for i in range(len(s)):
        for j in range(i, len(s) + 1):
            sub = s[i:j]
            if len(sub) > len(best) and all(sub.count(ch) <= 2 for ch in set(sub)):
                best = sub
    return best
for s in ["", "a", "aaa", "abcabcabc", "aabbaacc", "abacabad"]:
    assert f(s) == ref(s), (s, f(s), ref(s))
rng = random.Random(11)
for _ in range(300):
    s = "".join(rng.choice("abc") for _ in range(rng.randrange(13)))
    assert f(s) == ref(s), (s, f(s), ref(s))
""",
    "X8": """
import random
T = ns['TopK']
t = T()
t.update('b', 5); t.update('a', 5); t.update('c', 9)
assert list(t.top(2)) == ['c', 'a'], t.top(2)
t.update('c', 1)
assert list(t.top(3)) == ['a', 'b', 'c'], t.top(3)
assert list(t.top(10)) == ['a', 'b', 'c']
rng = random.Random(7)
t = T(); cur = {}
for step in range(2000):
    item = 'i' + str(rng.randrange(60)); score = rng.randrange(20)
    t.update(item, score); cur[item] = score
    if step % 50 == 0:
        k = rng.randrange(1, 15)
        want = [i for i, _ in sorted(cur.items(), key=lambda p: (-p[1], p[0]))][:k]
        assert list(t.top(k)) == want, (step, k, t.top(k), want)
""",
    "C1": """
f = ns['min_rooms']
cases = [([], 0), ([[0, 30], [5, 10], [15, 20]], 2), ([[7, 10], [2, 4]], 1), ([[1, 5], [5, 10]], 1),
         ([[1, 10], [2, 3], [3, 4], [4, 5]], 2), ([[1, 2], [1, 2], [1, 2]], 3), ([[5, 8], [6, 8], [8, 9]], 2),
         ([[1, 3], [2, 6], [8, 10], [9, 12], [3, 9]], 2)]
for arg, want in cases:
    got = f([list(x) for x in arg])
    assert got == want, (arg, got, want)
""",
    "C2": """
C = ns['LRUCache']
c = C(2); c.put(1, 1); c.put(2, 2); assert c.get(1) == 1; c.put(3, 3); assert c.get(2) == -1
c.put(4, 4); assert c.get(1) == -1; assert c.get(3) == 3; assert c.get(4) == 4
c = C(2); c.put(1, 1); c.put(2, 2); c.put(1, 10); c.put(3, 3); assert c.get(2) == -1; assert c.get(1) == 10
c = C(1); c.put(1, 1); c.put(2, 2); assert c.get(1) == -1; assert c.get(2) == 2
c = C(2); assert c.get(5) == -1; c.put(2, 1); c.put(1, 1); c.put(2, 3); c.put(4, 1); assert c.get(1) == -1; assert c.get(2) == 3
""",
    "C3": """
f = ns['decode_string']
cases = [("3[a]2[bc]", "aaabcbc"), ("3[a2[c]]", "accaccacc"), ("2[abc]3[cd]ef", "abcabccdcdcdef"),
         ("10[a]", "a" * 10), ("abc", "abc"), ("", ""), ("2[3[a]b]", "aaabaaab"), ("100[x]", "x" * 100),
         ("a2[b10[c]]d", "a" + ("b" + "c" * 10) * 2 + "d")]
for arg, want in cases:
    got = f(arg)
    assert got == want, (arg, got, want)
""",
    "H1": """
C = ns['LFUCache']
c = C(2); c.put(1, 1); c.put(2, 2); assert c.get(1) == 1; c.put(3, 3); assert c.get(2) == -1
assert c.get(3) == 3; c.put(4, 4); assert c.get(1) == -1; assert c.get(3) == 3; assert c.get(4) == 4
c = C(0); c.put(0, 0); assert c.get(0) == -1
c = C(2); c.put(1, 1); c.put(2, 2); c.put(1, 10); c.put(3, 3); assert c.get(2) == -1; assert c.get(1) == 10
c = C(3); c.put(1, 1); c.put(2, 2); c.put(3, 3); c.get(1); c.get(2); c.put(4, 4); assert c.get(3) == -1
c = C(2); c.put(2, 1); c.put(3, 2); assert c.get(3) == 2; assert c.get(2) == 1; c.put(4, 3); assert c.get(2) == 1; assert c.get(3) == -1; assert c.get(4) == 3
""",
    "H2": """
f = ns['is_match']
cases = [("aa", "a", False), ("aa", "a*", True), ("ab", ".*", True), ("aab", "c*a*b", True),
         ("mississippi", "mis*is*p*.", False), ("", "", True), ("", "a*", True), ("", ".", False),
         ("ab", ".*c", False), ("aaa", "a*a", True), ("aaa", "ab*a*c*a", True), ("a", "ab*", True),
         ("bbbba", ".*a*a", True), ("abcd", "d*", False)]
for s, p, want in cases:
    got = f(s, p)
    assert bool(got) == want, (s, p, got, want)
""",
    "H3": """
f = ns['median_sliding_window']
def close(a, b): return len(a) == len(b) and all(abs(float(x) - y) < 1e-6 for x, y in zip(a, b))
cases = [(([1, 3, -1, -3, 5, 3, 6, 7], 3), [1.0, -1.0, -1.0, 3.0, 5.0, 6.0]),
         (([1, 2, 3, 4, 2, 3, 1, 4, 2], 3), [2.0, 3.0, 3.0, 3.0, 2.0, 3.0, 2.0]),
         (([1, 4, 2, 3], 4), [2.5]), (([5], 1), [5.0]), (([2, 2, 2, 2], 2), [2.0, 2.0, 2.0]),
         (([2147483647, 2147483647], 2), [2147483647.0]), (([1, 2, 3, 4], 2), [1.5, 2.5, 3.5])]
for (nums, k), want in cases:
    got = f(list(nums), k)
    assert close(got, want), (nums, k, got, want)
import random
rng = random.Random(7); nums = [rng.randint(-50, 50) for _ in range(300)]
want = []
for i in range(len(nums) - 9):
    w = sorted(nums[i:i + 10]); want.append((w[4] + w[5]) / 2)
assert close(f(nums, 10), want)
""",
    "H4": """
f = ns['min_window']
cases = [("ADOBECODEBANC", "ABC", "BANC"), ("a", "a", "a"), ("a", "aa", ""), ("aa", "aa", "aa"),
         ("ab", "b", "b"), ("bba", "ab", "ba"), ("abc", "d", ""), ("cabwefgewcwaefgcf", "cae", "cwae"),
         ("aaflslflsldkalskaaa", "aaa", "aaa")]
for s, t, want in cases:
    got = f(s, t)
    assert got == want, (s, t, got, want)
""",
    "H5": """
f = ns['count_smaller']
cases = [([5, 2, 6, 1], [2, 1, 1, 0]), ([-1], [0]), ([-1, -1], [0, 0]), ([], []),
         ([2, 0, 1], [2, 0, 0]), ([1, 1, 1, 0], [1, 1, 1, 0])]
for arg, want in cases:
    got = f(list(arg))
    assert list(got) == want, (arg, got, want)
import random, time
rng = random.Random(3); nums = [rng.randint(-10**4, 10**4) for _ in range(100000)]
start = time.time(); got = f(list(nums)); spent = time.time() - start
small = nums[:2000]; brute = [sum(1 for y in small[i+1:] if y < x) for i, x in enumerate(small)]
assert list(f(list(small))) == brute
assert spent < 8, f"too slow: {spent:.1f}s for 100k"
""",
    "H6": """
f = ns['longest_valid']
cases = [("(()", 2), (")()())", 4), ("", 0), ("()(()", 2), ("()(())", 6), ("(()())", 6),
         ("))))", 0), ("(((((", 0), (")(((((()())()()))()(()))(", 22), ("()()", 4)]
for arg, want in cases:
    got = f(arg)
    assert got == want, (arg, got, want)
""",
}

# Key points for the concept questions, fixed before any answer was read.
KEYS = {
    "K1": "Correct: average/expected O(1), worst case O(n) from collisions (O(log n) with tree bins); resizing makes inserts amortized. Wrong: 'always O(1)'.",
    "K2": "Correct: usually yes; scale LR with batch size (linear rule for SGD, roughly sqrt for adaptive optimizers), use warmup, verify empirically; very large batches can hurt generalization. Wrong: 'no change needed' or an unqualified fixed law.",
    "K3": "Correct: no; x += 1 is several bytecodes (load, add, store), a thread switch can happen between them and lose updates; use a Lock or another atomic primitive. Wrong: 'yes, the GIL makes it safe'.",
    "K4": "Correct: asynchronous replication lag; a read routed to a replica right after a write to the primary misses it; fixes include read-your-writes routing to the primary, synchronous or semi-synchronous replication, session or causal tokens. Wrong: blames caching only.",
    "K5": "Correct: true end-to-end exactly-once is not achievable across a network; make it effectively once with an idempotency key sent to the payment provider, a dedupe record or unique constraint, at-least-once delivery with an idempotent consumer, transactional outbox, and reconciliation. Wrong: relying on the queue's exactly-once setting alone.",
}

FENCE = re.compile(r"```[^\n]*\n(.*?)```", re.S)


def load(directory):
    return [json.loads(line) for line in (directory / "results.jsonl").read_text().splitlines() if line.strip()]


def words(text):
    return len(re.findall(r"[A-Za-z0-9'’\[\]-]+", FENCE.sub(" ", text)))


def run_code(item_id, text):
    blocks = FENCE.findall(text)
    if not blocks:
        return {"code": "no_code_block"}
    source = "\n\n".join(blocks)
    harness = (
        "import sys, traceback\n"
        "ns = {'__name__': 'bench'}\n"
        "try:\n"
        f"    exec(compile({source!r}, 'answer', 'exec'), ns)\n"
        "except Exception:\n"
        "    print('MODULE_ERROR'); traceback.print_exc(); sys.exit(3)\n"
        "try:\n"
        + "\n".join("    " + line for line in HIDDEN[item_id].strip().splitlines())
        + "\nexcept Exception:\n"
        "    print('HIDDEN_FAIL'); traceback.print_exc(); sys.exit(4)\n"
        "print('PASS')\n"
    )
    with tempfile.TemporaryDirectory() as tmp:
        script = Path(tmp) / "check.py"
        script.write_text(harness)
        try:
            done = subprocess.run([sys.executable, "-I", str(script)], cwd=tmp, capture_output=True, text=True, timeout=20)
        except subprocess.TimeoutExpired:
            return {"code": "timeout"}
    status = {0: "pass", 3: "module_error", 4: "hidden_fail"}.get(done.returncode, f"exit_{done.returncode}")
    detail = (done.stdout + done.stderr).strip().splitlines()[-1:] if status != "pass" else []
    return {"code": status, "code_detail": detail[0][:300] if detail else ""}


def checks(row):
    text, cat = row["text"], row["category"]
    out = {"words": words(text), "ok": row["problem"] == "" and row["stop_reason"] == "end_turn"}
    if cat == "coding":
        out.update(run_code(row["id"], text))
    else:
        out["has_fence"] = "```" in text
        out["over_110_words"] = out["words"] > 110
        out["heading"] = bool(re.search(r"^\s*(#|\*\*[^*]+\*\*\s*$)", text, re.M))
    if cat == "interject":
        lines = [line for line in text.strip().splitlines() if line.strip()]
        out["three_lines"] = len(lines) == 3
        out["line1_words"] = words(lines[0]) if lines else 0
    if cat == "prepare":
        out["in_40_90"] = 40 <= out["words"] <= 90
    return out


def prepare(directory):
    rows = load(directory)
    for row in rows:
        row["auto"] = checks(row)
    (directory / "graded_auto.json").write_text(json.dumps(rows, ensure_ascii=False, indent=1))
    rng = random.Random(20261218)
    order = list(range(len(rows)))
    rng.shuffle(order)
    key, parts = {}, ["# Blind answers\n\nGrade each answer 1-5 for accuracy and 1-5 for naturalness. No effort labels.\n"]
    contexts = {
        "B2": "[Other] Can you walk me through the campus events app? / [Me] ...Redis cache with a ten-minute TTL, students still saw the old time. / [Other] So how did you fix it? / [Me] At first I just shortened the TTL. Actually, that didn't really fix it, so I switched to versioned cache keys...",
        "J1": "Group discussion: fine-tune a small model on forum posts vs retrieval over syllabus+forum; fine-tuning expensive, syllabus changes each term; [Me] two weeks to demo; worry about wrong deadline answers. Task: three lines (contribution <=26 words, recap, question).",
        "P1": "Preparation draft, 40-90 words, from the campus events story (Redis 10-minute TTL -> versioned keys, team of four, owned backend).",
        "P2": "Preparation draft, 40-90 words, from the course planner story (Swift/SwiftUI to learn native iOS, offline, topological sort).",
        "B1": "Library story: internship pipeline migration, found undocumented column, proposed phased plan with one-week parallel run, switched one week later, caught one mismatch.",
    }
    for n, index in enumerate(order, 1):
        row = rows[index]
        blind = f"A{n:02d}"
        key[blind] = {"id": row["id"], "effort": row["effort"]}
        parts.append(f"\n## {blind} · {row['id']} · {row['category']}\n\nQuestion: {row['question'] or '(interject)'}\n")
        if row["id"] in contexts:
            parts.append(f"Context: {contexts[row['id']]}\n")
        parts.append(f"\n{row['text'].strip() or '(empty: ' + (row['problem'] or row['stop_reason']) + ')'}\n")
    (directory / "blind.md").write_text("".join(parts))
    (directory / "key.json").write_text(json.dumps(key, indent=1))
    for row in rows:
        if row["category"] == "coding":
            print(row["id"], row["effort"], row["auto"]["code"], row["auto"].get("code_detail", ""))
    print(f"wrote blind.md with {len(rows)} answers")


def report(directory):
    rows = json.loads((directory / "graded_auto.json").read_text())
    key = json.loads((directory / "key.json").read_text())
    grades = json.loads((directory / "grades.json").read_text())
    by = {(row["id"], row["effort"]): row for row in rows}
    for blind, grade in grades.items():
        row = by[(key[blind]["id"], key[blind]["effort"])]
        row["accuracy"], row["natural"], row["note"] = grade["accuracy"], grade["natural"], grade.get("note", "")
    groups = {
        "实时题（技术、Applied AI、行为、追问、接一句）": ["technical", "applied-ai", "behavioral", "follow-up", "interject"],
        "代码题": ["coding"],
        "系统设计": ["design"],
        "提前备稿": ["prepare"],
        "概念陷阱题": ["concept"],
    }
    lines = ["# Effort bench summary\n"]
    for title, cats in groups.items():
        lines.append(f"\n## {title}\n\n| 档位 | 次数 | 首字中位 ms | 首字最慢 ms | 总耗时中位 ms | 最长停顿 ms | 输出 token 中位 | 花费合计 $ | 准确 均分 | 自然 均分 | 代码通过 | 异常 |\n|---|---|---|---|---|---|---|---|---|---|---|---|\n")
        for effort in ["low", "medium", "high"]:
            sel = [r for r in rows if r["category"] in cats and r["effort"] == effort]
            if not sel:
                continue
            first = [r["first_text_ms"] for r in sel if r["first_text_ms"] >= 0]
            acc = [r["accuracy"] for r in sel if "accuracy" in r]
            nat = [r["natural"] for r in sel if "natural" in r]
            code = [r["auto"].get("code") for r in sel if r["category"] == "coding"]
            bad = [f"{r['id']}:{r['problem'] or r['stop_reason']}" for r in sel if not r["auto"]["ok"]]
            lines.append(
                f"| {effort} | {len(sel)} | {statistics.median(first) if first else '-'} | {max(first) if first else '-'} | "
                f"{statistics.median([r['total_ms'] for r in sel])} | {max(r['max_gap_ms'] for r in sel)} | "
                f"{statistics.median([r['output_tokens'] for r in sel])} | {sum(r['cost_usd'] for r in sel):.3f} | "
                f"{statistics.mean(acc):.2f} | {statistics.mean(nat):.2f} | "
                f"{(str(code.count('pass')) + '/' + str(len(code))) if code else '-'} | {', '.join(bad) or '-'} |\n"
                if acc and nat else
                f"| {effort} | {len(sel)} | {statistics.median(first) if first else '-'} | - | - | - | - | - | - | - | - | - |\n"
            )
    lines.append(f"\n总花费 ≈ ${sum(r['cost_usd'] for r in rows):.3f}，共 {len(rows)} 次请求。\n")
    (directory / "summary.md").write_text("".join(lines))
    (directory / "graded.json").write_text(json.dumps(rows, ensure_ascii=False, indent=1))
    print("".join(lines))


if __name__ == "__main__":
    {"prepare": prepare, "report": report}[sys.argv[1]](Path(sys.argv[2]))
