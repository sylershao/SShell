# SShell

SShell is a native macOS remote operations workspace inspired by tools like FinalShell, but designed around modern macOS conventions: source-list navigation, a focused terminal workspace, an optional inspector, and system-adaptive materials.

## Current Scope

This repository currently contains:

- A product and UI blueprint in `docs/product-blueprint.md`.
- A SwiftPM-based macOS SwiftUI app scaffold.
- Mock connection, terminal, SFTP, monitoring, and inspector views.
- Placeholder service protocols for SSH and SFTP integration.
- A project-local build/run script at `script/build_and_run.sh`.

## Run

```bash
./script/build_and_run.sh
```

The script builds the SwiftPM app, stages a local `.app` bundle under `dist/`, and launches it as a foreground macOS application.

