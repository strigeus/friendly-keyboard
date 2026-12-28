"""Turns the FluidVoice history (read only) into training text. Everything stays on this Mac.
Usage: prepare.py OUT_DIR [--all]   (--all: no held-back test part)"""
import sqlite3, json, os, re, sys, random
DB = os.path.expanduser('~/Library/Application Support/FluidVoice/TranscriptionHistory.sqlite3')
SKIP = re.compile(r'(?i)password|passcode|lösenord|\bpin(-?kod)?\b|\d[\d \-]{8,}\d|\S+@\S+\.\w+')

def entries():
    c = sqlite3.connect(f'file:{DB}?mode=ro', uri=True)
    rows = [json.loads(p) for (p,) in c.execute('select payload from history')]
    rows.sort(key=lambda r: r['timestamp'])
    seen, out = {}, []
    for r in rows:
        t = re.sub(r'\s+', ' ', r['processedText']).strip()
        words = t.split()
        if not t or SKIP.search(t): continue
        # Speech recognition sometimes loops on one word.
        if len(words) >= 6 and len(set(w.lower() for w in words)) < len(words) * 0.35: continue
        seen[t] = seen.get(t, 0) + 1
        if len(words) > 3 and seen[t] > 3 or seen[t] > 60: continue
        out.append((r['timestamp'], r['appName'], t))
    return out

def documents(rows, gap=600, limit=1200):
    """Joins dictations made shortly after each other in the same app, so the model learns to use context."""
    docs, cur, last = [], '', None
    for ts, app, t in rows:
        if last and cur and app == last[1] and ts - last[0] < gap and len(cur) + len(t) < limit: cur += ' ' + t
        else:
            if cur: docs.append(cur)
            cur = t
        last = (ts, app)
    return docs + [cur]

if __name__ == '__main__':
    out, rows = sys.argv[1], entries()
    os.makedirs(out, mode=0o700, exist_ok=True)
    n = len(rows)
    a, b = (n - 600, n) if '--all' in sys.argv else (int(n * .90), int(n * .93))
    parts = {'train': documents(rows[:a]), 'valid': documents(rows[a:b]), 'test': documents(rows[b:] or rows[-10:])}
    random.seed(1); random.shuffle(parts['train'])
    for k, d in parts.items():
        with open(f'{out}/{k}.jsonl', 'w') as f:
            for x in d: f.write(json.dumps({'text': x}, ensure_ascii=False) + '\n')
        print(k, len(d), 'texts', sum(len(x.split()) for x in d), 'words')
