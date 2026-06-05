//
//  ContentView.swift
//  GlanceHost
//
//  Host の画面。この Mac の画面共有を開始/停止する。
//

import SwiftUI
import AppKit

struct HostView: View {
    @StateObject private var model = HostViewModel()

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Glance — Host")
                .font(.title2).bold()

            HStack {
                Text("Signaling URL")
                TextField("ws://127.0.0.1:8888", text: $model.serverURL)
                    .textFieldStyle(.roundedBorder)
                    .disabled(model.isSharing)
            }
            HStack {
                Text("Room code")
                TextField("1234", text: $model.room)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 120)
                    .disabled(model.isSharing)
            }

            HStack {
                Circle()
                    .fill(model.isSharing ? Color.green : Color.gray)
                    .frame(width: 10, height: 10)
                Text(model.status).foregroundStyle(.secondary)
            }

            Button(model.isSharing ? "共有を停止" : "画面共有を開始") {
                if model.isSharing { model.stop() } else { model.start() }
            }
            .keyboardShortcut(.defaultAction)

            Divider()
            VStack(alignment: .leading, spacing: 8) {
                Text("画質（接続中はiPhoneと共有）").font(.caption).foregroundStyle(.secondary)
                Picker("解像度", selection: qualityBinding(\.maxWidth)) {
                    ForEach(QualitySettings.widths, id: \.self) { Text("\($0)px").tag($0) }
                }
                Picker("フレームレート", selection: qualityBinding(\.fps)) {
                    ForEach(QualitySettings.fpsValues, id: \.self) { Text("\($0) fps").tag($0) }
                }
                Picker("ビットレート", selection: qualityBinding(\.bitrateMbps)) {
                    ForEach(QualitySettings.bitrates, id: \.self) { Text("\($0) Mbps").tag($0) }
                }
            }
            .pickerStyle(.menu)

            if !model.addresses.isEmpty {
                Divider()
                VStack(alignment: .leading, spacing: 6) {
                    Text("iPhoneからの接続先")
                        .font(.caption).foregroundStyle(.secondary)
                    ForEach(model.addresses) { addr in
                        HStack(spacing: 8) {
                            Text(addr.label)
                                .font(.caption2)
                                .frame(width: 130, alignment: .leading)
                                .foregroundStyle(addr.isTailscale ? .green : .secondary)
                            Text(addr.url)
                                .font(.system(.caption, design: .monospaced))
                                .textSelection(.enabled)
                            Spacer()
                            Button {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(addr.url, forType: .string)
                            } label: {
                                Image(systemName: "doc.on.doc")
                            }
                            .buttonStyle(.borderless)
                            .help("コピー")
                        }
                    }
                    Text("外出先からは Tailscale の行を使用。Room code は同じ値を入力。")
                        .font(.caption2).foregroundStyle(.tertiary)
                }
            }

            Spacer()
        }
        .padding(24)
        .onAppear { model.refreshAddresses() }
    }

    private func qualityBinding<V>(_ keyPath: WritableKeyPath<QualitySettings, V>) -> Binding<V> {
        Binding(
            get: { model.quality[keyPath: keyPath] },
            set: { newValue in
                var q = model.quality
                q[keyPath: keyPath] = newValue
                model.setQuality(q)
            }
        )
    }
}
