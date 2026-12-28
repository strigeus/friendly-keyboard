"""prepare_model.py MODEL_DIR OUT: makes an uncompressed copy of a Gemma model in MLX format; training is about twice as fast with it.
Use a model whose license allows this."""
import sys, os, shutil
from pathlib import Path
import mlx.core as mx
from mlx_lm import load
from mlx_lm.utils import dequantize_model, save_model, save_config
import json
src = Path(sys.argv[1]); out = Path(sys.argv[2]); out.mkdir(parents=True, exist_ok=True)
m, _ = load(str(src)); m = dequantize_model(m); m.set_dtype(mx.bfloat16); save_model(out, m)
c = json.load(open(src / 'config.json')); c.pop('quantization', None); c.pop('quantization_config', None); save_config(c, out / 'config.json')
for f in ('tokenizer.json', 'tokenizer_config.json', 'chat_template.jinja'): shutil.copy(src / f, out)
