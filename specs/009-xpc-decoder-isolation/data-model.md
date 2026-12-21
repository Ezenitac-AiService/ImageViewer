# Data Model: Out-of-Process Decoder Isolation (`009-xpc-decoder-isolation`)

**Feature**: `009-xpc-decoder-isolation` | **Date**: 2026-12-21 | **Spec**: [spec.md](./spec.md)

## 1. `DecodeRequest` (`Sendable`, bounded IPC input)
| Field | Type | Constraints |
|-------|------|-------------|
| `generationID` | `UInt64` | Monotonic request token from `GenerationCoordinator`; stale responses discarded |
| `fileHandle` | `FileHandle` | Read-only open descriptor for the single authorized image file (no directory access) |
| `frameIndex` | `Int` | `>= 0` (clamped/validated inside helper) |
| `maxPixelCount` | `Int64` | Clamped `10_000_000...1_000_000_000` (`ResourceLimits`) |
| `maxCompressedBytes` | `Int64` | `<= 536_870_912` (`512 MB`) |
| `maxOutputBytes` | `Int64` | `<= 536_870_912` (`512 MB`) |

## 2. `ColorSpacePayload` (`Codable`, `Equatable`, `Sendable`)
| Field | Type | Constraints |
|-------|------|-------------|
| `canonicalName` | `String?` | Optional Apple `CGColorSpace` canonical name (e.g., `kCGColorSpaceSRGB`, `kCGColorSpaceDisplayP3`) |
| `iccProfileData` | `Data?` | Optional raw ICC profile bytes, strictly capped at `<= 1_048_576` (`1 MB`) |

## 3. `SurfacePixelFormat` (enum, `UInt32`, `Codable`, `Sendable`)
Allowlisted `OSType` pixel formats accepted during `IOSurface` kernel cross-validation (`FR-003`, `FR-006`):
- `bgra8` (`kCVPixelFormatType_32BGRA`, `4 B/px` → `MTLPixelFormat.bgra8Unorm_srgb`)
- `rgb10a2Packed` (packed `10-bit` wide-gamut, `4 B/px` → `MTLPixelFormat.bgr10a2Unorm`)
- `rgba16Half` (`kCVPixelFormatType_64RGBAHalf`, `8 B/px` → `MTLPixelFormat.rgba16Float`, **only when `allocSize <= 512 MB`**, i.e., `<= ~67 MP`)

## 4. `DecodeResult` (`Sendable`)
Either:
- **Success**:
  - `generationID: UInt64` (must match in-flight request)
  - `surfaceXPC: xpc_object_t` (reconstructed via `IOSurfaceLookupFromXPCObject`)
  - `metadata: ImageMetadata` (`format`, `pixelWidth`, `pixelHeight`, `frameCount`, `fileSizeBytes`, `exifOrientation`)
  - `frameDurationSeconds: Double` (`>= 0.1 s` safe fallback)
  - `colorSpace: ColorSpacePayload` (`<= 1 MB` ICC cap)
  - `declaredPixelFormat: SurfacePixelFormat`
- **Failure**:
  - `generationID: UInt64`
  - `error: ViewerError` (structured error code; zero raw host paths or control characters)

## 5. `IOSurfaceValidator` (pure security guard in `ImageViewerCore`)
Cross-checks actual `IOSurface` kernel properties against `DecodeResult` **before** creating any `MTLTexture`:
1. `IOSurfaceGetWidth(surface) == metadata.pixelWidth` (`> 0`)
2. `IOSurfaceGetHeight(surface) == metadata.pixelHeight` (`> 0`)
3. `OverflowMath.pixelCount(width, height) <= limits.maxPixelCount`
4. `IOSurfaceGetAllocSize(surface) <= limits.maxAnimationStreamBytes` (`512 MB`)
5. `IOSurfaceGetPixelFormat(surface)` ∈ allowlist and matches `declaredPixelFormat`
6. `colorSpace.iccProfileData?.count ?? 0 <= 1_048_576` (`1 MB`)

## 6. `HelperHealthState` (enum, `Equatable`, `Sendable`)
- `idle`
- `decoding(generationID: UInt64)`
- `failed(error: ViewerError, failedFileKey: String)` *(tracks last crashed/timed-out file key so automatic retry count stays `0`)*
- `recovering` *(invalidated; next new file selection spawns fresh worker)*

## 7. `DecoderBoundaryMetrics` (`Equatable`, `Sendable`, non-PII)
- `roundTripMilliseconds: Double`
- `surfaceAllocBytes: Int64`
- `crashRecoveryCount: Int`
- `timeoutCount: Int`
- `staleResponseDroppedCount: Int`
