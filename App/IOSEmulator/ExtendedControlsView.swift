import SwiftUI

/// The Extended Controls window. The sections are ADR-0030's list; each is empty until IOS-E5.
struct ExtendedControlsView: View {
    enum Section: String, CaseIterable, Identifiable {
        case location = "Location"
        case network = "Network conditions"
        case appearance = "Appearance"
        case push = "Push notifications"
        case privacy = "Privacy permissions"
        case statusBar = "Status bar"
        case biometrics = "Biometrics"
        case clipboard = "Clipboard"

        var id: String { rawValue }

        var symbol: String {
            switch self {
            case .location: return "location"
            case .network: return "antenna.radiowaves.left.and.right"
            case .appearance: return "circle.lefthalf.filled"
            case .push: return "bell.badge"
            case .privacy: return "hand.raised"
            case .statusBar: return "menubar.rectangle"
            case .biometrics: return "faceid"
            case .clipboard: return "doc.on.clipboard"
            }
        }
    }

    @State private var selection: Section? = .location

    var body: some View {
        NavigationSplitView {
            List(Section.allCases, selection: $selection) { section in
                Label(section.rawValue, systemImage: section.symbol)
                    .tag(section)
            }
            .navigationSplitViewColumnWidth(min: 180, ideal: 200)
        } detail: {
            if let selection {
                ContentUnavailableView(
                    selection.rawValue,
                    systemImage: selection.symbol,
                    description: Text("Not available yet.")
                )
            } else {
                ContentUnavailableView("Extended Controls", systemImage: "slider.horizontal.3")
            }
        }
    }
}
