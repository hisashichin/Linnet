import SwiftUI

/// The App's mark in one colour: its plate with the circle and the bird left dark, and the word beside it. For a picture that has colours
/// of its own, where the icon's white and blue would stand out; the icon itself is the picture `AppPlate`.
/// The word is drawn, not set: Figtree at weight 660, a little closed up, as on the website and in the film.
struct LinnetMark: View {
    /// The height of the capital, of which everything else is a part.
    let cap: CGFloat
    let color: Color, ground: Color
    /// The plate is 78 high for a capital of 40.
    static func plate(_ cap: CGFloat) -> CGFloat { cap * 78 / 40 }
    static func size(_ cap: CGFloat) -> CGSize { CGSize(width: plate(cap) + cap * 0.5 + wordWidth * cap / 700, height: plate(cap)) }

    var body: some View {
        let size = Self.size(cap)
        Canvas { c, _ in
            let plate = CGRect(x: 0, y: 0, width: size.height, height: size.height), s = size.height / 1024, k = cap / 700
            c.fill(Path(roundedRect: plate, cornerRadius: size.height * 0.2237), with: .color(color))
            c.fill(Path(ellipseIn: CGRect(x: plate.midX - 325 * s, y: plate.midY - 325 * s, width: 650 * s, height: 650 * s)), with: .color(ground.opacity(0.4)))
            c.fill(Self.bird.applying(CGAffineTransform(translationX: plate.midX - 423.6 * s, y: plate.midY - 276.8 * s).scaledBy(x: 1.225 * s, y: 1.225 * s)), with: .color(ground))
            c.fill(Self.word.applying(CGAffineTransform(translationX: size.height + cap * 0.5, y: (size.height + cap) / 2).scaledBy(x: k, y: k)), with: .color(color))
        }
        .frame(width: size.width, height: size.height).accessibilityHidden(true)
    }

