import SwiftUI

func ink(_ rgb: Int) -> Color {
    Color(red: Double(rgb >> 16) / 255, green: Double((rgb >> 8) & 255) / 255, blue: Double(rgb & 255) / 255)
}
let text = ink(0xF5F6F9)
let soft = ink(0xADB5C1)
let rule = Color.white.opacity(0.10)
let base = ink(0x16191E)
struct Horizon: View {
    let landscape: Landscape
    var sky: Int { landscape.rawValue }
    var colors: [Int] {
        switch sky {
        case 0:
            [0x142641, 0x704D63, 0xFCAD72, 0xFFC36E, 0xFFF2C6, 0xA9695A, 0x80505B, 0x51384B, 0x322C3D, 0x202130]
        case 1:
            [0x08122B, 0x21437D, 0x7D96C7, 0x88DAF4, 0xE2F8FF, 0x566898, 0x394F7D, 0x2A3D63, 0x172948, 0x111C31]
        case 3:
            [0x122F54, 0x357FB1, 0xF9D39F, 0xFFDC97, 0xFFF9DE, 0x899AAC, 0x5C7998, 0x41567B, 0x243653, 0x142236]
        default:
            [0x071626, 0x193653, 0x998ABB, 0x82C9BD, 0xFFFAE3, 0x795D80, 0x534969, 0x293856, 0x1C2842, 0x162033]
        }
    }
    var body: some View {
        Canvas { ctx, s in
            var c = ctx
            c.scaleBy(x: s.width / 392, y: s.height / 142)
            let area = Path(CGRect(x: 0, y: 0, width: 392, height: 143))
            let p = colors.map(ink)
            c.fill(
                area,
                with: .linearGradient(
                    Gradient(colors: Array(p[0...2])), startPoint: .zero, endPoint: CGPoint(x: 13, y: 111)))
            let sun = CGPoint(x: 277, y: sky == 1 || sky == 3 ? 54 : 73)
            c.fill(
                area,
                with: .radialGradient(
                    Gradient(colors: [p[3].opacity(0.95), p[3].opacity(0.40), p[3].opacity(0)]), center: sun,
                    startRadius: 13, endRadius: sky == 1 ? 81 : 135))
            if sky == 2 {
                for j in 0..<90 {
                    var path = Path()
                    for i in 0...196 {
                        let x = Double(2 * i)
                        let y = 53 + 23 * cos(x * 0.024) + 7 * sin(x * 0.047) + Double(j) * 0.45
                        if i == 0 {
                            path.move(to: CGPoint(x: x, y: y))
                        } else {
                            path.addLine(to: CGPoint(x: x, y: y))
                        }
                    }
                    c.stroke(
                        path, with: .color(ink(0x6DF8DC).opacity(0.06 + 0.14 * pow(Double(j) / 89, 4))),
                        lineWidth: 1.55)
                }
            }
            if sky == 1 || sky == 2 {
                for k in 1...112 {
                    let x = Double((k * 1733 + k * k * 7) % 392)
                    let y = Double((k * 417 + k * k * 43) % 619) / 10
                    let r = k % 7 == 0 ? 0.85 : 0.43
                    c.fill(
                        Path(ellipseIn: CGRect(x: x, y: y, width: 2 * r, height: 2 * r)),
                        with: .color(.white.opacity(0.22 + Double(k % 6) / 10)))
                }
            }
            let radius: Double = sky == 1 ? 17 : 22
            let rx = radius * (s.height / 142) / (s.width / 392)
            let rect = CGRect(x: sun.x - rx, y: sun.y - radius, width: rx * 2, height: radius * 2)
            var disk = Path(ellipseIn: rect)
            if sky == 1 { disk = disk.subtracting(Path(ellipseIn: rect.offsetBy(dx: 9, dy: -6))) }
            c.fill(disk, with: .color(p[4]))
            var layer = 5
            func ridge(_ ys: [Double]) {
                var path = Path()
                path.move(to: CGPoint(x: 0, y: ys[0]))
                for k in 1...392 {
                    let x = Double(k)
                    let t = x * Double(ys.count - 1) / 392
                    let i = min(Int(t), ys.count - 2)
                    let rough = 0.55 * sin(x * 0.4) + 0.4 * sin(x * 1.35) + 0.22 * cos(x * 3.1)
                    let raw = ys[i] + (ys[i + 1] - ys[i]) * (t - Double(i))
                    let y = raw - (s.height > 135 ? 0.49 * (142 - raw) : 0)
                    path.addLine(to: CGPoint(x: x, y: y + rough))
                }
                path.addLine(to: CGPoint(x: 392, y: 143))
                path.addLine(to: CGPoint(x: 0, y: 143))
                c.fill(path, with: .color(p[layer]))
                layer += 1
            }
            ridge([
                120, 120, 117, 118, 116, 111, 115, 113, 116, 112, 111, 105, 98, 89, 94, 95, 102, 98, 102, 94, 87,
                89, 81, 76, 80,
            ])
            ridge([
                121, 124, 122, 116, 119, 115, 117, 116, 117, 115, 117, 112, 110, 104, 101, 108, 113, 115, 118, 111,
                108, 100, 92, 95, 89,
            ])
            ridge([
                131, 124, 126, 124, 122, 120, 117, 121, 118, 116, 119, 116, 114, 109, 116, 112, 109, 108, 103, 100,
                93, 91, 84, 76, 73,
            ])
            ridge([
                119, 121, 124, 125, 129, 130, 128, 126, 128, 127, 126, 122, 118, 116, 120, 119, 123, 128, 124, 118,
                113, 116, 109, 102, 96,
            ])
            ridge([
                132, 131, 135, 138, 138, 140, 141, 139, 138, 137, 135, 134, 132, 131, 128, 129, 126, 124, 123, 117,
                114, 110, 106, 103, 99,
            ])
            if sky != 1 {
                for (x, y, w) in [(200.0, 56.0, 5.0), (216, 46, 3.8), (227, 53, 4)] {
                    var path = Path()
                    path.move(to: CGPoint(x: x - w, y: y - 2))
                    path.addQuadCurve(to: CGPoint(x: x, y: y), control: CGPoint(x: x - 1, y: y - 2))
                    path.addQuadCurve(to: CGPoint(x: x + w, y: y - 3), control: CGPoint(x: x + 1, y: y - 3))
                    c.stroke(path, with: .color(ink(0x241A2F).opacity(0.8)), lineWidth: 1)
                }
            }
            c.fill(
                area,
                with: .linearGradient(
                    Gradient(colors: [
                        ink(0x0B1221).opacity(0.90), ink(0x101324).opacity(0.79), ink(0x101324).opacity(0),
                    ]), startPoint: .zero, endPoint: CGPoint(x: 255, y: 14)))
            c.fill(
                area,
                with: .linearGradient(
                    Gradient(colors: [base.opacity(0), base]), startPoint: CGPoint(x: 0, y: 119),
                    endPoint: CGPoint(x: 0, y: 143)))
        }
    }
}
