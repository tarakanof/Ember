import SwiftUI
import EmberKit

struct DashboardCard<Content: View, Accessory: View>: View {
    let title: LocalizedStringKey
    let systemImage: String
    var height: CGFloat = DashboardCardHeight.standard
    @ViewBuilder let content: () -> Content
    @ViewBuilder var accessory: () -> Accessory

    var body: some View {
        VStack(spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Label(title, systemImage: systemImage)
                    .font(.headline)
                    .foregroundStyle(.primary, Color.accentColor)
                Spacer(minLength: 8)
                accessory()
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .lineLimit(1)
            }
            Divider()
            content()
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .padding(14)
        .frame(height: height)
        .dashboardSurface()
    }
}

extension DashboardCard where Accessory == EmptyView {
    init(title: LocalizedStringKey, systemImage: String, height: CGFloat = DashboardCardHeight.standard,
         @ViewBuilder content: @escaping () -> Content) {
        self.init(title: title, systemImage: systemImage, height: height, content: content, accessory: { EmptyView() })
    }
}

enum DashboardCardHeight {
    static let standard: CGFloat = 220
    static let wide: CGFloat = 260
    static let tall: CGFloat = 560
    static let mirror: CGFloat = 200
}

extension View {
    func dashboardSurface() -> some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        return background(Color(nsColor: .controlBackgroundColor), in: shape)
            .overlay(shape.strokeBorder(.separator.opacity(0.55)))
    }
}