    /// The bird of the icon, 691.6 × 451.9; and the word, its capital 700 high, standing on 0.
    static let bird = path("M418.4,160.87 C438.32,141.06 465.74,130.51 493.26,127.99 C537.25,123.96 578.37,146.75 601.13,183.62 L609.38,198.17 L691.61,116.02 C660.01,115.27 632.33,98.51 618.89,70.53 C600.94,33.14 566.6,7.02 525.12,0.89 C487.47,-3.32 445.97,7.65 420.16,33.36 C394.35,59.07 0,451.81 0,451.81 L84.93,451.88 C111.42,451.9 136.84,441.41 155.6,422.72 L418.4,160.87 Z")
    static let wordWidth: CGFloat = 2568.5
    static let word = path(
        "M0,0 L0,-700 L128.4,-700 L128.4,-117.6 L440.3,-117.6 L440.3,0 Z M481.2,0 L481.2,-500 L605,-500 L605,0 Z M543.6,-586.4 C524.4,-586.4 507.6,-593.6 493.2,-608 C478.8,-622.3 " +
        "471.7,-639.1 471.7,-658.3 C471.7,-678.1 478.8,-695.1 493.2,-709.1 C507.6,-723.2 524.4,-730.2 543.6,-730.2 C563.4,-730.2 580.4,-723.2 594.4,-709.1 C608.5,-695.1 " +
        "615.5,-678.1 615.5,-658.3 C615.5,-639.1 608.5,-622.3 594.4,-608 C580.4,-593.6 563.4,-586.4 543.6,-586.4 Z M690.6,0 L690.6,-500 L807.3,-500 L812.4,-431 C828.7,-457.2 " +
        "849.5,-477.2 874.7,-491.1 C899.9,-505 928.7,-512 961,-512 C1000.8,-512 1034.7,-504 1062.7,-488 C1090.8,-471.9 1112.3,-447.1 1127.2,-413.5 C1142,-379.8 1149.3,-336.2 " +
        "1149,-282.7 L1149,0 L1025.2,0 L1025.2,-256 C1025.2,-292.2 1021,-320.3 1012.6,-340.2 C1004.2,-360.2 992.6,-374.4 977.7,-382.8 C962.8,-391.2 945.4,-395.5 925.6,-395.9 " +
        "C889.9,-396.6 862.5,-385.4 843.3,-362.3 C824.1,-339.2 814.5,-305.7 814.5,-261.8 L814.5,0 Z M1217.3,0 L1217.3,-500 L1333.9,-500 L1339.1,-431 C1355.4,-457.2 1376.1,-477.2 " +
        "1401.3,-491.1 C1426.5,-505 1455.3,-512 1487.7,-512 C1527.4,-512 1561.3,-504 1589.4,-488 C1617.5,-471.9 1638.9,-447.1 1653.8,-413.5 C1668.7,-379.8 1676,-336.2 " +
        "1675.7,-282.7 L1675.7,0 L1551.8,0 L1551.8,-256 C1551.8,-292.2 1547.6,-320.3 1539.2,-340.2 C1530.8,-360.2 1519.2,-374.4 1504.3,-382.8 C1489.4,-391.2 1472.1,-395.5 " +
        "1452.2,-395.9 C1416.6,-396.6 1389.2,-385.4 1370,-362.3 C1350.7,-339.2 1341.1,-305.7 1341.1,-261.8 L1341.1,0 Z M1968.8,12 C1919.6,12 1876.1,0.8 1838.2,-21.5 C1800.3,-43.8 " +
        "1770.6,-74.7 1749,-114 C1727.4,-153.3 1716.6,-198.7 1716.6,-250 C1716.6,-301.3 1727.7,-346.7 1749.8,-386 C1772,-425.3 1802.4,-456.2 1841.1,-478.5 C1879.8,-500.8 " +
        "1924.2,-512 1974.4,-512 C2018.8,-512 2059.3,-500.5 2095.8,-477.5 C2132.4,-454.5 2161.5,-421.1 2183.3,-377.2 C2205.1,-333.3 2216,-280.3 2216,-218.2 L1845.6,-218.2 " +
        "C1849,-181.4 1863.8,-152.4 1890.1,-131 C1916.3,-109.6 1946.7,-98.9 1981.2,-98.9 C2009.8,-98.9 2033.4,-105.1 2051.8,-117.6 C2070.2,-130.1 2084.4,-146.3 2094.5,-166.3 " +
        "L2204.7,-122 C2190.9,-94.4 2172.9,-70.5 2150.8,-50.3 C2128.7,-30.1 2102.5,-14.7 2072.2,-4 C2041.9,6.7 2007.5,12 1968.8,12 Z M1852.5,-311.3 L2081.8,-311.3 C2079.8,-333.2 " +
        "2073,-351.2 2061.5,-365.1 C2049.9,-379 2036,-389.4 2019.9,-396.2 C2003.7,-403.1 1987.4,-406.5 1970.9,-406.5 C1955.1,-406.5 1938.5,-403.2 1921,-396.7 C1903.6,-390.1 " +
        "1888.5,-379.9 1875.7,-365.9 C1862.9,-352 1855.2,-333.8 1852.5,-311.3 Z M2459.9,12 C2405.4,12 2364.1,-1.5 2336,-28.5 C2307.8,-55.5 2293.8,-94 2293.8,-144 L2293.8,-394.5 " +
        "L2212.2,-394.5 L2212.2,-500 L2293.8,-500 L2293.8,-656 L2417.6,-656 L2417.6,-500 L2546.8,-500 L2546.8,-394.5 L2417.6,-394.5 L2417.6,-170 C2417.6,-147.6 2422.6,-130.8 " +
        "2432.6,-119.5 C2442.7,-108.2 2457.4,-102.6 2477,-102.6 C2483.5,-102.6 2490.7,-104 2498.6,-106.9 C2506.4,-109.7 2515,-114.4 2524.4,-120.9 L2568.5,-27.4 C2551.9,-15.3 " +
        "2534.3,-5.7 2515.5,1.4 C2496.8,8.5 2478.3,12 2459.9,12 Z")
    /// Moves, lines, curves and closings, all from the origin.
    private static func path(_ text: String) -> Path {
        var path = Path(), points: [CGPoint] = [], command = "M"
        func draw() {
            switch command {
            case "M": points.first.map { path.move(to: $0) }
            case "L": points.forEach { path.addLine(to: $0) }
            case "C": for i in stride(from: 0, to: points.count - 2, by: 3) { path.addCurve(to: points[i + 2], control1: points[i], control2: points[i + 1]) }
            default: path.closeSubpath()
            }
            points = []
        }
        for part in text.split(separator: " ") {
            var numbers = part[...]
            if let letter = part.first, letter.isLetter {
                if part.startIndex != text.startIndex { draw() }
                command = String(letter); numbers = part.dropFirst()
            }
            let pair = numbers.split(separator: ",").compactMap { Double($0) }
            if pair.count == 2 { points.append(CGPoint(x: pair[0], y: pair[1])) }
        }
        draw(); return path
    }
}
