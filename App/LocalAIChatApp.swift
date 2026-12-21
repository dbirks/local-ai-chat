import SwiftUI
import LACModels

@main
struct LocalAIChatApp: App {
    var body: some Scene {
        WindowGroup {
            PlaceholderRootView()
        }
    }
}

private struct PlaceholderRootView: View {
    var body: some View {
        ZStack {
            Color(red: 14.0 / 255.0, green: 15.0 / 255.0, blue: 17.0 / 255.0)
                .ignoresSafeArea()

            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(.ultraThinMaterial)
                .frame(maxWidth: 320, maxHeight: 180)
                .overlay {
                    Text("Local AI Chat")
                        .font(.title2.weight(.semibold))
                        .foregroundStyle(.primary)
                }
        }
        .preferredColorScheme(.dark)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("smoke-root")
    }
}
