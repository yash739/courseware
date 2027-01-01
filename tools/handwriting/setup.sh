#!/bin/bash
# One-time setup for reading pages: a private Python, mlx-vlm, the GLM-OCR and PP-DocLayoutV3 models, and Pandoc (about 2.8 GB), all in this folder.
set -e; cd "$(dirname "$0")"; export UV_PYTHON_INSTALL_DIR="$PWD/python" UV_CACHE_DIR="$(mktemp -d)" HF_HOME="$PWD/models"
echo "status Installing the reader"; /usr/bin/python3 -m venv .uv; .uv/bin/pip -q install uv >/dev/null 2>&1
.uv/bin/uv venv -q --python 3.12 --python-preference only-managed env; .uv/bin/uv pip install -q --python env/bin/python "mlx-vlm==0.8.6" pillow pypdfium2 opencv-python-headless
echo "status Downloading the open-source models (1.8 GB)"; env/bin/python -c "from huggingface_hub import snapshot_download as d; d('HashNuke/pp-doclayout-v3-mlx'); d('mlx-community/GLM-OCR-8bit')" >/dev/null 2>&1
echo "status Downloading Pandoc"; T="$(mktemp -d)"; curl -sSL -o "$T/p.zip" https://github.com/jgm/pandoc/releases/download/3.15/pandoc-3.15-arm64-macOS.zip; unzip -q "$T/p.zip" -d "$T"; cp "$T"/pandoc-3.15-arm64/bin/pandoc pandoc
if ! [ -x /opt/homebrew/bin/tectonic ] && ! [ -x tectonic ]; then echo "status Downloading Tectonic"; curl -sSL https://github.com/tectonic-typesetting/tectonic/releases/download/tectonic%400.17.0/tectonic-0.17.0-aarch64-apple-darwin.tar.gz | tar -xz tectonic; fi
rm -rf .uv "$UV_CACHE_DIR"; echo done
