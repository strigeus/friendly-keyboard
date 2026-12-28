"""Word prediction with a language model that runs on this Mac.

Reads one JSON request per line: {"id", "text" (up to the word being typed), "prefix", "extra" (spelling guesses), "n"}
Answers one line:                {"id", "words": [[word, probability], ...], "phrase": [text, probability] or null, "ms"}
"""
import sys, json, time, os, copy, bisect, unicodedata
import numpy as np
import mlx.core as mx
from mlx_lm import load
from mlx_lm.models.cache import KVCache

PHRASE_CERTAINTY = 0.90     # right about 9 times in 10 on held-back text, see calibrate.py
NEAR = 0.008                # chance of hitting one particular neighbor instead of the key itself
TYPO = 0.004                # chance that a typed prefix is really a misspelling of a given word
CONTEXT = 420               # tokens of preceding text

def fold(s):
    s = s.lower().replace('’', "'")
    return ''.join(c for c in unicodedata.normalize('NFD', s) if not unicodedata.combining(c))
def is_word(s): return bool(s) and all(c.isalnum() or c in "'’-" for c in s)

class Predictor:
    def __init__(self, path):
        self.model, self.tok = load(path)
        t = self.tok._tokenizer
        size = len(t)
        self.strings = [(x or '').replace('▁', ' ') for x in t.convert_ids_to_tokens(list(range(size)))]
        special = set(t.all_special_ids)
        bad = lambda i, s: i in special or not s or (s.startswith('<') and s.endswith('>'))
        ok = [(fold(s), i) for i, s in enumerate(self.strings) if not bad(i, s) and (s == ' ' or is_word(s[1:] if s[0] == ' ' else s))]
        ok.sort()
        self.keys = [k for k, _ in ok]; self.ids = np.array([i for _, i in ok])
        cont = np.zeros(self.vocab(), np.float32)
        for i, s in enumerate(self.strings):
            if not bad(i, s) and is_word(s[0]) and i < len(cont): cont[i] = 1
        self.cont = mx.array(cont); self.cont_ids = np.nonzero(cont)[0]
        self.context, self.cache, self.last = [], None, None
        mx.set_cache_limit(256 << 20)
        self.predict('Hej', '')

    def vocab(self):
        out = self.model(mx.array([[2]])); return out.shape[-1]
    def logp(self, x):
        x = x.astype(mx.float32); return x - mx.logsumexp(x, -1, keepdims=True)
    def encode(self, s): return self.tok.encode(s, add_special_tokens=False) if s else []

    def read(self, text):
        """Feeds the preceding text, reusing what was already read."""
        ids = self.encode(text)
        if len(ids) > CONTEXT or len(text) > 1900:
            # Old text falls away at the front all the time. Starting where the last reading started means only the new words are read.
            head, start = self.context[1:13], None
            if len(head) == 12: start = next((k for k in range(len(ids) - 11) if ids[k] == head[0] and ids[k:k + 12] == head), None)
            ids = ids[start:] if start is not None and len(ids) - start <= CONTEXT else ids[-(CONTEXT - 120):]
        ids = [2] + ids
        same = 0
        for a, b in zip(ids, self.context):
            if a != b: break
            same += 1
        if same == len(ids) == len(self.context) and self.last is not None: return self.last
        same = min(same, len(ids) - 1)
        if self.cache is None: self.cache = [KVCache() for _ in self.model.make_cache()]; same = 0
        for c in self.cache: c.trim(c.offset - same)
        out = self.model(mx.array([ids[same:]]), cache=self.cache)
        self.last = self.logp(out[0, -1]); mx.eval(self.last)
        self.context = ids
        return self.last

    def branch(self, cache, rows):
        """A copy of the cache with one line per guess."""
        new = []
        for c in cache:
            k = KVCache(); n = c.offset
            if c.keys is not None:
                r = mx.array(rows); k.keys = c.keys[r][:, :, :n]; k.values = c.values[r][:, :, :n]; k.offset = n
            new.append(k)
        return new

    @staticmethod
    def match(s, want):
        """How well text s agrees with what was typed: 1 exact, less for other accents or capitals, 0 if it disagrees."""
        w = 1.0
        for a, b in zip(s, want):
            if a == b or (a in "'’" and b in "'’"): continue
            if a.lower() == b.lower(): w *= 0.5
            elif fold(a) == b.lower(): w *= 0.15
            else: return 0.0
        return w

    @staticmethod
    def near_misses(prefix, near):
        """What may have been meant if one click landed on a neighboring key, or one key was clicked twice."""
        out = {}
        if len(prefix) < 2: return out
        for i, c in enumerate(prefix):
            for o in near.get(c.lower(), ''): out[prefix[:i] + (o.upper() if c.isupper() else o) + prefix[i + 1:]] = NEAR
            if i and c.lower() == prefix[i - 1].lower(): out[prefix[:i] + prefix[i + 1:]] = NEAR
        return out

    def predict(self, text, prefix, extra=(), n=12, phrase=True, near=None):
        lead = ' ' if text.endswith(' ') else ''
        base = text[:-1] if lead else text
        want = lead + prefix
        first = np.array(self.read(base))
        beams = []          # (text, probability, agreement, token, parent row)
        wants = {want: 1.0}
        def agree(s):
            """Best agreement with anything that may have been meant, and whether all of that is covered."""
            best, whole = 0.0, 0.0
            for w, weight in wants.items():
                a = self.match(s, w) * weight
                if a > best: best = a
                if a > whole and len(s) >= len(w): whole = a
            return best, whole
        def grow(logp, sofar, p, row, limit, floor=0.0):
            out, seen = [], set()
            for w, weight in wants.items():
                if len(wants) > 1 and not self.match(sofar, w): continue
                for b in grow_one(logp, sofar, p, row, limit if weight == 1 else 6, floor / weight, w):
                    if b[0] not in seen: seen.add(b[0]); out.append(b)
                if len(sofar) >= len(w): break          # nothing left to match: the same for all
            return out
        def grow_one(logp, sofar, p, row, limit, floor, want):
            rest = want[len(sofar):]
            if rest:
                key = fold(rest)
                lo, hi = bisect.bisect_left(self.keys, key), bisect.bisect_right(self.keys, key + '\uffff')
                ids = [self.ids[lo:hi]]
                for k in range(1, len(key)):           # tokens that cover only part of what was typed
                    a = bisect.bisect_left(self.keys, key[:k]); b = bisect.bisect_right(self.keys, key[:k])
                    ids.append(self.ids[a:b])
                ids = np.concatenate(ids); q = logp[ids]
            else: ids = self.cont_ids; q = logp[ids]
            # Dropping the hopeless ones first is much quicker than sorting the whole vocabulary.
            if floor > 0: keep = np.flatnonzero(q > np.log(floor / p)); ids = ids[keep]; q = q[keep]
            if not len(ids): return []
            m = min(limit, len(ids)); top = ids[np.argpartition(-q, m - 1)[:m]]
            out = []
            for i in top:
                s = sofar + self.strings[i]; a = agree(s)[0]
                if a and s.count(' ') <= 1: out.append((s, p * float(np.exp(logp[i])), a, int(i), row))
            return out
        beams = grow(first, '', 1.0, 0, 56)
        if near and prefix and sum(b[1] * b[2] for b in beams if len(b[0]) >= len(want)) < 0.2:       # what was typed is not clearly right
            wants.update({lead + k: v for k, v in self.near_misses(prefix, near).items()})
            if len(wants) > 1: beams = grow(first, '', 1.0, 0, 56)
        beams = sorted(beams, key=lambda b: -b[1] * b[2])[:24]
        beams = [b for b in beams if b[1] * b[2] > 0.003 * beams[0][1] * beams[0][2]]
        words, start, cache, done = {}, {}, self.cache, []
        for depth in range(6):
            if not beams: break
            c = self.branch(cache, [b[4] for b in beams])
            out = self.logp(self.model(mx.array([[b[3]] for b in beams]), cache=c)[:, -1])
            more = (mx.exp(out) * self.cont).sum(-1); mx.eval(out, more)
            more, lp = np.array(more), np.array(out)
            nxt, open_ = [], []
            for r, (s, p, a, tok, _) in enumerate(beams):
                w = s.strip()
                whole = agree(s)[1]
                if whole and w:
                    a = whole; q = p * a * max(0.0, 1 - float(more[r]))
                    if q > words.get(w, 0): start[w] = (c, r, lp[r], p, a)
                    words[w] = words.get(w, 0) + q
                if not whole or whole < a or more[r] > 0.02: open_.append((r, s, p))
            floor = max(words.values(), default=0) * 0.004
            for r, s, p in open_:
                if p > floor: nxt += grow(lp[r], s, p, r, 4 if agree(s)[1] else 24, max(floor, p * 1e-6))
            beams = sorted((b for b in nxt if b[1] * b[2] > floor), key=lambda b: -b[1] * b[2])[:12 if depth == 0 else 8]
            if sum(b[1] * b[2] for b in beams) < 0.02 * sum(words.values()): break      # nothing left that could matter
            cache = c
        total = self.fit = sum(words.values())
        extra = [w for w in dict.fromkeys(extra) if w not in words and is_word(w)][:10]
        if extra:
            for w, p in zip(extra, self.score([lead + w for w in extra])): words[w] = p * TYPO
        # The same word with and without a capital is one suggestion.
        merged = {}
        for w, p in sorted(words.items(), key=lambda x: -x[1]):
            k = w.lower().replace('’', "'")
            if k in merged: merged[k][1] += p
            else: merged[k] = [w, p]
        scale = 1 / max(1e-12, sum(p for _, p in merged.values()) if prefix else max(1.0, total))
        ranked = [[w, p * scale] for w, p in sorted(merged.values(), key=lambda x: -x[1])[:n]]
        best = None
        if phrase and ranked and ranked[0][0] in start and ranked[0][1] >= PHRASE_CERTAINTY: best = self.extend(ranked[0], start[ranked[0][0]])
        return ranked, best

    def score(self, items):
        toks = [self.encode(w) for w in items]; longest = max(map(len, toks))
        p = [float(self.last[t[0]].item()) for t in toks]
        c = self.branch(self.cache, [0] * len(toks))
        out = self.logp(self.model(mx.array([t + [0] * (longest - len(t)) for t in toks]), cache=c)); more = (mx.exp(out) * self.cont).sum(-1); mx.eval(out, more)
        for i, t in enumerate(toks):
            for k in range(1, len(t)): p[i] += float(out[i, k - 1, t[k]].item())
        return [float(np.exp(v)) * max(0.0, 1 - float(more[i, len(t) - 1].item())) for i, (v, t) in enumerate(zip(p, toks))]

    def extend(self, word, state):
        """Follows the most likely continuation while the whole phrase stays nearly certain."""
        cache, row, lp, _, _ = state
        text, p = word[0], word[1]
        c, best = self.branch(cache, [row]), None
        for _ in range(16):
            i = int(lp.argmax()); s = self.strings[i]; p *= float(np.exp(lp[i]))
            if p < PHRASE_CERTAINTY or not is_word(s[1:] if s[0] == ' ' else s): break
            text += s
            out = self.logp(self.model(mx.array([[i]]), cache=c)[0, -1]); more = (mx.exp(out) * self.cont).sum(); mx.eval(out, more)
            lp = np.array(out)
            whole = p * (1 - float(more.item()))
            if ' ' in text and whole >= PHRASE_CERTAINTY: best = [text, whole]
        return best

def main():
    answers = os.fdopen(os.dup(1), 'w'); os.dup2(2, 1)          # keep library messages out of the answers
    p = Predictor(sys.argv[1])
    print(json.dumps({'ready': True}), file=answers, flush=True)
    for line in sys.stdin:
        r = json.loads(line); t = time.time()
        try: words, phrase = p.predict(r['text'], r.get('prefix', ''), r.get('extra', []), r.get('n', 12), near=r.get('near'))
        except Exception as e:
            words, phrase = [], None; p.context, p.cache, p.last = [], None, None
            print('prediction failed:', type(e).__name__, file=sys.stderr)      # never the text itself
        print(json.dumps({'id': r['id'], 'words': words, 'phrase': phrase, 'fit': getattr(p, 'fit', 1), 'ms': round((time.time() - t) * 1000)}, ensure_ascii=False), file=answers, flush=True)

if __name__ == '__main__': main()
