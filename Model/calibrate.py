"""calibrate.py MODEL TEXTS.jsonl LETTERS SECONDS [OUT]: how often are phrases right, for different levels of certainty?
Scans the text quickly for places where the next word looks predictable, then makes real predictions there."""
import sys, json, random, re, time
import numpy as np, mlx.core as mx
import predict
norm = lambda w: re.sub(r"[^\w'-]", '', w.lower().replace('’', "'")).strip("'-")
predict.PHRASE_CERTAINTY = 0.6
p = predict.Predictor(sys.argv[1]); docs = [json.loads(l)['text'] for l in open(sys.argv[2])]
typed, seconds = int(sys.argv[3]), float(sys.argv[4]); random.seed(3 + typed); random.shuffle(docs)
found, looked, tried, began = [], 0, 0, time.time()
for d in docs:
    if time.time() - began > seconds: break
    spots = [m for m in re.finditer(r"(?<=\s)[^\W\d_][\w'’-]*", d[:1500]) if len(m.group()) > typed]
    if not spots: continue
    looked += len(spots)
    ids = [2] + p.encode(d[:1500]); out = p.logp(p.model(mx.array([ids]))[0])
    ends, text = {}, ''
    for k, i in enumerate(ids[1:]): text += p.strings[i]; ends[len(text)] = k + 1
    for m in spots:
        k = ends.get(m.start() - 1)
        if k is None: continue
        key = predict.fold(' ' + m.group()[:typed]); lo, hi = predict.bisect.bisect_left(p.keys, key), predict.bisect.bisect_right(p.keys, key + '\uffff')
        q = np.exp(np.array(out[k])[p.ids[lo:hi]])
        if not len(q) or q.max() < 0.45 * (q.sum() if typed else 1): continue
        tried += 1; w = p.predict(d[:m.start()], m.group()[:typed])[1]
        if w: a = [norm(x) for x in w[0].split()]; found.append((w[1], [norm(x) for x in d[m.start():].split()][:len(a)] == a, len(a)))
print(f'{typed} letters typed, {looked} words, {tried} tried')
for c in (.6, .7, .75, .8, .85, .9, .93, .96):
    x = [f for f in found if f[0] >= c]
    if x: print(f'certainty {c:.2f}: shown at {100*len(x)/looked:4.1f}%, right {sum(f[1] for f in x)} of {len(x)} = {100*sum(f[1] for f in x)/len(x):.0f}%, {sum(f[2] for f in x)/len(x):.1f} words')
