"""Scores suggestions on held-back text.
  evaluate.py cases TEXTS.jsonl OUT.jsonl [N]     picks random positions
  evaluate.py score CASES.jsonl ANSWERS.jsonl...  compares the output of `--bench`"""
import json, random, re, sys
norm = lambda w: re.sub(r"[^\w'-]", '', w.lower().replace('’', "'")).strip("'-")

if sys.argv[1] == 'cases':
    random.seed(7); docs = [json.loads(l)['text'] for l in open(sys.argv[2])]; n = int(sys.argv[4]) if len(sys.argv) > 4 else 400
    spots = [(d, m) for d in docs for m in re.finditer(r"(?<!\S)[^\W\d_][\w'’-]*", d)]
    with open(sys.argv[3], 'w') as f:
        for k, (d, m) in enumerate(random.sample(spots, n)):
            w = m.group()
            for typed in (0, 1, 2):
                if typed < len(w): f.write(json.dumps({'i': f'{k}/{typed}', 'text': d[:m.start()], 'prefix': w[:typed], 'answer': w, 'following': d[m.start():m.start() + 200]}, ensure_ascii=False) + '\n')
else:
    cases = {(c := json.loads(l))['i']: c for l in open(sys.argv[2])}
    for file in sys.argv[3:]:
        stat = {t: [0] * 6 for t in (0, 1, 2)}; phrases = right = saved = 0; ms = []; shown = []
        for l in open(file):
            a = json.loads(l); c = cases[a['i']]; t = int(a['i'].split('/')[1]); ms.append(a['ms'])
            single = [norm(x) for x in a['out'] if ' ' not in x]; w = norm(c['answer']); s = stat[t]; s[0] += 1
            for j, k in enumerate((1, 3, 5, 8, 12)): s[j + 1] += w in single[:k]
            for x in a['out']:
                if ' ' in x:
                    phrases += 1; p = [norm(y) for y in x.split()]; ok = [norm(y) for y in c['following'].split()][:len(p)] == p
                    right += ok; shown.append(len(p))
        ms.sort(); print(file.split('/')[-1])
        for t, s in stat.items(): print(f'  {t} letters typed: ' + '  '.join(f'top{k} {100 * v / max(1, s[0]):.0f}%' for k, v in zip((1, 3, 5, 8, 12), s[1:])), f'(n={s[0]})')
        print(f'  phrases shown {phrases}, right {right}, mean length {sum(shown) / max(1, len(shown)):.1f}; time median {ms[len(ms) // 2]} ms, 95% {ms[int(len(ms) * .95)]} ms')
