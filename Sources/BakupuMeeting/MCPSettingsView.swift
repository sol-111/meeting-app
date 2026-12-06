import DesignSystem
import Foundation
import MeetingFeature
import MeetingMCP
import SwiftUI

struct MCPSettingsView: View {
    private let executable: URL? = Bundle.main.executableURL.map(MeetingMCPRegistration.executable(besideApp:))

    var body: some View {
        Form {
            Text(MeetingText.mcpIntro.text).font(.callout).fixedSize(horizontal: false, vertical: true)
            if let executable, FileManager.default.isExecutableFile(atPath: executable.path) {
                registration(MeetingText.mcpClaudeCode, MeetingMCPRegistration.claudeCodeCommand(executable: executable.path))
                registration(MeetingText.mcpDesktop, MeetingMCPRegistration.desktopConfig(executable: executable.path))
                Text(MeetingText.mcpTools.text).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else {
                Text(MeetingText.mcpMissing.text).font(.callout).foregroundStyle(MeetingTheme.danger)
            }
        }
        .formStyle(.grouped)
        .padding(12)
    }

    private func registration(_ label: MeetingText, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(label.text)
                Spacer()
                CopyButton(MeetingText.mcpCopy.text) { text }
            }
            Text(text).font(.system(.callout, design: .monospaced)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
        }
    }
}
