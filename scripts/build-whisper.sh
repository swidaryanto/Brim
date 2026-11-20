#!/bin/zsh
# Builds whisper-cli (whisper.cpp, MIT licence) as one static binary for
# Brim's voice typing, and fetches the "small" model it uses. Run by
# install.sh when cmake is available; safe to run again (skips what exists).
#   Binaries: ~/Library/Caches/Brim/whisper-cli and whisper-server
#   Model:  ~/Library/Application Support/Brim/ggml-small.bin (~470 MB)
set -euo pipefail
commit=95b3b2f
cache="$HOME/Library/Caches/Brim"
src="$cache/whisper.cpp"
model_dir="$HOME/Library/Application Support/Brim"
mkdir -p "$cache" "$model_dir"
if [[ ! -x "$cache/whisper-cli" || ! -x "$cache/whisper-server" ]]; then
  command -v cmake >/dev/null || { print -u2 'whisper: cmake not found (brew install cmake); voice typing will use Apple speech.'; exit 0; }
  if [[ ! -d "$src/.git" ]]; then
    git clone -q https://github.com/ggml-org/whisper.cpp.git "$src"
  fi
  git -C "$src" fetch -q --depth 1 origin "$commit" 2>/dev/null || true
  git -C "$src" checkout -q "$commit" 2>/dev/null || true
  cmake -S "$src" -B "$src/build-brim" -DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED_LIBS=OFF \
    -DGGML_METAL=ON -DGGML_METAL_EMBED_LIBRARY=ON -DWHISPER_BUILD_TESTS=OFF -DWHISPER_BUILD_EXAMPLES=ON >/dev/null 2>&1
  cmake --build "$src/build-brim" -j 8 --target whisper-cli whisper-server >/dev/null 2>&1
  cp "$src/build-brim/bin/whisper-cli" "$cache/whisper-cli"
  cp "$src/build-brim/bin/whisper-server" "$cache/whisper-server"
fi
if [[ ! -s "$model_dir/ggml-small.bin" ]]; then
  print 'whisper: downloading the speech model (~470 MB)…'
  curl -fL --progress-bar -o "$model_dir/ggml-small.bin.part" \
    https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-small.bin
  mv "$model_dir/ggml-small.bin.part" "$model_dir/ggml-small.bin"
fi
print "whisper: ready"
