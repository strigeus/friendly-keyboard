"""build_model.py BASE ADAPTER_DIR CHECKPOINT OUT: merges the training result into the model and packs it to 8 bits."""
import sys, shutil, tempfile, json
from pathlib import Path
import mlx.core as mx
from mlx_lm import load
from mlx_lm.utils import quantize_model, save_model, save_config
from mlx.utils import tree_unflatten
base, adapters, checkpoint, out = map(Path, sys.argv[1:5])
with tempfile.TemporaryDirectory() as d:
    shutil.copy(adapters / 'adapter_config.json', d); shutil.copy(checkpoint, Path(d) / 'adapters.safetensors')
    m, _ = load(str(base), adapter_path=d)
    m.update_modules(tree_unflatten([(n, x.fuse()) for n, x in m.named_modules() if hasattr(x, 'fuse')])); mx.eval(m.parameters())
c = json.load(open(base / 'config.json'))
m, c = quantize_model(m, c, group_size=64, bits=8)
out.mkdir(parents=True, exist_ok=True); save_model(out, m); save_config(c, out / 'config.json')
for f in ('tokenizer.json', 'tokenizer_config.json', 'chat_template.jinja'): shutil.copy(base / f, out)
