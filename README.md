# splash-legacy

Based on [paperniuk/splash](https://github.com/paperniuk/splash) (branch `apple7-m1-1.8.0`),
an M1/M2 fork of [incoai/splash](https://github.com/incoai/splash).

Goal: run on an M1 Max under macOS 14, built with the Command Line Tools only (no Xcode).

Status: work in progress.

## Build

Needs the Command Line Tools (`xcode-select --install`) and Python 3.12-3.14.

```sh
make kernel-check   # what the system's Metal compiler takes: language probes, then every kernel source
make -j8            # build/splash and build/kernels; WERROR= keeps warnings as warnings
```

No metallib is built: the engine compiles `build/kernels` with the system's Metal compiler when it
starts (`runtime/metal/SourceLibrary.hpp`). A source that does not compile is logged next to it
(`build/kernels/**/*.log`), and only its kernels are missing. Kernels that need MPP (Metal 4) are
left out below macOS 26; Apple7/8 run their simdgroup-matrix counterparts.

## Run a local GGUF

```sh
./splash serve --model OWNER/REPO:VARIANT --model-dir /path/to/model.gguf \
    --draft-model /path/to/DFlash2-draft-dir --language-only
```

`--model` is only the ID the API reports. The draft is the family's DFlash2 draft (`incoai/<family>-DFlash2`),
from the Hugging Face cache or a local directory (safetensors). The first `serve` creates `.venv` and
installs `install/requirements.txt` into it with pip, unless `SPLASH_PYTHON=python` names a Python of your own
(3.10 or later) that already has those packages: then nothing is installed.

## Results so far

M1 Max, 24-core GPU, 32 GB (a Docker VM beside it), macOS 14, [`Qwen4-35B-A3B-GSQ-RCO-IQ3_XXS`](https://huggingface.co/ISTA-DASLab/Qwen4-35B-A3B-GSQ-RCO-GGUF) with
`incoai/Qwen4-35B-A3B-DFlash2` as the draft, KV cache int8, the defaults otherwise. Six sequential requests
of one short prompt, temperature 0, 400 tokens, thinking off:

| Request | 1 | 2 | 3 | 4 | 5 | 6 |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Decode tok/s | 90.3 | 77.0 | 96.3 | 93.6 | 76.9 | 89.7 |
| Tokens per cycle | 5.3 | 4.2 | 5.4 | 5.4 | 5.3 | 5.3 |

- The fork's own figure, on a 32-core M1 Max with 64 GB (1.7.0-m1, UD-Q4_K_M), is 125 tok/s; scaled to
  24 cores that is about 94, which the requests above reach.
- Request 2 kept fewer draft tokens per cycle. Request 5 kept as many, but its cycles took about 69 ms
  instead of about 56. During the run, `vm_stat` showed about 17 GB going in and out of wired memory,
  most likely the engine's buffers: macOS 14 has no residency sets (macOS 15) to keep them wired, and
  little memory was left free beside the Docker VM.
- No pages were swapped in while it generated.
- With thinking on and short answers, the draft kept 2.6–3.1 tokens per cycle: 51–59 tok/s.
- Not measured yet: two requests at once (they need `--max-context 196593` or less on 32 GB), prefill,
  long contexts, `--kv-format nvfp4`.

## License

Apache-2.0, see [LICENSE](LICENSE). The GGUF kernels include MIT-licensed material from
llama.cpp, see [THIRD_PARTY_NOTICES](THIRD_PARTY_NOTICES). Model weights keep their own licenses.
