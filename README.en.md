**언어 / Language**: [한국어](README.md) | **[English](README.en.md)**

# ImageViewer

`Ezenitac-AiService/ImageViewer` is an independent, detached **Apple-only native image viewer** forked from `edith2580/ImageViewer` (`v1.0.6`).

## Supported Platforms (Apple Silicon `arm64`)

- **macOS (`arm64`, macOS 15 Sequoia+)**: Top priority. Least-privilege App Sandbox + Hardened Runtime, Apple `ImageIO` core formats, SwiftUI shell + AppKit/CoreAnimation hybrid rendering canvas.
- **iOS (`arm64`)**: Shared core layout (`ImageViewerCore`) ready — **app UI and device verification are pending (unverified)**.
- **Retired / Excluded Platforms**: `Linux Ubuntu Desktop`, `Android`, Intel `x86_64` `macOS`, `Windows`, and the prior Rust workspace have been removed from `main`.
  - Prior Rust/Linux state: immutable tag `legacy-rust-v1.1.0-alpha.2`
  - Prior C#/.NET `v1.0.6` state: immutable tag `legacy-v1.0.6`

## Architecture & Security Summary

- **External Swift package dependencies**: `0` (Apple system frameworks only)
- **Least-privilege App Sandbox**: `user-selected.read-only`, `bookmarks.app-scope` (no network entitlement)
- **`ImageIO` defense in depth**: One-shot `CGImageSourceSetAllowableTypes` with concrete leaf UTIs only, `kCGImageSourceShouldCache: false`, `512 MB` compressed cap, `150 MP` default pixel cap, disguised scriptable/document rejection (`SVG`, `MVG`, `PDF`, `EPS`, `PS`, `HTML`)
- **Settings persistence**: Atomic bounded JSON at `Application Support/ImageViewer/settings.json` (`<= 64 KB`, symlink-rejected)
- **Docs**: [Capabilities](docs/CAPABILITIES.en.md) | [First Launch](docs/FIRST_LAUNCH.en.md) | [Security](SECURITY.en.md) | [Contributing](CONTRIBUTING.en.md)

## Development & Verification

```bash
swift build -Xswiftc -swift-version -Xswiftc 6
swift test -Xswiftc -swift-version -Xswiftc 6
swift test --scratch-path .build-tsan -Xswiftc -swift-version -Xswiftc 6 --sanitize=thread
swift test --scratch-path .build-asan -Xswiftc -swift-version -Xswiftc 6 --sanitize=address
python3 packaging/verify/verify-repo-governance.py
```

## License & Upstream Courtesy

Licensed under **GNU GPLv3 (`GPL-3.0-only`)**. Original `edith2580` copyright notices are preserved ([NOTICE](NOTICE.en.md), [THIRD_PARTY_NOTICES.en.md](THIRD_PARTY_NOTICES.en.md)). Please file fork-specific issues in `Ezenitac-AiService/ImageViewer` rather than the upstream repository.
