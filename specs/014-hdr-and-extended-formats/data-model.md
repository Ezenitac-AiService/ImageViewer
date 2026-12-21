# Data Model: HDR/EDR & Extended Formats (`014-hdr-and-extended-formats`)

## 1. `ImageFormat` Extensions (`ImageViewerCore/Domain/CoreTypes.swift`)

- `case jxl = "public.jpeg-xl"`
- `case exr = "com.ilm.openexr-image"`
- `case psd = "com.adobe.photoshop-image"`
- `case dds = "com.microsoft.dds"`
- `case hdr = "public.radiance"`

## 2. `HDRDisplayPolicy` (`ImageViewerCore/Domain/CoreTypes.swift` or helper)

- Pure decision helper: `shouldEnableEDR(userEnabled: Bool, screenMaxEDR: Double, isFloatSurface: Bool) -> Bool`
- Returns `true` iff `userEnabled && screenMaxEDR.isFinite && screenMaxEDR > 1.0 && isFloatSurface`.

## 3. `AppSettings` Extension (`ImageViewerCore/Persistence/SettingsStore.swift`)

- `public var hdrDisplayEnabled: Bool` (default **`true`**, `schemaVersion = 1`; legacy JSON defaults to `true`).
