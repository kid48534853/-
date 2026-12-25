import Foundation
import MapKit
import UIKit

/**
 * 離線 3D 山體陰影疊層（使用本機 SRTM1 .hgt DEM 即時算繪）：
 * - 背景佇列計算 315°/45° Horn 光照山體陰影，不阻塞主執行緒
 * - 飛航模式 100% 離線可用
 * - 內建 NSCache（上限 80 張），記憶體壓力時系統自動釋放
 */
final class HillshadeTileOverlay: MKTileOverlay {
    private let demEngine: DemElevationEngine
    private let renderQueue = OperationQueue()
    private let cache = NSCache<NSString, NSData>()
    private let gridSize = 64
    private let emptyPngData: Data

    init(demEngine: DemElevationEngine) {
        self.demEngine = demEngine
        self.renderQueue.maxConcurrentOperationCount = 2
        self.renderQueue.qualityOfService = .utility
        self.cache.countLimit = 80

        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 1, height: 1))
        self.emptyPngData = renderer.pngData { _ in }

        super.init(urlTemplate: nil)
        self.canReplaceMapContent = false
        self.minimumZ = 8
        self.maximumZ = 16
        self.tileSize = CGSize(width: 256, height: 256)
    }

    func clearCache() {
        cache.removeAllObjects()
    }

    override func loadTile(at path: MKTileOverlayPath, result: @escaping (Data?, Error?) -> Void) {
        let key = "\(path.z)/\(path.x)/\(path.y)" as NSString
        if let cached = cache.object(forKey: key) {
            result(cached as Data, nil)
            return
        }

        renderQueue.addOperation { [weak self] in
            guard let self = self else {
                result(nil, nil)
                return
            }
            let n = pow(2.0, Double(path.z))
            let minLon = Double(path.x) / n * 360.0 - 180.0
            let maxLon = Double(path.x + 1) / n * 360.0 - 180.0
            let maxLat = Self.tileYToLat(Double(path.y), n: n)
            let minLat = Self.tileYToLat(Double(path.y + 1), n: n)

            let midLat = (minLat + maxLat) * 0.5
            guard self.demEngine.elevation(lat: midLat, lon: (minLon + maxLon) * 0.5) != nil else {
                result(self.emptyPngData, nil)
                return
            }

            let gs = self.gridSize
            var grid = [Double](repeating: 0.0, count: gs * gs)
            let dLat = (maxLat - minLat) / Double(gs - 1)
            let dLon = (maxLon - minLon) / Double(gs - 1)
            var validCount = 0

            for r in 0..<gs {
                let lat = maxLat - Double(r) * dLat
                for c in 0..<gs {
                    let lon = minLon + Double(c) * dLon
                    if let e = self.demEngine.elevation(lat: lat, lon: lon) {
                        grid[r * gs + c] = e
                        validCount += 1
                    }
                }
            }

            guard validCount > gs else {
                result(self.emptyPngData, nil)
                return
            }

            let dxM = max(1.0, abs(dLon) * 111_320.0 * cos(midLat * .pi / 180.0))
            let dyM = max(1.0, abs(dLat) * 111_320.0)
            let azimuth = 315.0 * .pi / 180.0
            let altitude = 45.0 * .pi / 180.0
            let zFactor = 1.6

            var pixels = [UInt8](repeating: 0, count: gs * gs * 4)
            for r in 0..<gs {
                let rUp = max(0, r - 1)
                let rDn = min(gs - 1, r + 1)
                for c in 0..<gs {
                    let cLt = max(0, c - 1)
                    let cRt = min(gs - 1, c + 1)
                    let dzdx = (grid[r * gs + cRt] - grid[r * gs + cLt]) / (2.0 * dxM) * zFactor
                    let dzdy = (grid[rDn * gs + c] - grid[rUp * gs + c]) / (2.0 * dyM) * zFactor
                    let slope = atan(sqrt(dzdx * dzdx + dzdy * dzdy))
                    let aspect = atan2(dzdy, -dzdx)
                    var shade = cos(altitude) * cos(slope) + sin(altitude) * sin(slope) * cos(azimuth - aspect)
                    shade = max(0.0, min(1.0, shade))

                    let idx = (r * gs + c) * 4
                    // 暗部加深陰影、亮部保留柔和透明高光，不遮蔽魯地圖山徑文字
                    if shade < 0.72 {
                        let alpha = UInt8(min(130.0, (0.72 - shade) * 190.0))
                        pixels[idx] = 10
                        pixels[idx + 1] = 16
                        pixels[idx + 2] = 28
                        pixels[idx + 3] = alpha
                    } else {
                        let alpha = UInt8(min(38.0, (shade - 0.72) * 120.0))
                        pixels[idx] = 255
                        pixels[idx + 1] = 250
                        pixels[idx + 2] = 235
                        pixels[idx + 3] = alpha
                    }
                }
            }

            let colorSpace = CGColorSpaceCreateDeviceRGB()
            guard let ctx = CGContext(
                data: &pixels,
                width: gs,
                height: gs,
                bitsPerComponent: 8,
                bytesPerRow: gs * 4,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ), let cgImg = ctx.makeImage() else {
                result(self.emptyPngData, nil)
                return
            }

            let img = UIImage(cgImage: cgImg)
            if let png = img.pngData() {
                self.cache.setObject(png as NSData, forKey: key)
                result(png, nil)
            } else {
                result(self.emptyPngData, nil)
            }
        }
    }

    private static func tileYToLat(_ y: Double, n: Double) -> Double {
        let rad = atan(sinh(.pi * (1.0 - 2.0 * y / n)))
        return rad * 180.0 / .pi
    }
}
