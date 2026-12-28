import Foundation
import ImageViewerCore
@testable import ImageViewerMacApp

extension LocationAccess {
    /// Test-only direct boundary backed by `ImageViewerCore.DiskReading` (no packaged XPC service required, `027` C4).
    /// Reader questions run `DiskReading` directly; app-side boundary calls stay app-side.
    static var direct: LocationAccess {
        var access = LocationAccess()
        access.itemKind = { bookmark, targetPath, completion in
            do {
                let root = try DiskReading.resolveBookmark(bookmark)
                let (canonicalTarget, canonicalRoot) = try DiskReading.validateContainedPath(targetPath: targetPath, rootPath: root.path)
                let kind = try DiskReading.kind(targetPath: canonicalTarget, rootPath: canonicalRoot)
                completion(.success((kind, canonicalTarget, canonicalRoot)))
            } catch let error as DiskReadingError {
                completion(.failure(error))
            } catch {
                completion(.failure(.readFailed))
            }
        }
        access.listFolder = { bookmark, targetPath, recursive, sortMode, completion in
            do {
                let root = try DiskReading.resolveBookmark(bookmark)
                let listing = try DiskReading.listFolder(
                    targetPath: targetPath,
                    rootPath: root.path,
                    recursive: recursive,
                    sortMode: sortMode
                )
                completion(.success(listing))
            } catch let error as DiskReadingError {
                completion(.failure(error))
            } catch {
                completion(.failure(.readFailed))
            }
        }
        access.openFile = { bookmark, targetPath, completion in
            do {
                let root = try DiskReading.resolveBookmark(bookmark)
                let opened = try DiskReading.openFile(targetPath: targetPath, rootPath: root.path)
                completion(.success((opened.handle, opened.snapshot, 0)))
            } catch let error as DiskReadingError {
                completion(.failure(error))
            } catch {
                completion(.failure(.readFailed))
            }
        }
        access.releaseFileCopy = { _ in }
        access.fileState = { bookmark, targetPath, completion in
            do {
                let root = try DiskReading.resolveBookmark(bookmark)
                completion(.success(DiskReading.fileState(targetPath: targetPath, rootPath: root.path)))
            } catch let error as DiskReadingError {
                completion(.failure(error))
            } catch {
                completion(.failure(.readFailed))
            }
        }
        access.readLeadingBytes = { bookmark, targetPath, maxBytes, completion in
            do {
                let root = try DiskReading.resolveBookmark(bookmark)
                let data = try DiskReading.readLeadingBytes(targetPath: targetPath, rootPath: root.path, maxBytes: maxBytes)
                completion(.success(data))
            } catch let error as DiskReadingError {
                completion(.failure(error))
            } catch {
                completion(.failure(.readFailed))
            }
        }
        access.folderSize = { bookmark, targetPath, completion in
            do {
                let root = try DiskReading.resolveBookmark(bookmark)
                let sum = try DiskReading.folderSize(targetPath: targetPath, rootPath: root.path)
                completion(.success(sum))
            } catch let error as DiskReadingError {
                completion(.failure(error))
            } catch {
                completion(.failure(.readFailed))
            }
        }
        access.endAccess = { _ in }
        return access
    }
}
