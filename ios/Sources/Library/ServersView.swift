import SwiftUI
import UIKit
import UniCore

/// 设置：连接服务器（红线 ②：SwiftUI 只用在设置表单）。逻辑都在共用的 `ServerAccounts` / `ServerDiscovery`。
struct ServersView: View {
    @ObservedObject private var accounts = ServerAccounts.shared
    @StateObject private var discovery = ServerDiscovery()
    @Environment(\.dismiss) private var dismiss
    @State private var address = ""
    @State private var code = ""
    @State private var name = UIDevice.current.name
    @State private var busy = false
    @State private var failure: String?

    var body: some View {
        NavigationStack {
            Form {
                if !accounts.all.isEmpty {
                    Section(L("Connected Servers")) {
                        ForEach(accounts.all) { a in
                            VStack(alignment: .leading) {
                                Text(a.serverName ?? a.url)
                                Text(a.url).font(.footnote)
                            }
                            .swipeActions {
                                Button(L("Disconnect"), role: .destructive) { accounts.remove(a.id) }
                            }
                        }
                    }
                }
                let nearby = discovery.found.filter { f in !accounts.all.contains { $0.serverId != nil && $0.serverId == f.serverId } }
                if !nearby.isEmpty {
                    Section(L("Servers Nearby")) {
                        ForEach(nearby) { f in
                            Button { address = f.address ?? "" } label: {
                                LabeledContent(f.name) { Text(f.address ?? "") }
                            }
                            .disabled(f.address == nil)
                        }
                    }
                }
                Section(L("Connect to a Server")) {
                    TextField(L("Address"), text: $address)
                        .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                    TextField(L("Pairing Code"), text: $code)
                        .textInputAutocapitalization(.characters).autocorrectionDisabled()
                    TextField(L("This Device’s Name"), text: $name)
                    Button(L("Connect"), action: connect)
                        .disabled(busy || address.trimmingCharacters(in: .whitespaces).isEmpty || code.trimmingCharacters(in: .whitespaces).isEmpty)
                    if let failure { Text(failure).foregroundStyle(.red) }
                }
            }
            .navigationTitle(L("Servers"))
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(L("Done")) { dismiss() } } }
        }
        .onAppear { discovery.start() }
        .onDisappear { discovery.stop() }
    }

    private func connect() {
        busy = true
        failure = nil
        let n = name.trimmingCharacters(in: .whitespaces)
        Task {
            defer { busy = false }
            do {
                _ = try await accounts.add(address: address, code: code, deviceName: n.isEmpty ? UIDevice.current.name : n)
                dismiss()
            } catch { failure = error.localizedDescription }
        }
    }
}
