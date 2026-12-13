import SwiftUI

#if canImport(UIKit)
import CoreImage
import UIKit
#endif

enum PosterWallRole: Int, Equatable {
    case small = 0
    case large = 1
    case hero = 2
}

struct PosterWallSlot: Equatable {
    let row: Int
    let col: Int
    let rowSpan: Int
    let colSpan: Int
    let rect: CGRect
    let role: PosterWallRole
    let itemIndex: Int
}

struct PosterWallLayoutResult: Equatable {
    let slots: [PosterWallSlot]
    let cols: Int
    let rows: Int
    let width: CGFloat
    let height: CGFloat
    let cellWidth: CGFloat
    let cellHeight: CGFloat
}

enum PosterWallLayout {
    static let tileRatio: CGFloat = 1.5
    static let directFitRatioThreshold: CGFloat = 1.15
    private static let targetAspect: Double = 0.85
    private static let minSafeDistanceFactor: Double = 2.5

    struct RawSlot {
        let row: Int
        let col: Int
        let rowSpan: Int
        let colSpan: Int
        let role: PosterWallRole
    }

    static func heroSpan(for count: Int) -> Int {
        if count <= 6 { return 1 }
        if count <= 15 { return 2 }
        return 3
    }

    static func build(ratings: [Int], targetWidth: CGFloat) -> PosterWallLayoutResult {
        let count = ratings.count
        guard count > 0, targetWidth > 0 else {
            return PosterWallLayoutResult(
                slots: [],
                cols: 0,
                rows: 0,
                width: targetWidth,
                height: 0,
                cellWidth: 0,
                cellHeight: 0
            )
        }
        if count <= 6 {
            return gridFallback(count: count, targetWidth: targetWidth)
        }

        let clampedRatings = ratings.map { max(0, min(5, $0)) }
        let span = heroSpan(for: count)
        let cols = chooseColumns(count: count, heroSpan: span, targetWidth: targetWidth)
        let rows = fitRows(count: count, cols: cols, heroSpan: span)
        let cellWidth = targetWidth / CGFloat(cols)
        let cellHeight = (cellWidth * tileRatio).rounded()
        let width = targetWidth
        let height = CGFloat(rows) * cellHeight
        let center = CGPoint(x: width / 2, y: height / 2)

        struct ScoredSlot {
            let raw: RawSlot
            let rect: CGRect
            let distanceSq: Double
            let area: Double
        }

        let scored: [ScoredSlot] = rawSlots(cols: cols, rows: rows, heroSpan: span).map { raw in
            let rect = CGRect(
                x: CGFloat(raw.col) * cellWidth,
                y: CGFloat(raw.row) * cellHeight,
                width: CGFloat(raw.colSpan) * cellWidth,
                height: CGFloat(raw.rowSpan) * cellHeight
            )
            let dx = Double(rect.midX - center.x)
            let dy = Double(rect.midY - center.y)
            let area = Double(rect.width * rect.height)
            return ScoredSlot(raw: raw, rect: rect, distanceSq: dx * dx + dy * dy, area: area)
        }

        let heroSlots = scored.filter { $0.raw.role == .hero }.prefix(1)
        let largeSlots = scored
            .filter { $0.raw.role == .large }
            .sorted { lhs, rhs in
                if lhs.distanceSq != rhs.distanceSq { return lhs.distanceSq < rhs.distanceSq }
                return lhs.area > rhs.area
            }
        let smallSlots = scored
            .filter { $0.raw.role == .small }
            .sorted { lhs, rhs in
                if lhs.distanceSq != rhs.distanceSq { return lhs.distanceSq < rhs.distanceSq }
                return lhs.area > rhs.area
            }

        let orderedSlots = Array(heroSlots) + largeSlots + smallSlots
        let primaryCount = min(count, orderedSlots.count)
        var assigned: [(slot: ScoredSlot, itemIndex: Int)] = []
        assigned.reserveCapacity(orderedSlots.count)

        var usage = Array(repeating: 0, count: count)
        var placedCenters: [[CGPoint]] = Array(repeating: [], count: count)

        for idx in 0..<primaryCount {
            let slot = orderedSlots[idx]
            assigned.append((slot: slot, itemIndex: idx))
            usage[idx] += 1
            placedCenters[idx].append(CGPoint(x: slot.rect.midX, y: slot.rect.midY))
        }

        if orderedSlots.count > primaryCount {
            let minSafeDist = Double(max(cellWidth, cellHeight)) * minSafeDistanceFactor
            let minSafeDistSq = minSafeDist * minSafeDist
            let primaryPairs = assigned

            for extra in orderedSlots[primaryCount...] {
                let cx = Double(extra.rect.midX)
                let cy = Double(extra.rect.midY)

                func distanceSq(from a: CGPoint) -> Double {
                    let dx = Double(a.x) - cx
                    let dy = Double(a.y) - cy
                    return dx * dx + dy * dy
                }

                func minDistanceToSame(_ itemIndex: Int) -> Double {
                    let centers = placedCenters[itemIndex]
                    guard let best = centers.map(distanceSq(from:)).min() else {
                        return .greatestFiniteMagnitude
                    }
                    return best
                }

                let nearestItem = primaryPairs.min { lhs, rhs in
                    distanceSq(from: CGPoint(x: lhs.slot.rect.midX, y: lhs.slot.rect.midY))
                        < distanceSq(from: CGPoint(x: rhs.slot.rect.midX, y: rhs.slot.rect.midY))
                }?.itemIndex ?? 0
                let targetRating = clampedRatings[nearestItem]

                let sameRatingFar = (0..<primaryCount).filter { idx in
                    clampedRatings[idx] == targetRating
                        && usage[idx] < 2
                        && minDistanceToSame(idx) >= minSafeDistSq
                }
                let pool: [Int]
                if !sameRatingFar.isEmpty {
                    pool = sameRatingFar
                } else {
                    let anyFar = (0..<primaryCount).filter { idx in
                        usage[idx] < 2 && minDistanceToSame(idx) >= minSafeDistSq
                    }
                    if !anyFar.isEmpty {
                        pool = anyFar
                    } else {
                        let unused = (0..<primaryCount).filter { usage[$0] < 2 }
                        pool = unused.isEmpty ? Array(0..<primaryCount) : unused
                    }
                }

                let chosen = pool.max { lhs, rhs in
                    minDistanceToSame(lhs) < minDistanceToSame(rhs)
                } ?? 0
                usage[chosen] += 1
                placedCenters[chosen].append(CGPoint(x: extra.rect.midX, y: extra.rect.midY))
                assigned.append((slot: extra, itemIndex: chosen))
            }
        }

        // Draw small -> large -> hero so the hero card and gold border sit cleanly on top.
        let resultSlots = assigned
            .sorted { lhs, rhs in
                lhs.slot.raw.role.rawValue < rhs.slot.raw.role.rawValue
            }
            .map { pair in
                PosterWallSlot(
                    row: pair.slot.raw.row,
                    col: pair.slot.raw.col,
                    rowSpan: pair.slot.raw.rowSpan,
                    colSpan: pair.slot.raw.colSpan,
                    rect: pair.slot.rect,
                    role: pair.slot.raw.role,
                    itemIndex: pair.itemIndex
                )
            }

        return PosterWallLayoutResult(
            slots: resultSlots,
            cols: cols,
            rows: rows,
            width: width,
            height: height,
            cellWidth: cellWidth,
            cellHeight: cellHeight
        )
    }

