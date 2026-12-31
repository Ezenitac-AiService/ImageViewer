import Foundation

/// Safe bilingual localization keys and fallback messages for `ViewerError`.
public enum LocalizedStrings {
    public static func message(for error: ViewerError, locale: AppLocale = .system) -> String {
        let useKorean: Bool
        switch locale {
        case .ko:
            useKorean = true
        case .en:
            useKorean = false
        case .system:
            useKorean = Locale.preferredLanguages.first?.lowercased().hasPrefix("ko") == true
        }

        switch error {
        case .unsupportedFormat:
            return useKorean ? "지원하지 않는 이미지 형식입니다." : "Unsupported image format."
        case .spoofedOrScriptablePayload:
            return useKorean ? "보안상 허용되지 않는 파일 내용입니다." : "File content is rejected for security reasons."
        case .fileTooLarge:
            return useKorean ? "파일 크기가 안전 상한을 초과했습니다." : "File size exceeds the safety limit."
        case .pixelLimitExceeded:
            return useKorean ? "이미지 해상도가 픽셀 상한을 초과했습니다." : "Image dimensions exceed the pixel safety limit."
        case .arithmeticOverflow:
            return useKorean ? "이미지 크기 계산 중 오버플로가 감지되었습니다." : "Overflow detected while validating image dimensions."
        case .symlinkRejected:
            return useKorean ? "보안상 심볼릭 링크는 허용되지 않습니다." : "Symbolic links are rejected for security reasons."
        case .pathEscapeRejected:
            return useKorean ? "허용된 폴더 범위를 벗어난 경로입니다." : "Path escapes the permitted folder boundary."
        case .decodeFailed:
            return useKorean ? "이미지를 디코딩하지 못했습니다." : "Failed to decode the image."
        case .sandboxAccessDenied:
            return useKorean ? "파일 또는 폴더 접근 권한이 없습니다." : "Access to the file or folder was denied."
        case .bookmarkInvalidated:
            return useKorean ? "저장된 폴더 권한이 만료되었습니다. 폴더를 다시 선택해 주세요." : "Saved folder permission expired. Please select the folder again."
        case .settingsCorruptedOrOversized:
            return useKorean ? "설정 파일이 손상되었거나 상한을 초과하여 기본값으로 복구했습니다." : "Settings were corrupted or oversized and reset to safe defaults."
        case .helperCrashed:
            return useKorean ? "이미지 디코더 프로세스가 비정상 종료되었습니다. 다음 이미지를 선택하면 자동 복구됩니다." : "The image decoder helper terminated unexpectedly. Select another image to recover automatically."
        case .helperTimedOut:
            return useKorean ? "이미지 디코딩 시간이 제한(15초)을 초과했습니다." : "Image decoding exceeded the 15-second safety timeout."
        case .helperUnavailable:
            return useKorean ? "격리된 이미지 디코더 서비스를 시작할 수 없습니다." : "The isolated image decoder service is unavailable."
        case .fileReadFailed:
            return useKorean ? "파일을 읽지 못했습니다. 나중에 다시 시도해 주세요." : "The file could not be read. Try again later."
        case .unsupportedCodec:
            return useKorean ? "이 Mac에서 하드웨어 디코딩할 수 없는 코덱입니다." : "This codec is not supported for hardware decoding on this Mac."
        }
    }
}
