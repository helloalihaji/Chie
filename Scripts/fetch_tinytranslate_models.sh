#!/bin/zsh
set -euo pipefail

PROJECT_DIR="${0:A:h:h}"
DEST_DIR="$PROJECT_DIR/Resources/TinyTranslate"
BASE_URL="https://raw.githubusercontent.com/dkaraush/tinytranslate/main/models"

mkdir -p "$DEST_DIR"

FILES=(
    "core.ttpack.gz"
    "en.ttpack.gz"
    "en_in.ttpack.gz"
    "en_out.ttpack.gz"
    "fa.ttpack.gz"
    "fa_in.ttpack.gz"
    "fa_out.ttpack.gz"
    "vi.ttpack.gz"
    "vi_in.ttpack.gz"
    "vi_out.ttpack.gz"
)

for file in "${FILES[@]}"; do
    target="$DEST_DIR/$file"
    if [[ -s "$target" ]]; then
        echo "Already present: $file"
        continue
    fi
    echo "Downloading $file..."
    curl -fsSL --retry 3 "$BASE_URL/$file" -o "$target.tmp"
    mv "$target.tmp" "$target"
done

echo "Bundled TinyTranslate packs ready in $DEST_DIR:"
ls -lh "$DEST_DIR"