    private static func gridFallback(count: Int, targetWidth: CGFloat) -> PosterWallLayoutResult {
        let cols = min(count, max(1, Int(ceil(sqrt(Double(count) * 1.5)))))
        let tileWidth = targetWidth / CGFloat(cols)
        let tileHeight = (tileWidth * tileRatio).rounded()
        let rows = Int(ceil(Double(count) / Double(cols)))
        let height = CGFloat(rows) * tileHeight

        var slots: [PosterWallSlot] = []
        slots.reserveCapacity(count)
        for index in 0..<count {
            let row = index / cols
            let col = index % cols
            let rowCount = min(cols, count - row * cols)
            let rowWidth = CGFloat(rowCount) * tileWidth
            let x0 = (targetWidth - rowWidth) / 2 + CGFloat(col) * tileWidth
            let y0 = CGFloat(row) * tileHeight
            let role: PosterWallRole = (index == 0 && count > 1) ? .hero : .small
            slots.append(
                PosterWallSlot(
                    row: row,
                    col: col,
                    rowSpan: 1,
                    colSpan: 1,
                    rect: CGRect(x: x0, y: y0, width: tileWidth, height: tileHeight),
                    role: role,
                    itemIndex: index
                )
            )
        }

        slots.sort { $0.role.rawValue < $1.role.rawValue }
        return PosterWallLayoutResult(
            slots: slots,
            cols: cols,
            rows: rows,
            width: targetWidth,
            height: height,
            cellWidth: tileWidth,
            cellHeight: tileHeight
        )
    }

