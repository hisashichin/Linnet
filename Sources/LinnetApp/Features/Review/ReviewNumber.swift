import CoreGraphics
import Foundation

/// A number strung with exactly as many round pictures as it says. Each figure is a line; the pictures stand along it one, two or three
/// abreast, so that the figures are neither thin nor clumsy. A figure is 100 high.
enum ReviewNumber {
    struct Layout: Sendable { let points: [CGPoint]; let spacing: CGFloat; let nearest: CGFloat }
    private struct Stroke { let path: String; var from = 0.0; var to = 0.0 }
    private static let strokes: [[Stroke]] = [
        [Stroke(path: "M31 0C51 0 62 19 62 50S51 100 31 100S0 81 0 50S11 0 31 0Z")],
        [Stroke(path: "M0 22C9 18 17 11 24 2", to: 0.55), Stroke(path: "M26 0V100")],
        [Stroke(path: "M2 27C3 10 15 0 31 0C49 0 60 11 60 28C60 42 52 51 40 63L8 94C4 98 5 100 10 100H62")],
        [Stroke(path: "M3 18C8 6 18 0 31 0C48 0 58 9 58 23C58 37 48 46 30 47", to: 1), Stroke(path: "M34 47C51 48 62 57 62 73C62 90 49 100 31 100C16 100 5 92 1 80")],
        [Stroke(path: "M46 0L3 62C0 66 1 69 6 69H66"), Stroke(path: "M47 4V68", from: 1, to: 1), Stroke(path: "M47 70V100", from: 1)],
        [Stroke(path: "M57 0H16C12 0 11 1 10.5 5L6 44C13 38 21 35 31 35C50 35 62 48 62 67C62 87 49 100 30 100C15 100 5 92 1 80")],
        [Stroke(path: "M55 12C49 4 42 0 34 0C11 0 0 22 0 56C0 84 11 100 31 100C49 100 62 87 62 68C62 50 50 38 33 38C20 38 9 45 2 56", to: 1.15)],
        [Stroke(path: "M0 0H56C61 0 62 2 60 7L22 100")],
        [Stroke(path: "M31 46C15 46 5 37 5 23S15 0 31 0S57 9 57 23S47 46 31 46Z"), Stroke(path: "M34 47C51 49 62 58 62 73C62 90 50 100 31 100S0 90 0 73C0 58 11 49 28 47", from: 1, to: 1)],
        [Stroke(path: "M7 88C13 96 20 100 28 100C51 100 62 78 62 44C62 16 51 0 31 0C13 0 0 13 0 32C0 50 12 62 29 62C42 62 53 55 60 44", to: 1.15)],
    ]
    private static let widths: [Double] = [62, 26, 62, 62, 66, 62, 62, 62, 62, 62]

