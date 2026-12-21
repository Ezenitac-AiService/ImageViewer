# Contracts: HDR/EDR & Extended Formats (`014-hdr-and-extended-formats`)

## 1. `FormatAllowlist` Dynamic Intersection (`FR-003`)

- `FormatAllowlist.supportedUTIs(availableSystemUTIs:)` intersects `ImageFormat.allCases.map(\.rawValue)` with `CGImageSourceCopyTypeIdentifiers()`.
- Never registers abstract types (`public.image`) or scriptable types (`public.svg-image`, `com.adobe.pdf`, `public.html`).

## 2. `Info.plist.in` Single Source of Truth

- Add `public.jpeg-xl`, `com.ilm.openexr-image`, `com.adobe.photoshop-image`, `com.microsoft.dds`, and `public.radiance` under `Supported Raster Image` (`LSHandlerRank: Alternate`).

## 3. `MetalImageRenderer` EDR Contract (`FR-002`, `H1`)

- Enable `wantsExtendedDynamicRangeContent = true` + extended linear color space only when `hdrDisplayEnabled && screenMaxEDR > 1.0 && texture.pixelFormat == .rgba16Float`.
