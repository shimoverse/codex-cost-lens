import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct ExportButton: View {
    let period: Period
    let apply: (VisibleEstimate) -> Void
    @State private var reading = false
    @State private var notice: String?
    @State private var work: Task<Void, Never>?

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Button(reading ? "Reading…" : "Open ChatGPT export…", action: choose)
                    .controlSize(.small).disabled(reading)
                Spacer()
                ExternalLink("Get an export", destination: URL(string: "https://help.openai.com/en/articles/7260999-exporting-your-chatgpt-history-and-data")!)
                    .font(.caption)
            }
            Text(notice ?? "On this Mac only · About 4 English characters per token")
                .font(.caption).foregroundStyle(.secondary)
        }
        .onDisappear { work?.cancel(); reading = false }
    }

    private func choose() {
        let picker = NSOpenPanel()
        picker.allowedContentTypes = [.json, .zip]
        picker.message = "Select a ChatGPT export ZIP or conversations JSON. Only visible text in this period is estimated. Nothing is uploaded or saved."
        picker.prompt = "Estimate text"
        guard picker.runModal() == .OK, let file = picker.url else { return }
        reading = true
        notice = nil
        let selection = period
        work = Task {
            let result = await Task.detached(priority: .userInitiated) {
                Result { try ChatExport.estimate(file, period: selection) }
            }.value
            guard !Task.isCancelled else { return }
            reading = false
            switch result {
            case .success(let value):
                apply(value)
                notice = "Estimated from " + compactCount(value.messages) + " messages · ~4 characters/token"
            case .failure(ChatExport.Failure.empty): notice = "No text for these dates. Counts unchanged."
            case .failure(ChatExport.Failure.tooLarge): notice = "Over size limit. Counts unchanged."
            case .failure: notice = "Couldn’t read export. Counts unchanged."
            }
        }
    }
}