    /// The few commands the figures are written with, walked at even steps of half a unit.
    private static let lines: [[(points: [CGPoint], closed: Bool)]] = strokes.map { $0.map { (walk($0.path), $0.path.hasSuffix("Z")) } }
    private static func walk(_ path: String) -> [CGPoint] {
        var raw: [CGPoint] = [], at = CGPoint.zero, handle = CGPoint.zero, start = CGPoint.zero, scanner = path[...]
        func number() -> CGFloat {
            while let c = scanner.first, c == " " || c == "," { scanner.removeFirst() }
            var text = ""; while let c = scanner.first, c.isNumber || c == "." || (c == "-" && text.isEmpty) { text.append(c); scanner.removeFirst() }
            return CGFloat(Double(text) ?? 0)
        }
        func point() -> CGPoint { let x = number(); return CGPoint(x: x, y: number()) }
        func curve(_ a: CGPoint, _ b: CGPoint, _ z: CGPoint) {
            for i in 1...80 {
                let t = CGFloat(i) / 80, u = 1 - t
                raw.append(CGPoint(x: u * u * u * at.x + 3 * u * u * t * a.x + 3 * u * t * t * b.x + t * t * t * z.x, y: u * u * u * at.y + 3 * u * u * t * a.y + 3 * u * t * t * b.y + t * t * t * z.y))
            }
            at = z; handle = b
        }
        while let command = scanner.popFirst() {
            switch command {
            case "M": at = point(); start = at; raw.append(at); handle = at
            case "L": at = point(); raw.append(at); handle = at
            case "H": at.x = number(); raw.append(at); handle = at
            case "V": at.y = number(); raw.append(at); handle = at
            case "C": let a = point(), b = point(); curve(a, b, point())
            case "S": let a = CGPoint(x: 2 * at.x - handle.x, y: 2 * at.y - handle.y), b = point(); curve(a, b, point())
            case "Z": if hypot(at.x - start.x, at.y - start.y) > 0.01 { raw.append(start) }
            default: break
            }
        }
        let total = length(raw), count = max(2, Int((total * 2).rounded(.up)))
        var even: [CGPoint] = [], gone: CGFloat = 0, j = 0
        for (a, b) in zip(raw, raw.dropFirst()) {
            let h = hypot(b.x - a.x, b.y - a.y)
            while j <= count, gone + h >= total * CGFloat(j) / CGFloat(count) - 1e-6 { let u = h > 0 ? (total * CGFloat(j) / CGFloat(count) - gone) / h : 0; even.append(CGPoint(x: a.x + (b.x - a.x) * u, y: a.y + (b.y - a.y) * u)); j += 1 }
            gone += h
        }
        return even
    }
    private static func length(_ p: [CGPoint]) -> CGFloat { zip(p, p.dropFirst()).reduce(0) { $0 + hypot($1.1.x - $1.0.x, $1.1.y - $1.0.y) } }
    private static func trim(_ p: [CGPoint], _ a: CGFloat, _ b: CGFloat) -> [CGPoint] {
        guard a > 0 || b > 0 else { return p }
        var sum: CGFloat = 0, at: [CGFloat] = [0]; for (x, y) in zip(p, p.dropFirst()) { sum += hypot(y.x - x.x, y.y - x.y); at.append(sum) }
        return zip(p, at).filter { $0.1 >= a && $0.1 <= sum - b }.map(\.0)
    }
    /// The same line a little to one side, in pieces where it would cross itself.
    private static func beside(_ p: [CGPoint], _ o: CGFloat, closed: Bool) -> [[CGPoint]] {
        guard o != 0 else { return [p] }
        var result: [[CGPoint]] = [], run: [CGPoint] = []; let n = p.count
        for i in 0..<n {
            let a = p[closed ? (i - 2 + n - 1) % (n - 1) : max(0, i - 2)], b = p[closed ? (i + 2) % (n - 1) : min(n - 1, i + 2)], h = max(1e-6, hypot(b.x - a.x, b.y - a.y))
            let q = CGPoint(x: p[i].x - (b.y - a.y) / h * o, y: p[i].y + (b.x - a.x) / h * o), least = abs(o) * 0.985
            if p.allSatisfy({ let x = $0.x - q.x, y = $0.y - q.y; return x * x + y * y > least * least }) { run.append(q) } else if !run.isEmpty { result.append(run); run = [] }
        }
        if !run.isEmpty { result.append(run) }
        return result
    }
    private struct Run { let points: [CGPoint]; let figure: Int; let length: CGFloat; let whole: Bool }
    private static func string(_ number: Int, _ n: Int, abreast k: Int) -> (points: [CGPoint], spacing: CGFloat) {
        let figures = String(number).compactMap(\.wholeNumberValue); var d: CGFloat = 9, runs: [Run] = []
        for _ in 0..<9 {
            runs = []
            for (f, figure) in figures.enumerated() {
                for (stroke, line) in zip(strokes[figure], lines[figure]) {
                    let p = trim(line.points, stroke.from * d * CGFloat(k + 1) / 2, stroke.to * d * CGFloat(k + 1) / 2); if p.count < 3 { continue }
                    for j in 0..<k {
                        for q in beside(p, (CGFloat(j) - CGFloat(k - 1) / 2) * d * 0.96, closed: line.closed) {
                            let l = length(q), whole = line.closed && hypot(q[0].x - q[q.count - 1].x, q[0].y - q[q.count - 1].y) < d * 0.4
                            if whole || l > d * 0.3 || k == 1 { runs.append(Run(points: q, figure: f, length: l, whole: whole)) }
                        }
                    }
                }
            }
            d = runs.reduce(0) { $0 + $1.length } / CGFloat(max(1, n - runs.filter { !$0.whole }.count))
        }
        // The space between figures grows with the pictures, so that two figures never touch.
        let gap = CGFloat(k) * d + max(10, d * 0.75); var x: CGFloat = 0; let at = figures.map { c -> CGFloat in let o = x; x += widths[c] + gap; return o }
        // Shared among the runs, the longest remainders first.
        let share = runs.map { $0.length / d + ($0.whole ? 0 : 1) }; var count = share.map { max(1, Int($0.rounded(.down))) }, left = n - count.reduce(0, +)
        let order = share.indices.sorted { (share[$0] - share[$0].rounded(.down), -$0) > (share[$1] - share[$1].rounded(.down), -$1) }
        var i = 0; while left > 0 { count[order[i % order.count]] += 1; i += 1; left -= 1 }
        while left < 0, let most = count.indices.max(by: { (count[$0], -$0) < (count[$1], -$1) }) { count[most] -= 1; left += 1 }
        var points: [CGPoint] = []
        for (run, m) in zip(runs, count) where m > 0 {
            let q = run.points, o = at[run.figure], step = run.whole ? run.length / CGFloat(m) : m > 1 ? run.length / CGFloat(m - 1) : 0
            if m == 1 { let p = q[q.count / 2]; points.append(CGPoint(x: o + p.x, y: p.y)); continue }
            var g: CGFloat = 0, j = 0
            for (a, b) in zip(q, q.dropFirst()) {
                let h = hypot(b.x - a.x, b.y - a.y)
                while j < m, g + h >= CGFloat(j) * step - 1e-6 { let u = h > 0 ? (CGFloat(j) * step - g) / h : 0; points.append(CGPoint(x: o + a.x + (b.x - a.x) * u, y: a.y + (b.y - a.y) * u)); j += 1 }
                g += h; if j == m { break }
            }
            while j < m { points.append(CGPoint(x: o + q[q.count - 1].x, y: q[q.count - 1].y)); j += 1 }
        }
        return (points, d)
    }
    /// Each holds to its place, and those too near push one another away.
    private static func settle(_ home: [CGPoint], _ d: CGFloat) -> Layout {
        var p = home; let n = p.count, least = d * 0.95
        for t in 0..<160 {
            let pull: CGFloat = t < 110 ? 0.05 : 0.012
            for i in 0..<n {
                var fx = (home[i].x - p[i].x) * pull, fy = (home[i].y - p[i].y) * pull
                for j in 0..<n where j != i {
                    let dx = p[i].x - p[j].x; if abs(dx) >= least { continue }; let dy = p[i].y - p[j].y; if abs(dy) >= least { continue }
                    let h = max(0.01, (dx * dx + dy * dy).squareRoot()), m = least - h; if m > 0 { fx += dx / h * m * 0.4; fy += dy / h * m * 0.4 }
                }
                p[i].x += fx; p[i].y += fy
            }
        }
        var near = CGFloat.greatestFiniteMagnitude
        for i in 0..<n { for j in (i + 1)..<max(i + 1, n) { near = min(near, hypot(p[i].x - p[j].x, p[i].y - p[j].y)) } }
        return Layout(points: p, spacing: d, nearest: near)
    }
    static func layout(_ n: Int) -> Layout {
        guard n > 0 else { return Layout(points: [], spacing: 1, nearest: 1) }
        // As many abreast as makes the strokes about as thick as those of a heavy figure.
        var best = string(n, n, abreast: 1), off = abs(log(best.spacing / 17))
        for k in 2...5 {
            let next = string(n, n, abreast: k), far = abs(log(next.spacing * CGFloat(k) / 17))
            if far < off { best = next; off = far }
        }
        return settle(best.points, best.spacing)
    }
    /// Fitted into a box, in the middle of it both ways, from left to right. `size` is how wide a picture is.
    static func places(_ layout: Layout, in box: CGRect) -> (at: [CGPoint], size: CGFloat) {
        guard let first = layout.points.first else { return ([], 0) }
        var x0 = first.x, x1 = first.x, y0 = first.y, y1 = first.y
        for p in layout.points { x0 = min(x0, p.x); x1 = max(x1, p.x); y0 = min(y0, p.y); y1 = max(y1, p.y) }
        let d = min(layout.spacing * 0.94, layout.nearest), u = min(box.width / (x1 - x0 + d), box.height / (y1 - y0 + d))
        let ox = box.midX - (x1 - x0) * u / 2, oy = box.midY - (y1 - y0) * u / 2
        return (layout.points.map { CGPoint(x: ox + ($0.x - x0) * u, y: oy + ($0.y - y0) * u) }.sorted { ($0.x, $0.y) < ($1.x, $1.y) }, d * u)
    }
}
