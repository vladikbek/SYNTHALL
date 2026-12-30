#!/bin/bash
set -euo pipefail
sdk="${1:?Supply the SDK directory}"
revision=3cdf9ca5d1f5b1b21e0a86832aa4abe55607bd96
if [[ ! -d "$sdk/.git" ]]; then
  git init -q "$sdk"
  git -C "$sdk" remote add origin https://github.com/steinbergmedia/vst3sdk.git
fi
if ! git -C "$sdk" rev-parse --verify HEAD > /dev/null 2>&1; then
  git -C "$sdk" fetch --depth 1 origin "$revision"
  git -C "$sdk" checkout -q FETCH_HEAD
fi
[[ "$(git -C "$sdk" rev-parse HEAD)" = "$revision" ]] || { echo "Use the pinned VST 3 SDK revision in a separate folder."; exit 1; }
git -C "$sdk" submodule update --init --depth 1 --jobs 4 base cmake pluginterfaces public.sdk