    private static func largeCandidates(cols: Int, rows: Int, heroSpan: Int) -> [(row: Int, col: Int)] {
        guard heroSpan >= 3, rows >= 5, cols >= 5 else { return [] }
        let heroRow = max(0, (rows - heroSpan) / 2)
        let heroCol = max(0, (cols - heroSpan) / 2)
        let topR = max(0, heroRow - 2)
        let botR = min(rows - 2, heroRow + heroSpan)
        let leftC = max(0, heroCol - 2)
        let rightC = min(cols - 2, heroCol + heroSpan)

        var preferred: [(row: Int, col: Int)] = []
        for (r, c) in [(topR, leftC), (topR, rightC), (botR, leftC), (botR, rightC)] {
            if (0...(rows - 2)).contains(r), (0...(cols - 2)).contains(c),
               !preferred.contains(where: { $0.row == r && $0.col == c }) {
                preferred.append((r, c))
            }
        }
        for r in 0...(rows - 2) {
            for c in 0...(cols - 2) {
                if !preferred.contains(where: { $0.row == r && $0.col == c }) {
                    preferred.append((r, c))
                }
            }
        }
        return preferred
    }

    private static func rawSlots(cols: Int, rows: Int, heroSpan: Int) -> [RawSlot] {
        var occupied = Set<Int>()
        var slots: [RawSlot] = []

        func key(_ r: Int, _ c: Int) -> Int { r * cols + c }

        if heroSpan >= 2, rows >= heroSpan, cols >= heroSpan {
            let heroRow = max(0, (rows - heroSpan) / 2)
            let heroCol = max(0, (cols - heroSpan) / 2)
            for dr in 0..<heroSpan {
                for dc in 0..<heroSpan {
                    occupied.insert(key(heroRow + dr, heroCol + dc))
                }
            }
            slots.append(RawSlot(row: heroRow, col: heroCol, rowSpan: heroSpan, colSpan: heroSpan, role: .hero))
        }

        var largeCount = 0
        for candidate in largeCandidates(cols: cols, rows: rows, heroSpan: heroSpan) {
            if largeCount >= 4 { break }
            let cells = [
                (candidate.row, candidate.col),
                (candidate.row, candidate.col + 1),
                (candidate.row + 1, candidate.col),
                (candidate.row + 1, candidate.col + 1),
            ]
            if cells.contains(where: { occupied.contains(key($0.0, $0.1)) }) { continue }
            for cell in cells {
                occupied.insert(key(cell.0, cell.1))
            }
            slots.append(RawSlot(row: candidate.row, col: candidate.col, rowSpan: 2, colSpan: 2, role: .large))
            largeCount += 1
        }

        for r in 0..<rows {
            for c in 0..<cols where !occupied.contains(key(r, c)) {
                slots.append(RawSlot(row: r, col: c, rowSpan: 1, colSpan: 1, role: .small))
            }
        }
        return slots
    }

    private static func fitRows(count: Int, cols: Int, heroSpan: Int) -> Int {
        let minRows = heroSpan >= 2 ? heroSpan : 1
        var rows = max(minRows, Int(ceil(Double(count) / Double(cols))))
        let limit = count + 24
        while rows < limit && rawSlots(cols: cols, rows: rows, heroSpan: heroSpan).count < count {
            rows += 1
        }
        while rows > minRows && rawSlots(cols: cols, rows: rows - 1, heroSpan: heroSpan).count >= count {
            rows -= 1
        }
        return rows
    }

    private static func chooseColumns(count: Int, heroSpan: Int, targetWidth: CGFloat) -> Int {
        let maxCols = count > 180 ? 20 : 16
        let minCols = heroSpan >= 3 ? 7 : max(4, heroSpan + 1)
        var best: (score: Double, cols: Int)?

        for cols in minCols...maxCols {
            if cols > count { break }
            let rows = fitRows(count: count, cols: cols, heroSpan: heroSpan)
            let built = rawSlots(cols: cols, rows: rows, heroSpan: heroSpan)
            guard built.count >= count else { continue }
            let largeCount = built.filter { $0.role == .large }.count
            let surplus = built.count - count
            let cellWidth = Double(targetWidth) / Double(cols)
            let cellHeight = cellWidth * Double(tileRatio)
            let width = Double(cols) * cellWidth
            let height = Double(rows) * cellHeight
            let aspect = width / max(1, height)
            let missingTop5Penalty = heroSpan >= 3 ? Double(max(0, 4 - largeCount)) * 10.0 : 0.0
            let score = abs(aspect - targetAspect) * 2.0 + Double(surplus) * 0.08 + missingTop5Penalty
            if best == nil || score < best!.score {
                best = (score, cols)
            }
        }
        return best?.cols ?? max(minCols, min(count, maxCols))
    }
}

