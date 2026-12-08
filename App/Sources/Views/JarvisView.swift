import SwiftUI
import JarvisCore

struct ChatLine: Identifiable { let id = UUID(); let fromUser: Bool; let text: String; let detail: String? }

struct JarvisView: View {
    @EnvironmentObject var model: AppModel
    @StateObject private var speech = SpeechInput()
    @State private var input = ""
    @State private var lines: [ChatLine] = [ChatLine(fromUser: false, text: "Good evening. All systems are local. How can I help with the production?", detail: nil)]
    @State private var thinking = false
    private let suggestions = ["JARVIS — BEGIN PRODUCTION", "Break down the script", "Add Oliver to the scene I just filmed",
                               "Make it snow outside the window", "Edit these scenes into the first cut", "Status"]

    var body: some View {
        ZStack {
            Theme.background
            VStack(spacing: 10) {
                JarvisCoreGlyph(active: thinking || speech.isListening).frame(width: 150, height: 150).padding(.top, 6)
                Text(model.selectedProject?.title ?? "No production selected").font(.headline).foregroundStyle(Theme.glow)
                Text(model.llmStatus).font(.caption2).foregroundStyle(.secondary).multilineTextAlignment(.center).padding(.horizontal)
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(lines) { l in
                                VStack(alignment: l.fromUser ? .trailing : .leading, spacing: 2) {
                                    Text(l.text).padding(10)
                                        .background(RoundedRectangle(cornerRadius: 12).fill(l.fromUser ? Theme.electric.opacity(0.25) : Theme.panel))
                                    if let d = l.detail { Text(d).font(.caption2).foregroundStyle(.secondary) }
                                }.frame(maxWidth: .infinity, alignment: l.fromUser ? .trailing : .leading).id(l.id)
                            }
                        }.padding(.horizontal)
                    }
                    .onChange(of: lines.count) { _, _ in withAnimation { proxy.scrollTo(lines.last?.id) } }
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack { ForEach(suggestions, id: \.self) { s in Button(s) { send(s) }.jarvisButton(false) } }.padding(.horizontal)
                }
                HStack {
                    TextField("Tell JARVIS what to do…", text: $input, axis: .vertical)
                        .textFieldStyle(.roundedBorder).onSubmit { send(input) }
                    Button { speech.isListening ? speech.stop() : speech.start() } label: {
                        Image(systemName: speech.isListening ? "mic.fill" : "mic").font(.title2).foregroundStyle(speech.isListening ? .red : Theme.glow)
                    }
                    Button { send(input) } label: { Image(systemName: "arrow.up.circle.fill").font(.title) }.disabled(input.isEmpty || thinking)
                }.padding([.horizontal, .bottom])
            }
        }
        .navigationTitle("J.A.R.V.I.S.")
        .onChange(of: speech.transcript) { _, t in input = t }
        .onChange(of: speech.isListening) { _, listening in if !listening && !input.isEmpty { send(input) } }
        .onChange(of: speech.error) { _, e in if let e { lines.append(ChatLine(fromUser: false, text: e, detail: nil)) } }
    }

    private func send(_ text: String) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        lines.append(ChatLine(fromUser: true, text: t, detail: nil)); input = ""; thinking = true
        let project = model.selectedProjectID, hw = model.hardware.profile
        Task {
            do {
                let r = try await model.assistant.handle(t, projectID: project, hardware: hw)
                for id in r.startedJobIDs { model.runJob(id) }
                lines.append(ChatLine(fromUser: false, text: r.message, detail: "intent: \(r.intent) · \(r.usedModel ?? "on-device rules")"))
            } catch { lines.append(ChatLine(fromUser: false, text: "That failed: \(error)", detail: nil)) }
            thinking = false; model.refresh()
        }
    }
}
