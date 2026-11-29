import AppIntents
import SwiftUI
import WidgetKit

/// Momentary action using the same WidgetKit/SetValueIntent path as the
/// working VPN toggle. The neutral state is never the VPN's on/off state.
struct NextNodeControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(
            kind: "sing-box.lx.control.NextNode.v3",
            provider: NextNodeValueProvider()
        ) { value in
            ControlWidgetToggle(
                "Сменить узел",
                isOn: value,
                action: NextNodeControlIntent()
            ) { _ in
                Label("Сменить узел", systemImage: "arrow.triangle.2.circlepath")
                    .controlWidgetActionHint("Сменить узел")
            }
        }
        .displayName("Сменить узел")
        .description("Переключить сервер внутри активного режима VPN.")
    }
}

struct NextNodeValueProvider: ControlValueProvider {
    var previewValue: Bool { false }

    func currentValue() async throws -> Bool {
        // Always reset after a tap; no preference or entitlement access is
        // needed to render the control, including its gallery preview.
        return false
    }
}

struct NextNodeControlIntent: SetValueIntent {
    static var title: LocalizedStringResource = "Сменить узел"
    static var description = IntentDescription(
        "Переключает сервер внутри активного режима sing-box lx++ без остановки VPN."
    )

    @Parameter(title: "Сменить узел")
    var value: Bool

    func perform() async throws -> some IntentResult {
        WidgetTunnelControl.configureDiagnostics()
        DiagnosticsLog.record("widget.node.entered", result: .unknown,
                              details: "setValueIntent requested=\(value)")
        do {
            // Both requested values are actions; the system may retain an
            // optimistic toggle value until it refreshes the neutral state.
            try await WidgetTunnelControl.changeNode()
            DiagnosticsLog.record("widget.node.command", result: .pass)
        } catch {
            let nsError = error as NSError
            DiagnosticsLog.record("widget.node.command", result: .fail,
                errorDomain: nsError.domain, errorCode: nsError.code)
            throw error
        }
        return .result()
    }
}
