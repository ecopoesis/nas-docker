#!/bin/sh
# Entry point for the hf-archive container: install the pinned Hugging Face client once
# (kept in /models/.home between runs), then run archive.py.
# Versions are pinned here by hand; Renovate doesn't track pip pins in this script.
set -eu

HUB_VERSION=2.5.0
XET_VERSION=1.8.0

export PATH="$PYTHONUSERBASE/bin:$PATH"
[ -n "${HF_TOKEN:-}" ] || unset HF_TOKEN

have=$(python3 -c 'import huggingface_hub, hf_xet; print(huggingface_hub.__version__)' 2>/dev/null || true)
if [ "$have" != "$HUB_VERSION" ]; then
  echo "installing huggingface_hub==$HUB_VERSION hf-xet==$XET_VERSION"
  pip install --quiet --user --no-warn-script-location \
    "huggingface_hub==$HUB_VERSION" "hf-xet==$XET_VERSION"
fi

exec python3 -u /app/archive.py
