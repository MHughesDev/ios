import AppKit
import EmulatorCore
import SwiftUI

/// What the screen shows when there is no frame.
enum ScreenFill {
    case frame(NSImage)
    case status(String)
    case demo(name: String)
}

/// One device skin, upright, drawn from `PhoneLayout`: the body, its side buttons, the screen with the live frame,
/// the notch or Dynamic Island, the home button. All original shapes; no Apple artwork. The caller turns it for
/// landscape, so the turn can animate.
struct PhoneSkinView: View {
    let layout: PhoneLayout
    let fill: ScreenFill

    var body: some View {
        let z = layout.zoom
        let size = layout.bodySize
        let screen = layout.screenSize
        let origin = layout.screenOrigin
        ZStack(alignment: .topLeading) {
            ForEach(Array(layout.skin.buttons.enumerated()), id: \.offset) { _, button in
                RoundedRectangle(cornerRadius: 1.5 * z)
                    .fill(Color(white: 0.42))
                    .frame(width: 3.5 * z, height: button.length * z)
                    .offset(x: button.edge == .left ? -2.5 * z : size.width - 1 * z, y: button.offset * z)
            }
            RoundedRectangle(cornerRadius: layout.bodyCornerRadius, style: .continuous)
                .fill(LinearGradient(
                    colors: [Color(white: 0.62), Color(white: 0.30), Color(white: 0.52)],
                    startPoint: .topLeading, endPoint: .bottomTrailing))
                .frame(width: size.width, height: size.height)
                .shadow(color: .black.opacity(0.35), radius: 14 * max(z, 0.5), y: 5 * max(z, 0.5))
            RoundedRectangle(cornerRadius: max(layout.bodyCornerRadius - 2 * z, 0), style: .continuous)
                .fill(Color.black)
                .frame(width: size.width - 4 * z, height: size.height - 4 * z)
                .offset(x: 2 * z, y: 2 * z)
            screenView
                .frame(width: screen.width, height: screen.height)
                .clipShape(RoundedRectangle(cornerRadius: layout.screenCornerRadius, style: .continuous))
                .offset(x: origin.x, y: origin.y)
            cutout(z: z, origin: origin, screen: screen)
            if let d = layout.skin.homeButtonDiameter {
                Circle()
                    .strokeBorder(Color(white: 0.38), lineWidth: 1.5 * z)
                    .frame(width: d * z, height: d * z)
                    .position(x: size.width / 2, y: origin.y + screen.height + layout.bezel.bottom / 2)
            }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Device screen")
    }

    @ViewBuilder private var screenView: some View {
        switch fill {
        case .frame(let image):
            // Pixel accurate must not smooth: one frame pixel is one Mac pixel.
            Image(nsImage: image)
                .resizable()
                .interpolation(layout.scale == .pixelAccurate ? .none : .high)
        case .status(let text):
            ZStack {
                Color.black
                VStack(spacing: 10) {
                    ProgressView().controlSize(.small).environment(\.colorScheme, .dark)
                    Text(text)
                        .font(.system(size: max(10, 13 * layout.zoom)))
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.white.opacity(0.8))
                        .padding(.horizontal, 18)
                }
            }
        case .demo(let name):
            DemoHomeScreen(name: name)
        }
    }

    @ViewBuilder private func cutout(z: Double, origin: PhonePoint, screen: PhoneSize) -> some View {
        switch layout.skin.cutout {
        case .none:
            EmptyView()
        case .notch(let w, let h):
            NotchShape()
                .fill(Color.black)
                .frame(width: w * z, height: h * z)
                .offset(x: origin.x + (screen.width - w * z) / 2, y: origin.y)
        case .island(let w, let h, let top):
            Capsule()
                .fill(Color.black)
                .frame(width: w * z, height: h * z)
                .offset(x: origin.x + (screen.width - w * z) / 2, y: origin.y + top * z)
        }
    }
}

/// A notch: flat on the top edge, rounded where it meets the screen.
struct NotchShape: Shape {
    func path(in rect: CGRect) -> Path {
        let r = min(rect.height * 0.6, rect.width / 4)
        var p = Path()
        p.move(to: CGPoint(x: 0, y: 0))
        p.addLine(to: CGPoint(x: rect.width, y: 0))
        p.addLine(to: CGPoint(x: rect.width, y: rect.height - r))
        p.addQuadCurve(to: CGPoint(x: rect.width - r, y: rect.height), control: CGPoint(x: rect.width, y: rect.height))
        p.addLine(to: CGPoint(x: r, y: rect.height))
        p.addQuadCurve(to: CGPoint(x: 0, y: rect.height - r), control: CGPoint(x: 0, y: rect.height))
        p.closeSubpath()
        return p
    }
}

/// A made-up home screen for offscreen screenshots and previews: a gradient, a clock, a grid of coloured tiles and a
/// dock. Nothing of Apple's.
struct DemoHomeScreen: View {
    let name: String

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            // A four-row phone grid leaves no space for the dock on a shorter,
            // wider iPad. Use its extra width for a fifth column instead.
            let tablet = h > w && h < w * 1.65
            let unit = tablet ? min(w * 0.85, h / 1.6) : min(w, h)
            let columns = tablet ? 5 : 4
            let rows = tablet ? 3 : (h > w ? 4 : 2)
            let tile = unit * 0.17
            ZStack {
                LinearGradient(colors: [Color(red: 0.16, green: 0.30, blue: 0.62), Color(red: 0.55, green: 0.32, blue: 0.70)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                VStack(spacing: unit * 0.04) {
                    Text("9:41").font(.system(size: unit * 0.16, weight: .light, design: .rounded))
                    Text(name).font(.system(size: unit * 0.04, weight: .medium))
                    Spacer().frame(height: unit * 0.02)
                    ForEach(0..<rows, id: \.self) { row in
                        HStack(spacing: unit * 0.06) {
                            ForEach(0..<columns, id: \.self) { col in
                                RoundedRectangle(cornerRadius: tile * 0.23, style: .continuous)
                                    .fill(Color(hue: Double(row * columns + col) / 12, saturation: 0.55, brightness: 0.95))
                                    .frame(width: tile, height: tile)
                            }
                        }
                    }
                    Spacer()
                    RoundedRectangle(cornerRadius: unit * 0.07, style: .continuous)
                        .fill(.white.opacity(0.25))
                        .frame(width: (tablet ? w : unit) * 0.9, height: tile * 1.2)
                        .padding(.bottom, unit * 0.04)
                }
                .foregroundStyle(.white)
                .padding(.top, h * 0.09)
            }
        }
    }
}
