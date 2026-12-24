# Local search models

The app bundles MiniLM and downloads multilingual E5 on demand. Both run on the CPU because
Core ML can crash while preparing the GPU graph.

## Restore E5

The full app test suite and native checks require the [pinned E5 package](../../apps/MojiMoji/Resources/multilingual-download.json)
(235 MB). Run these commands from the repository root.

```sh
python3 -B scripts/emoji-multilingual/resources.py fetch
scripts/check --full
```

## Rebuild a model

Use a Python 3.10 virtual environment on Apple Silicon. Set `MODEL` to `minilm` or `multilingual`
and `SNAPSHOT` to a local Hugging Face snapshot matching the corresponding manifest.
Export rewrites the model resources.

- [MiniLM](../../apps/MojiMoji/Resources/MiniLM/manifest.json) needs the snapshot README.
  Keep the model card and Apache license.
- [E5](../../apps/MojiMoji/ModelResources/Multilingual/multilingual-manifest.json) reuses
  `Multilingual.mlpackage`. Move it aside for a fresh conversion. Keep both licenses and NOTICE.

```sh
python -m pip install -r scripts/emoji-models/requirements.txt
python -B "scripts/emoji-$MODEL/export.py" --snapshot "$SNAPSHOT"
python -B scripts/emoji-models/reference.py "$MODEL" --snapshot "$SNAPSHOT"
```

[The descriptor check](contracts.py) verifies current English terms separately because the
shipped indexes use older fallback names for some emoji.

## Publish E5

Verify the tokenizer and stage the archive with `RELEASE_URL` set to the new GitHub asset URL.

```sh
PYTHON="$(command -v python)" zsh scripts/emoji-multilingual/verify_tokenizer.sh --snapshot "$SNAPSHOT"
mkdir -p tmp
python3 -B scripts/emoji-multilingual/resources.py pack \
  --url "$RELEASE_URL" --output tmp/multilingual-e5-small.zip \
  --descriptor tmp/multilingual-download.json
```

The archived manifest records source hashes at export. Editing it changes the release digest.
Publish the matching ZIP before replacing the app’s download descriptor.
