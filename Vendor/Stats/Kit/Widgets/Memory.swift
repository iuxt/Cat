import SwiftUI

public final class MemoryWidget: WidgetWrapper {
    private var used = "—"
    private var free = "—"

    public init(title: String, config: NSDictionary) {
        super.init(.memory, title: title, config: config)
    }

    public func setValue(used: String, free: String) {
        guard self.used != used || self.free != free else { return }
        self.used = used
        self.free = free
        redraw()
    }

    @MainActor private func row(used: Bool) -> some View {
        HStack(spacing: 3) {
            Circle().fill(used ? Color.accentColor : .secondary).frame(width: 5, height: 5)
            Text(used ? self.used : free).monospacedDigit()
                .frame(minWidth: 42, alignment: .trailing)
        }
        .font(.system(size: 9))
        .frame(height: Constants.Widget.chartHeight / 2)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(localizedString(used ? "Used" : "Free"))
        .accessibilityValue(used ? self.used : free)
    }

    override func display() -> AnyView {
        let reverse = flag("reverseOrder")
        return AnyView(HStack(spacing: Constants.Widget.spacing) {
            if flag("label") { VerticalLabel(title: title) }
            VStack(alignment: .trailing, spacing: 0) {
                row(used: !reverse)
                row(used: reverse)
            }
        })
    }

    override func controls() -> AnyView {
        AnyView(MonitorSection("Memory widget") {
            MonitorToggle("Reverse order", isOn: toggle("reverseOrder"))
            MonitorToggle("Show vertical label", isOn: toggle("label"))
        })
    }
}
