import SwiftUI

extension MetricKind {
    var hasPersonalWidgetContent: Bool {
        switch self {
        case .week, .month, .year: false
        case .activity, .workday, .study, .healthyLife, .customLife: true
        }
    }
}

extension View {
    func widgetMetric(_ snapshot: MetricSnapshot) -> some View {
        modifier(WidgetMetricPresentation(snapshot: snapshot))
            .privacySensitive(snapshot.kind.hasPersonalWidgetContent)
    }
}

private struct WidgetMetricPresentation: ViewModifier {
    @Environment(\.redactionReasons) private var redactionReasons
    let snapshot: MetricSnapshot

    @ViewBuilder
    func body(content: Content) -> some View {
        // Text redaction alone can leave the progress arc, bars and
        // accessibility summary describing a personal schedule.
        if snapshot.kind.hasPersonalWidgetContent && redactionReasons.contains(.privacy) {
            Image(systemName: "lock.fill")
                .accessibilityLabel(L10n.text("非表示", "Hidden"))
        } else {
            content
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(snapshot.accessibilitySummary)
        }
    }
}
