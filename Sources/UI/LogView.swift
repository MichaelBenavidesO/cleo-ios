import SwiftUI
import UIKit

struct LogView: View {
    @ObservedObject private var log = AppLog.shared
    @Environment(\.dismiss) private var dismiss
    @State private var copied = false

    var body: some View {
        NavigationView {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(Array(log.lines.enumerated()), id: \.offset) { item in
                            Text(item.element)
                                .font(.system(size: 11, design: .monospaced))
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .id(item.offset)
                        }
                    }
                    .padding(8)
                }
                .onAppear { if !log.lines.isEmpty { proxy.scrollTo(log.lines.count - 1, anchor: .bottom) } }
                .onChange(of: log.lines.count) { count in
                    if count > 0 { proxy.scrollTo(count - 1, anchor: .bottom) }
                }
            }
            .navigationTitle("Registro")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cerrar") { dismiss() } }
                ToolbarItemGroup(placement: .bottomBar) {
                    Button(role: .destructive) { log.clear() } label: { Label("Borrar", systemImage: "trash") }
                    Spacer()
                    ShareLink(item: log.text) { Label("Compartir", systemImage: "square.and.arrow.up") }
                    Spacer()
                    Button {
                        UIPasteboard.general.string = log.text
                        copied = true
                    } label: {
                        Label(copied ? "¡Copiado!" : "Copiar", systemImage: "doc.on.doc")
                    }
                }
            }
        }
    }
}
