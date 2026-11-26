#!/bin/zsh
# Builds whisper-cli (whisper.cpp, MIT licence) as one static binary for
# Brim's voice typing, and fetches the "small" model it uses. Run by
# install.sh when cmake is available; safe to run again (skips what exists).
#   Binaries: ~/Library/Caches/Brim/whisper-cli and whisper-server
#   Model:  ~/Library/Application Support/Brim/ggml-small.bin (~470 MB)
set -euo pipefail
# Full object id. `git fetch origin` does not resolve an abbreviation, so
# fetching 95b3b2f always failed and used to be ignored.
commit=95b3b2f855e09404499529228de15734cdeeb6a1
cache="$HOME/Library/Caches/Brim"
src="$cache/whisper.cpp"
model_dir="$HOME/Library/Application Support/Brim"
# SHA-256 of ggml-small.bin: Git LFS oid for ggerganov/whisper.cpp at
# 5359861c739e955e79d9a303bcbc70fb988958b1 (file page SHA256 / paths-info lfs.oid).
# https://huggingface.co/ggerganov/whisper.cpp/blob/main/ggml-small.bin
model_sha256=1be3a9b2063867b937e64e2ec7483364a79917e157fa98c5d94b5c1fffea987b
mkdir -p "$cache" "$model_dir"
if [[ ! -x "$cache/whisper-cli" || ! -x "$cache/whisper-server" ]]; then
  command -v cmake >/dev/null || { print -u2 'whisper: cmake not found (brew install cmake); voice typing will use Apple speech.'; exit 0; }
  if [[ ! -d "$src/.git" ]]; then
    git clone -q https://github.com/ggml-org/whisper.cpp.git "$src"
  fi
  if ! git -C "$src" fetch -q --depth 1 origin "$commit"; then
    print -u2 "whisper: failed to fetch pinned commit $commit; refusing to build a stale tree."
    exit 1
  fi
  if ! git -C "$src" checkout -q "$commit"; then
    print -u2 "whisper: failed to check out pinned commit $commit; refusing to build a stale tree."
    exit 1
  fi
  cmake -S "$src" -B "$src/build-brim" -DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED_LIBS=OFF \
    -DGGML_METAL=ON -DGGML_METAL_EMBED_LIBRARY=ON -DWHISPER_BUILD_TESTS=OFF -DWHISPER_BUILD_EXAMPLES=ON >/dev/null 2>&1
  cmake --build "$src/build-brim" -j 8 --target whisper-cli whisper-server >/dev/null 2>&1
  cp "$src/build-brim/bin/whisper-cli" "$cache/whisper-cli"
  cp "$src/build-brim/bin/whisper-server" "$cache/whisper-server"
fi
if [[ ! -s "$model_dir/ggml-small.bin" ]]; then
  print 'whisper: downloading the speech model (~470 MB)…'
  part="$model_dir/ggml-small.bin.part"
  curl -fL --progress-bar -o "$part" \
    https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-small.bin
  got=$(shasum -a 256 "$part" | awk '{print $1}')
  if [[ "$got" != "$model_sha256" ]]; then
    rm -f "$part"
    print -u2 "whisper: ggml-small.bin checksum mismatch (expected $model_sha256, got ${got:-unknown})."
    exit 1
  fi
  mv "$part" "$model_dir/ggml-small.bin"
fi
print "whisper: ready"
