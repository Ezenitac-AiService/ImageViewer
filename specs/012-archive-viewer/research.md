# Phase 0 Research: Read-Only Archive Viewer (`012-archive-viewer`)

**Date**: 2026-12-21

## Key Evidence-Based Decisions

1. **Zero-Dependency Random-Access ZIP / ZIP64 Reader (`Q1: A`, `Q7: A`, `Z1`)**
   - Source: PKWARE APPNOTE.TXT (ZIP64, EOCD, Central Directory, Local File Header).
   - Decision: Pure-Swift `ZipArchiveReader` inside `ImageViewerDecoderService` using `FileHandle` seek (read EOCD at EOF → ZIP64 locator/record if present → Central Directory only → seek to single entry on demand). Always verify `0x04034b50` Local File Header signature at `localHeaderOffset` and skip `LFH.fileNameLength + LFH.extraFieldLength` (never CD's extra length, `Z1`).

2. **Chunked Streaming Raw DEFLATE & `CWE-409` Zip Bomb Defense (`C2`, `C3`)**
   - Source: Apple Developer Documentation — `Compression` framework (`COMPRESSION_ZLIB` decodes raw DEFLATE), MITRE `CWE-409`.
   - Decision: Stream in `64 KB` output chunks via `compression_stream_process`. On **every loop iteration**, enforce `totalOutputBytes <= min(100 MB, max(compressedBytes * 100, 1 MB))` (`1 MB` floor prevents false positives on tiny blank comic divider pages). Never trust header-declared `uncompressedSize`.

3. **Zero-Dependency Encryption: `ZipCrypto` & WinZip `AES` `AE-2` (`Q2: B`, `Q5: A`, `C1`, `A2`)**
   - Source: WinZip AES `AE-2` specification, Apple `CommonCrypto` (`CCKeyDerivationPBKDF`, `CCCrypt`, `CCHmac`).
   - Decision:
     - Support legacy `ZipCrypto` (pure Swift CRC-32 stream cipher).
     - Support WinZip `AES-128/192/256` (`method 99`, extra field `0x9901`): derive keys with `PBKDF2-HMAC-SHA1` (`1,000` iterations), verify **2-byte password verifier AND 10-byte truncated HMAC-SHA1** (Encrypt-then-Authenticate) **before** decompressing. Do NOT reject valid `AE-2` entries whose header `CRC-32` is `0` (`C1`).
     - Cap passwords at `<= 1024` UTF-8 bytes (`A2`), zero temporary key/password buffers promptly, never persist to `settings.json`, never log, clear immediately on close/switch.

4. **Legacy Filename Decoding & 5-Rule Natural Sort (`Q8: C`, `A1`, `A3`, `S1`, `S2`)**
   - Source: Microsoft Learn (`StrCmpLogicalW` / `CompareStringEx`), Geoff Chappell analysis, Apple `Searching, Comparing, and Sorting Strings`.
   - Decision:
     - Fallback decoding: `UTF-8` → `CFStringEncodings.dosKorean` (`CP949`) → `CFStringEncodings.dosJapanese` (`CP932`) → `Latin-1` (`A1`).
     - Shared `NaturalFilenameComparator` (`ImageViewerCore`) applied identically to **both folders and archives** (`A3`).
     - Default `windowsCompatible`: fullwidth-to-halfwidth + NFC → split path by `/` → split base name vs extension → ASCII `0-9` tokens (no `-`/`+` signs, no float `.`, no circled/Roman digits; significant-digit length + ASCII compare eliminating overflow `S1`; deferred leading-zero tie-break `001 < 01 < 1`) → priority `.` < whitespace/symbols < digits < Latin (case-insensitive) < Hangul (`ko-KR`) → final Unicode scalar tie-breaker guaranteeing Strict Weak Ordering (`S2`).
     - Optional `finderStandard`: `localizedStandardCompare(_:)` (`NSCaseInsensitiveSearch | NSNumericSearch | NSWidthInsensitiveSearch | NSForcedOrderingSearch`).

5. **File Associations (`Q6: A`)**
   - Decision: Register `.zip` (`public.zip-archive`) and `.cbz` (`public.cbz-archive` / `com.macitbetter.cbz-archive` + extension `cbz`) as **`Alternate`** handlers in `packaging/macos/Info.plist.in` so macOS Archive Utility stays default for `.zip`.