#if canImport(UIKit)
enum PosterTileImageRenderer {
    private static let ciContext = CIContext(options: [.useSoftwareRenderer: false])

    /// Fits an image into a tile matching desktop `poster_wall._render_tile`:
    /// - Similar aspect ratio (<= 1.15x diff): direct aspect-fill crop.
    /// - Larger mismatch: soft blurred theme-tinted backdrop + full uncropped image centered.
    static func renderTile(_ image: UIImage, size: CGSize, dark: Bool, scale: CGFloat = 3) -> UIImage {
        let tileW = max(1, size.width)
        let tileH = max(1, size.height)
        let imgW = max(1, image.size.width)
        let imgH = max(1, image.size.height)

        let imgRatio = imgW / imgH
        let tileRatio = tileW / tileH
        let ratioDiff = max(imgRatio / tileRatio, tileRatio / imgRatio)

        let format = UIGraphicsImageRendererFormat()
        format.scale = max(1, scale)
        format.opaque = true

        if ratioDiff <= PosterWallLayout.directFitRatioThreshold {
            return UIGraphicsImageRenderer(size: CGSize(width: tileW, height: tileH), format: format).image { _ in
                let drawRect = aspectFillRect(imageSize: image.size, in: CGSize(width: tileW, height: tileH))
                image.draw(in: drawRect)
            }
        }

        let blurredBackdrop = makeBlurredBackdrop(image, size: CGSize(width: tileW, height: tileH))
        let tintColor = dark
            ? UIColor(red: 15/255, green: 19/255, blue: 27/255, alpha: 0.45)
            : UIColor(white: 1, alpha: 0.68)

        return UIGraphicsImageRenderer(size: CGSize(width: tileW, height: tileH), format: format).image { context in
            let bounds = CGRect(x: 0, y: 0, width: tileW, height: tileH)
            if let blurredBackdrop {
                blurredBackdrop.draw(in: bounds)
            } else {
                (dark ? UIColor(red: 15/255, green: 19/255, blue: 27/255, alpha: 1) : UIColor(red: 248/255, green: 247/255, blue: 243/255, alpha: 1)).setFill()
                context.fill(bounds)
            }
            tintColor.setFill()
            context.fill(bounds)

            let fitRect = aspectFitRect(imageSize: image.size, in: bounds.size)
            image.draw(in: fitRect)
        }
    }

    private static func makeBlurredBackdrop(_ image: UIImage, size: CGSize) -> UIImage? {
        let smallW = max(24, Int(size.width * 0.75))
        let smallH = max(24, Int(size.height * 0.75))
        let smallSize = CGSize(width: smallW, height: smallH)

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let small = UIGraphicsImageRenderer(size: smallSize, format: format).image { _ in
            image.draw(in: aspectFillRect(imageSize: image.size, in: smallSize))
        }
        guard let cg = small.cgImage else { return nil }
        let input = CIImage(cgImage: cg)
        let radius = max(3, min(Double(smallW), Double(smallH)) / 12.0)
        guard let filter = CIFilter(name: "CIGaussianBlur") else { return nil }
        filter.setValue(input.clampedToExtent(), forKey: kCIInputImageKey)
        filter.setValue(radius, forKey: kCIInputRadiusKey)
        guard let output = filter.outputImage?.cropped(to: input.extent),
              let resultCG = ciContext.createCGImage(output, from: input.extent) else {
            return nil
        }
        return UIImage(cgImage: resultCG)
    }

    private static func aspectFillRect(imageSize: CGSize, in target: CGSize) -> CGRect {
        let scale = max(target.width / max(1, imageSize.width), target.height / max(1, imageSize.height))
        let w = imageSize.width * scale
        let h = imageSize.height * scale
        return CGRect(x: (target.width - w) / 2, y: (target.height - h) / 2, width: w, height: h)
    }

    private static func aspectFitRect(imageSize: CGSize, in target: CGSize) -> CGRect {
        let scale = min(target.width / max(1, imageSize.width), target.height / max(1, imageSize.height))
        let w = imageSize.width * scale
        let h = imageSize.height * scale
        return CGRect(x: (target.width - w) / 2, y: (target.height - h) / 2, width: w, height: h)
    }
}
#endif
