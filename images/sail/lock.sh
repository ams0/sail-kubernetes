#!/usr/bin/env bash
# Regenerates requirements.txt for every Python version that the image supports.
set -euo pipefail
cd "$(dirname "$0")"
uv pip compile requirements.in -o requirements.txt --upgrade --universal \
  --python-version 3.11 --generate-hashes --no-header --quiet
