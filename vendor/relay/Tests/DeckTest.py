"""Run only the checked-in examples. Do not execute model output or user records."""
from pathlib import Path
from itertools import product
import json
import math
import re

cards = json.loads(Path("Resources/Cards.json").read_text(encoding="utf-8"))
code = {card["id"]: re.search(r"```python\n(.*?)\n```", card["answer"], re.S)[1]
        for card in cards if card["kind"] == "Coding"}
assert set(code) == {"two-sum","substring","intervals","parentheses","binary","top-k","cosine","softmax","reverse"}
ns = {}
for name, source in code.items():
    exec(compile(source, name, "exec"), ns)

checks = 0
for n in range(6):
    for seq in product(range(3), repeat=n):
        for k in range(-1, 6):
            ans = ns["two_sum"](seq, k)
            valid = {(i,j) for i in range(n) for j in range(i+1,n) if seq[i]+seq[j]==k}
            assert tuple(ans) in valid if valid else ans == []
            sorted_seq = sorted(seq)
            assert ns["search"](sorted_seq, k) == (sorted_seq.index(k) if k in sorted_seq else -1)
            checks += 2
        s = "".join(map(str,seq))
        longest = max(j-i for i in range(n+1) for j in range(i,n+1) if len(set(s[i:j]))==j-i)
        assert ns["longest_unique"](s) == longest
        counts = {i: seq.count(i) for i in set(seq)}
        top = ns["top_k"](seq,2)
        assert sorted([counts[x] for x in top], reverse=True) == sorted(counts.values(), reverse=True)[:2]
        checks += 2
assert ns["merge"]([[5,8],[3,4],[2,4],[1,2]]) == [[1,4],[5,8]]
assert ns["merge"]([]) == []
for s, expected in [("", True), ("([{}])", True), ("(]",False), ("a",False), ("(",False),(")",False)]:
    assert ns["valid"](s) is expected
assert math.isclose(ns["cosine"]([1,1],[-2,-2]),-1)
assert ns["cosine"]([1,0],[0,1]) == 0
assert ns["softmax"]([1000,1000]) == [0.5,0.5]
assert ns["softmax"]([5000,-5000]) == [1,0]
for fn, args in [("cosine",([0],[1])),("cosine",([0,1],[1])),("softmax",([],))]:
    try:
        ns[fn](*args)
    except ValueError:
        continue
    raise AssertionError(fn)
original = [1,"str",None]
assert ns["reverse_list"](original) == [None,"str",1]
assert original == [1,"str",None]
assert ns["reverse_list"]([]) == []
print(f"PASS {len(code)} coding examples, {checks+18} cases")
