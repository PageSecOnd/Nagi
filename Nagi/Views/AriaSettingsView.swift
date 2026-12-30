import SwiftUI

struct EnginePicker: View {
    @Binding var selection: EngineChoice
    var body: some View {
        Picker("engine", selection: $selection) {
            ForEach(EngineChoice.allCases) { option in
                Text(option.title).tag(option)
            }
        }
    }
}

struct AriaSettingsView: View {
    @Environment(Library.self) private var library
    @State private var draft = AriaOptions()
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        @Bindable var library = library
        Form {
            Section {
                LabeledContent("kernel", value: Aria2DownloadEngine.version)
                Stepper(value: $library.limit, in: 1...8) {
                    LabeledContent("concurrency", value: String(library.limit))
                }
            } footer: { Text("sharedLimit") }
            Section("segments") {
                counts("connections", $draft.connections)
                counts("splits", $draft.splits)
                field("minMiB", $draft.minMiB)
            }
            Section {
                field("downKiB", $draft.downKiB)
                field("upKiB", $draft.upKiB)
            } footer: { Text("limitHint") }
            Section {
                field("retries", $draft.retries)
                field("wait", $draft.waitSeconds)
                TextField("User-Agent", text: $draft.agent)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .accessibilityLabel("User-Agent")
            } footer: {
                Text(draft == draft.validated ? tr("optionHint") : tr("rangeHint"))
                    .foregroundStyle(draft == draft.validated ? Color.secondary : Color.red)
            }
        }
        .navigationTitle("ariaSettings")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { draft = library.options }
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("save") {
                    library.options = draft.validated
                    dismiss()
                }.disabled(draft != draft.validated)
            }
        }
    }

    private func counts(_ label: LocalizedStringKey, _ value: Binding<Int>) -> some View {
        Picker(label, selection: value) {
            ForEach(AriaOptions.counts, id: \.self) { n in Text(String(n)).tag(n) }
        }
    }

    private func field(_ label: LocalizedStringKey, _ value: Binding<Int>) -> some View {
        LabeledContent(label) {
            TextField(label, value: value, format: .number.grouping(.never))
                .keyboardType(.numberPad).multilineTextAlignment(.trailing)
                .frame(maxWidth: 135)
        }
    }
}
