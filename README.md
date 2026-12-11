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

## License

Apache-2.0, see [LICENSE](LICENSE). The GGUF kernels include MIT-licensed material from
llama.cpp, see [THIRD_PARTY_NOTICES](THIRD_PARTY_NOTICES). Model weights keep their own licenses.
