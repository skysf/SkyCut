# Build docs (docs/build/)

One line per doc: a link and what it covers. Every check, and where a new one goes: [构建与检查入口](../testing/checks.md).

- [构建与打包](build-and-packaging.md) — Building and packaging, signing and notarization steps, the DMG, public releases, CI and its shards, the merge slot and its local fallback when CI gives no answer, and how to run checks locally.
- [音频库素材管线](audio-library-pipeline.md) — Preparing and uploading the music and sound-effect library (`scripts/audio-library/`): asset work, not a check, not in `check-all.sh`.
- [本机配音模型管线](voice-model-pipeline.md) — Preparing and uploading the local voice model, Kokoro (`scripts/voice-models/`; R2 signing only in `scripts/r2.py`): not in `check-all.sh`.
