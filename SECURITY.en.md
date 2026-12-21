**언어 / Language**: [한국어](SECURITY.md) | **[English](SECURITY.en.md)**

# Security Policy

- All external images, paths, drag-and-drop payloads, bookmarks, and settings files are treated as untrusted (Zero Trust).
- **Least-privilege App Sandbox + Hardened Runtime**: Only `user-selected.read-only` and `bookmarks.app-scope` are enabled; network access is omitted.
- **`ImageIO` defense in depth & residual risk**: Concrete leaf-UTI allowlist (`CGImageSourceSetAllowableTypes`, never abstract `public.image`), `kCGImageSourceShouldCache: false`, `512 MB` compressed cap, `150 MP` default pixel cap, and scriptable payload rejection are enforced. Dedicated **XPC helper decoder isolation** is scheduled for a subsequent hardening milestone; in-process `ImageIO` parsing remains a disclosed residual risk until then.
- **Rolling N-2 OS policy**: As of December 2026, `macOS 15 (Sequoia)+` is the minimum supported version and is reviewed annually.
- Please report vulnerabilities privately rather than opening public issues.
